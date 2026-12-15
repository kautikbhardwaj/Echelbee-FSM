"use strict";
const { FieldValue } = require("firebase-admin/firestore");
const { createHmac, createHash } = require("node:crypto");
function createMonitoringService({ db, schedule, config }) {
  const handlers = {};
  const stamp = () => FieldValue.serverTimestamp();
  const millis = (ts) => ts?.toMillis?.() || 0;
  const indiaDay = (now) => new Date(now + 19800000).toISOString().slice(0, 10);

  handlers.watchLocationRequest = async (event) => {
    const row = event.data.after.data();
    const before = event.data.before.data();
    if (!row) return;
    const uid = event.params.uid;
    if (row.status === "pending" && row.requestId !== before?.requestId) {
      const deadline =
        millis(row.requestedAt) + (row.timeoutSeconds || 45) * 1000;
      await schedule(
        "expireLocationRequest",
        { uid, requestId: row.requestId },
        { scheduleTime: new Date(Math.max(deadline, Date.now())) },
      );
      return;
    }
  };

  handlers.expireLocationRequest = async ({ data: { uid, requestId } }) => {
    const ref = db.doc("locationRequests/" + uid);
    await db.runTransaction(async (tx) => {
      const row = (await tx.get(ref)).data();
      if (row?.requestId !== requestId || row.status !== "pending") return;
      const now = Date.now();
      if (now < millis(row.requestedAt) + (row.timeoutSeconds || 45) * 1000)
        throw Error("Waiting for device deadline");
      const key = uid + "_" + row.attemptDate;
      const [checkIn, checkOut, override, employee, session] = await tx.getAll(
        db.doc("attendance/" + key + "_in"),
        db.doc("attendance/" + key + "_out"),
        db.doc("locationOverrides/" + uid),
        db.doc("users/" + uid),
        db.doc("activeEmployeeSessions/" + uid),
      );
      const grant = override.data() || {};
      const start = millis(grant.enabledAt),
        expiry = millis(grant.expiresAt);
      const eligible =
        employee.get("accountStatus") === "active" &&
        session.get("status") === "active" &&
        checkIn.exists &&
        !checkIn.get("voided") &&
        (((!checkOut.exists || checkOut.get("voided")) &&
          indiaDay(now) === row.attemptDate) ||
          (grant.status === "active" &&
            grant.attendanceSessionId === key &&
            start < millis(checkOut.get("eventAt")) &&
            expiry > now &&
            expiry <= start + 86400000));
      const threshold = Math.max(1, Math.min(10, Number(row.failureThreshold) || 3));
      const count = eligible ? Math.min(threshold, (row.consecutiveFailureCount || 0) + 1)
        : row.consecutiveFailureCount || 0;
      const result = {
        status: eligible ? "timed_out" : "outside_window",
        responseRequestId: requestId,
        failureReason: eligible
          ? "no_response_timeout"
          : "outside_monitoring_window",
        respondedAt: stamp(),
      };
      tx.update(ref, { ...result, consecutiveFailureCount: count });
      tx.set(db.doc("locationRequestEvents/" + requestId), result, {
        merge: true,
      });
      if (eligible)
        tx.create(db.doc("locationAttemptEvents/manual_" + requestId), {
          userId: uid,
          requestId,
          attemptId: "manual_" + requestId,
          attemptNumber: count,
          source: "admin_manual",
          status: "failed",
          failureType: "location_not_updated",
          failureReason: result.failureReason,
          requestedByUid: row.requestedByUid,
          locationServicesEnabled: null,
          mobileDataEnabled: null,
          createdAt: stamp(),
          eventAt: stamp(),
        });
    });
  };

  handlers.queueMonitoringMail = async (event) => {
    const row = event.data.data();
    if (
      !event.params.id.startsWith(row.userId + "_" + row.alertType + "_") ||
      row.emailStatus === "sent"
    )
      return;
    await schedule("deliverMonitoringMail", { id: event.params.id });
  };

  handlers.deliverMonitoringMail = async ({ data: { id } }) => {
    const ref = db.doc("supportAlerts/" + id);
    const row = (await ref.get()).data();
    if (!row || row.emailStatus === "sent") return;
    const profile = (await db.doc('users/' + row.userId).get()).data() || {};
    const payload = JSON.stringify({
      username: profile.username || '',
      department: profile.department || '',
      designation: profile.designation || '',
      lastSuccessfulUpdate: row.lastSuccessAt ? new Date(millis(row.lastSuccessAt)).toISOString() : null,
      uid: row.userId,
      employeeName: row.employeeName,
      employeeId: row.employeeId,
      alertId: id,
      alertType: row.alertType,
      message: row.message,
      denialCount: row.denialCount,
      failureThreshold: row.failureThreshold || 3,
      failedAttempts:
        row.failedAttempts ||
        (row.failureTimestamps || []).slice(-10).map((t, i) => ({
          eventAt: t,
          attemptNumber: i + 1,
          failureReason: row.failureReason,
        })),
      occurredAt:
        new Date(millis(row.createdAt))
          .toISOString()
          .replace("T", " ")
          .slice(0, 19) + " UTC",
    });
    const when = String(Math.floor(Date.now() / 1000));
    const digest = createHmac("sha256", config.mailSecret)
      .update(when + "." + payload)
      .digest("hex");
    try {
      const response = await fetch(config.mailEndpoint, {
        method: "POST",
        redirect: "error",
        headers: {
          "Content-Type": "application/json",
          "X-FSM-Time": when,
          "X-FSM-Signature": digest,
        },
        body: payload,
        signal: AbortSignal.timeout(25000),
      });
      if (!response.ok || (await response.json()).sent !== true)
        throw Error("Mail handler did not confirm acceptance");
      await ref.update({
        emailStatus: "sent",
        emailSentAt: stamp(),
        emailLastAttemptAt: stamp(),
      });
    } catch (error) {
      await db.runTransaction(async (tx) => {
        if ((await tx.get(ref)).get("emailStatus") !== "sent")
          tx.update(ref, {
            emailStatus: "failed",
            emailLastAttemptAt: stamp(),
            emailRetryCount: FieldValue.increment(1),
          });
      });
      throw error;
    }
  };

  handlers.recordMonitoringFailure = async (event) => {
    const attempt = event.data.data();
    const uid = attempt.userId;
    const type = attempt.failureType;
    if (!uid || !["location_not_updated", "mobile_data_off"].includes(type))
      return;
    const stateRef = db.doc("locationFailureStates/" + uid + "_" + type);
    const settings = await db.doc("appSettings/organization").get();
    const threshold = Math.max(
      1,
      Math.min(10, Number(settings.get("locationFailureThreshold")) || 3),
    );
    const employee = await db.doc("users/" + uid).get();
    await db.runTransaction(async (tx) => {
      const refs = [event.data.ref, stateRef];
      if (type === "location_not_updated") refs.push(db.doc("currentLocations/" + uid));
      const [stored, stateDoc, latestFix] = await tx.getAll(...refs);
      if (stored.get("failureCountedAt")) return;
      let state = stateDoc.data() || {};
      const latestSuccess = latestFix?.get("capturedAt");
      if (millis(latestSuccess) > millis(state.lastSuccessAt)) {
        const remaining = (state.attempts || []).filter(a => Date.parse(a.eventAt) > millis(latestSuccess));
        if (state.alertId && remaining.length < threshold) {
          tx.update(db.doc("supportAlerts/" + state.alertId), {status:"resolved",resolvedAt:stamp(),recoveredAt:stamp()});
        }
        state = {...state, count: remaining.length, attempts: remaining,
          lastSuccessAt: latestSuccess, sequence: remaining.length ? state.sequence : null,
          alertId: remaining.length >= threshold ? state.alertId : null};
        tx.set(stateRef, state);
      }
      const at = millis(attempt.eventAt) || millis(attempt.createdAt);
      tx.update(event.data.ref, { failureCountedAt: stamp() });
      if (at <= millis(state.lastSuccessAt)) return;
      const count = Math.min(threshold, (state.count || 0) + 1);
      const sequence =
        state.sequence ||
        indiaDay(at) +
          "_" +
          createHash("sha256")
            .update(event.params.id)
            .digest("hex")
            .slice(0, 32);
      const attempts = [
        ...(state.attempts || []),
        {
          attemptNumber: count,
          eventAt: new Date(at).toISOString(),
          failureReason: attempt.failureReason || "unknown",
          locationServicesEnabled: attempt.locationServicesEnabled ?? null,
          mobileDataEnabled: attempt.mobileDataEnabled ?? null,
        },
      ].slice(-threshold);
      tx.set(stateRef, {
        count,
        sequence,
        attempts,
        lastFailureAt: attempt.eventAt || attempt.createdAt,
        lastSuccessAt: state.lastSuccessAt || null,
        alertId:
          state.alertId ||
          (count >= threshold ? uid + "_" + type + "_" + sequence : null),
      });
      if (count >= threshold && (state.count || 0) < threshold) {
        const alertId = uid + "_" + type + "_" + sequence;
        tx.create(db.doc("supportAlerts/" + alertId), {
          userId: uid,
          employeeName: employee.get("fullName") || "Employee",
          employeeId: employee.get("employeeId") || "",
          alertType: type,
          denialCount: count,
          failureThreshold: threshold,
          failedAttempts: attempts,
          lastSuccessAt: state.lastSuccessAt || null,
          failureReason: attempt.failureReason || "unknown",
          message:
            "The monitoring signal was unavailable for " +
            count +
            " consecutive checks.",
          emailStatus: "pending",
          status: "open",
          createdAt: stamp(),
        });
      }
    });
  };

  handlers.resetLocationFailures = async (event) => {
    const location = event.data.data();
    const uid = location.userId;
    if (!uid || !location.capturedAt || location.syncStatus === "pending") return;
    const ref = db.doc(
      "locationFailureStates/" + uid + "_location_not_updated",
    );
    await db.runTransaction(async (tx) => {
      const state = (await tx.get(ref)).data() || {};
      const requestRef = db.doc("locationRequests/" + uid);
      const pending = await tx.get(requestRef);
      const at = millis(location.capturedAt);
      if (at <= millis(state.lastSuccessAt)) return;
      // Arrival order is not capture order. An offline success clears failures
      // before that success, while preserving actual failures that came later.
      const remaining = (state.attempts || []).filter(a => Date.parse(a.eventAt) > at);
      tx.set(ref, {
        count: remaining.length,
        sequence: remaining.length ? state.sequence : null,
        attempts: remaining,
        lastSuccessAt: location.capturedAt,
        lastFailureAt: remaining.length ? state.lastFailureAt : null,
        alertId: remaining.length ? state.alertId || null : null,
      });
      if (pending.exists && (millis(pending.get("respondedAt")) <= at || pending.get("status") === "pending")) {
        tx.update(requestRef, { consecutiveFailureCount: remaining.length, lastSuccessAt: location.capturedAt });
      }
      if (state.alertId && !remaining.length) {
        tx.update(db.doc("supportAlerts/" + state.alertId), {
          status: "resolved",
          resolvedAt: stamp(),
          recoveredAt: stamp(),
        });
      }
    });
  };

  handlers.resetConnectivityFailures = async (event) => {
    const location = event.data.after.data();
    if (!location) return;
    const uid = event.params.uid;
    const ref = db.doc("locationFailureStates/" + uid + "_mobile_data_off");
    // Internet over Wi-Fi proves connectivity, but cannot prove cellular data is enabled.
    // A device-confirmed cellular status is required for this counter.
    if (location.mobileDataEnabled !== true) return;
    await db.runTransaction(async (tx) => {
      const state = (await tx.get(ref)).data() || {};
      if (millis(location.reportedAt) < millis(state.lastFailureAt)) return;
      tx.set(ref, {
        count: 0,
        sequence: null,
        attempts: [],
        lastSuccessAt: location.reportedAt,
        lastFailureAt: null,
      });
      if (state.alertId)
        tx.update(db.doc("supportAlerts/" + state.alertId), {
          status: "resolved",
          resolvedAt: stamp(),
          recoveredAt: stamp(),
        });
    });
  };

  handlers.saveAttendanceLocation = async (event) => {
    const punch = event.data.after.data();
    if (
      !punch ||
      punch.voided ||
      !punch.authSessionId ||
      punch.locationStatus !== "captured" ||
      !punch.locationCapturedAt ||
      !punch.capturedAt ||
      !["checkIn", "checkOut"].includes(punch.eventType)
    )
      return;
    const uid = punch.userId;
    const id =
      uid +
      "_punch_" +
      punch.workDate +
      "_" +
      punch.eventType +
      "_" +
      millis(punch.capturedAt);
    const ref = db.doc("locations/" + id);
    const current = db.doc("currentLocations/" + uid);
    const employee = await db.doc("users/" + uid).get();
    const record = {
      userId: uid,
      employeeName: employee.get("fullName") || "Employee",
      employeeId: employee.get("employeeId") || "",
      authSessionId: punch.authSessionId,
      attendanceSessionId: uid + "_" + punch.workDate,
      workDate: punch.workDate,
      source:
        punch.eventType === "checkIn"
          ? "attendance_check_in"
          : "attendance_check_out",
      latitude: punch.latitude,
      longitude: punch.longitude,
      accuracyMeters: punch.accuracyMeters,
      capturedAt: punch.locationCapturedAt,
      serverSyncedAt: stamp(),
      createdAt: stamp(),
      updatedAt: stamp(),
      eventId: id,
      devicePlatform: punch.devicePlatform,
      networkStatus: punch.networkStatus || "unknown",
      locationServicesEnabled: true,
      trackingStatus: punch.eventType === "checkIn" ? "active" : "stopped",
      syncStatus: "synced",
      fetchStatus: "success",
    };
    await db.runTransaction(async (tx) => {
      const [history, latest] = await tx.getAll(ref, current);
      if (!history.exists) tx.create(ref, record);
      if (millis(latest.get("capturedAt")) < millis(record.capturedAt))
        tx.set(current, record);
    });
  };

  return handlers;
}
module.exports = { createMonitoringService };
