"use strict";
const { createHash } = require("node:crypto");
const { FieldValue, Timestamp } = require("firebase-admin/firestore");

function createWorker({ db, monitoring, attendance, machines, notifications, events, log = console.error }) {
  const timers = new Map(),
    unsubscribers = [],
    ready = new Set(),
    chains = new Map();
  const listenerRetryCounts = new Map();
  let closed = false;
  const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  function retryListener(key, retry, error) {
    if (closed) return;
    const count = (listenerRetryCounts.get(key) || 0) + 1;
    listenerRetryCounts.set(key, count);
    const detail = `${error?.code || error?.name || ''} ${error?.message || ''}`;
    const quota = error?.code === 8 || /resource.?exhausted|quota exceeded/i.test(detail);
    const initial = quota ? 5 * 60 * 1000 : 30 * 1000;
    const maximum = quota ? 60 * 60 * 1000 : 5 * 60 * 1000;
    const wait = Math.min(maximum, initial * 2 ** Math.min(count - 1, 8));
    const timerKey = `listener-retry:${key}`;
    clearTimeout(timers.get(timerKey));
    timers.set(timerKey, setTimeout(() => {
      timers.delete(timerKey);
      retry();
    }, wait));
    timers.get(timerKey).unref();
  }
  function listenerReady(key) {
    listenerRetryCounts.delete(key);
    const timerKey = `listener-retry:${key}`;
    clearTimeout(timers.get(timerKey));
    timers.delete(timerKey);
  }
  const hash = (name, data) =>
    createHash("sha256")
      .update(name + JSON.stringify(data))
      .digest("hex");
  async function schedule(handler, data, options = {}) {
    if (!["expireLocationRequest", "deliverMonitoringMail", "deliverWorkflowNotification"].includes(handler))
      throw Error("Unknown backend task");
    const ref = db.doc("backendTasks/" + hash(handler, data));
    const at = options.scheduleTime || new Date();
    await db.runTransaction(async (tx) => {
      if ((await tx.get(ref)).exists) return;
      tx.create(ref, {
        handler,
        data,
        state: "pending",
        notBefore: Timestamp.fromDate(at),
        attempts: 0,
        createdAt: FieldValue.serverTimestamp(),
      });
    });
  }
  function arm(state, id, at, work) {
    const key = state + ":" + id;
    if (timers.has(key)) clearTimeout(timers.get(key));
    timers.set(
      key,
      setTimeout(
        () => {
          timers.delete(key);
          work().catch((e) => log("Task recovery", e.code || e.name));
        },
        Math.min(2147483647, Math.max(0, at - Date.now())),
      ),
    );
  }
  async function execute(ref) {
    if (closed) return;
    const job = await db.runTransaction(async (tx) => {
      const doc = await tx.get(ref),
        row = doc.data();
      if (
        !row ||
        row.state !== "pending" ||
        row.notBefore.toMillis() > Date.now()
      )
        return null;
      const attempts = row.attempts + 1;
      tx.update(ref, {
        state: "running",
        attempts,
        leaseUntil: Timestamp.fromMillis(Date.now() + 120000),
      });
      return { ...row, attempts };
    });
    if (!job) return;
    try {
      if (job.handler === 'deliverWorkflowNotification') await notifications.deliver({ data: job.data });
      else await monitoring()[job.handler]({ data: job.data });
      await ref.update({
        state: "done",
        finishedAt: FieldValue.serverTimestamp(),
      });
    } catch (error) {
      const retry = job.attempts < 9;
      if(job.handler==='deliverWorkflowNotification')await db.doc('notifications/'+job.data.id).set({deliveryStatus:retry?'retry_pending':'failed',lastDeliveryError:error.code||error.name||'failed',deliveryAttempts:FieldValue.arrayUnion({attempt:job.attempts,at:new Date().toISOString(),outcome:'failed',code:error.code||error.name||'failed'}),updatedAt:FieldValue.serverTimestamp()},{merge:true});
      await ref.update({
        state: retry ? "pending" : "failed",
        notBefore: Timestamp.fromMillis(
          Date.now() + Math.min(3600000, 15000 * 2 ** (job.attempts - 1)),
        ),
        lastErrorCode: error.code || error.name || "failed",
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
  }
  function watchJobs(state) {
    const query = db.collection("backendTasks").where("state", "==", state);
    const unsubscribe = query.onSnapshot(
      (snapshot) => {
        listenerReady(`tasks-${state}`);
        ready.add("tasks-" + state);
        for (const change of snapshot.docChanges()) {
          const row = change.doc.data(),
            id = change.doc.id;
          if (change.type === "removed") {
            clearTimeout(timers.get(state + ":" + id));
            timers.delete(state + ":" + id);
            continue;
          }
          const due = (
            state === "pending" ? row.notBefore : row.leaseUntil
          ).toMillis();
          arm(state, id, due, async () => {
            if (state === "pending") return execute(change.doc.ref);
            await db.runTransaction(async (tx) => {
              const latest = await tx.get(change.doc.ref);
              if (
                latest.get("state") === "running" &&
                latest.get("leaseUntil").toMillis() <= Date.now()
              )
                tx.update(change.doc.ref, {
                  state: "pending",
                  notBefore: Timestamp.now(),
                });
            });
          });
        }
      },
      (error) => {
        ready.delete("tasks-" + state);
        log("Task listener " + state, error.code || error.name);
        retryListener(`tasks-${state}`, () => watchJobs(state), error);
      },
    );
    unsubscribers.push(unsubscribe);
  }
  async function watchEvents(collection, field, handler) {
    if (closed) return;
    const checkpoint = db.doc("backendState/" + collection);
    const prior = await checkpoint.get();
    const since =
      prior.get("checkpoint") || Timestamp.fromMillis(Date.now() - 600000);
    if (!prior.exists)
      await checkpoint.set({
        checkpoint: since,
        updatedAt: FieldValue.serverTimestamp(),
      });
    const query = db
      .collection(collection)
      .where(field, ">=", since)
      .orderBy(field);
    chains.set(collection, Promise.resolve());
    const unsubscribe = query.onSnapshot(
      (snapshot) => {
        listenerReady(collection);
        ready.add(collection);
        const changes = snapshot
          .docChanges()
          .filter((c) => c.type !== "removed");
        const previous = chains.get(collection);
        const next = previous.then(async () => {
          let high = null;
          for (const change of changes) {
            const doc = change.doc;
            if (
              collection !== "locationAttemptEvents" ||
              !doc.get("failureCountedAt")
            ) {
              await handler({
                params: { id: doc.id, uid: doc.id },
                data: { ref: doc.ref, data: () => doc.data(), after: doc },
              });
            }
            const at = doc.get(field);
            if (at && (!high || at.toMillis() > high.toMillis())) high = at;
          }
          if (high)
            await checkpoint.set({
              checkpoint: high,
              updatedAt: FieldValue.serverTimestamp(),
            });
        });
        chains.set(
          collection,
          next.catch((error) => {
            ready.delete(collection);
            log("Event processing " + collection, error.stack || error.message || error.code || error.name);
            unsubscribe();
            retryListener(collection, () => watchEvents(collection, field, handler).catch((e) => log(collection, e.code || e.name)), error);
          }),
        );
      },
      (error) => {
        ready.delete(collection);
        log("Event listener " + collection, error.code || error.name);
        retryListener(collection, () => watchEvents(collection, field, handler).catch((e) => log(collection, e.code || e.name)), error);
      },
    );
    unsubscribers.push(unsubscribe);
  }
  function watchPending(collection, field, value, handler) {
    const unsubscribe = db
      .collection(collection)
      .where(field, "==", value)
      .onSnapshot(
        (snapshot) => {
          listenerReady(collection);
          ready.add(collection);
          for (const change of snapshot.docChanges()) {
            if (change.type === "removed") continue;
            const doc = change.doc;
            handler({
              params: { id: doc.id, uid: doc.id },
              data: {
                ref: doc.ref,
                data: () => doc.data(),
                after: doc,
                before: { data: () => null },
              },
            }).catch((error) => {
              ready.delete(collection);
              log("Pending processing " + collection, error.code || error.name);
              unsubscribe();
              retryListener(collection, () => watchPending(collection, field, value, handler), error);
            });
          }
        },
        (error) => {
          ready.delete(collection);
          log("Pending listener " + collection, error.code || error.name);
          retryListener(collection, () => watchPending(collection, field, value, handler), error);
        },
      );
    unsubscribers.push(unsubscribe);
  }
  async function start() {
    const initializers = [
      () => watchJobs("pending"),
      () => watchJobs("running"),
    ];
    const service = monitoring();
    initializers.push(
      () => watchPending("locationRequests", "status", "pending", service.watchLocationRequest),
      () => watchPending("supportAlerts", "emailStatus", "pending", service.queueMonitoringMail),
    );
    if (notifications) initializers.push(() => watchPending("notifications", "deliveryStatus", "pending", event => schedule("deliverWorkflowNotification", { id: event.params.id })));
    const registrations = [
      ["locationAttemptEvents", "createdAt", service.recordMonitoringFailure],
      ["locations", "createdAt", service.resetLocationFailures],
      ["monitoringHealth", "reportedAt", service.resetConnectivityFailures],
      ['attendance', 'createdAt', async event => { await service.saveAttendanceLocation(event); if (attendance) await attendance.recordAttendanceEvent(event); }],
      ...(machines ? [['serviceCalls', 'updatedAt', events ? events.workOrder : machines.indexWorkOrder]] : []),
      ...(events ? [['leaveRequests', 'updatedAt', events.leave], ['machineReviewQueue', 'updatedAt', events.machineReview]] : []),
    ];
    // Firebase may temporarily return RESOURCE_EXHAUSTED while the paged
    // compatibility reconciliation is reading the existing data. A failed
    // checkpoint read must not tear down the MilesWeb API; retry each stream
    // independently so MySQL-backed app operations stay online.
    const registerWithRetry = async ([collection, field, handler]) => {
      try {
        await watchEvents(collection, field, handler);
      } catch (error) {
        log("Event listener setup " + collection, error.code || error.name);
        retryListener(`registration:${collection}`, () => {
          registerWithRetry([collection, field, handler]).catch((retryError) =>
            log("Event listener retry " + collection, retryError.code || retryError.name),
          );
        }, error);
      }
    };
    // Open one Firestore listener at a time. The compatibility path runs on a
    // shared hosting plan and must not compete with migration reads in a burst.
    for (const initialize of initializers) {
      if (closed) return;
      try { initialize(); } catch (error) { log("Worker listener setup", error.code || error.name); }
      await delay(1500);
    }
    for (const registration of registrations) {
      if (closed) return;
      await registerWithRetry(registration);
      await delay(2500);
    }
  }
  function stop() {
    closed = true;
    unsubscribers.forEach((fn) => fn());
    timers.forEach(clearTimeout);
    timers.clear();
  }
  return {
    schedule,
    start,
    stop,
    status: () => ({ ready: ready.size === 8 + (machines ? 1 : 0) + (notifications ? 1 : 0) + (events ? 2 : 0), streams: [...ready] }),
  };
}
module.exports = { createWorker };
