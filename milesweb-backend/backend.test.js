"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { randomBytes } = require("node:crypto");
if (
  !process.env.FIRESTORE_EMULATOR_HOST ||
  !process.env.FIREBASE_AUTH_EMULATOR_HOST ||
  process.env.GCLOUD_PROJECT !== "demo-echelbee-location-rules"
)
  throw Error("Local demo emulators required");

const { initializeApp } = require("firebase-admin/app");
initializeApp();
const { getFirestore, Timestamp } = require("firebase-admin/firestore");
const { getAuth } = require("firebase-admin/auth");
const db = getFirestore();
const { createSessionService } = require("./sessions");
const { createMonitoringService } = require("./monitoring");
const handlers = {
  ...createSessionService({ db, authApi: getAuth() }),
  ...createMonitoringService({
    db,
    schedule: async () => {},
    config: {
      get mailSecret() {
        return process.env.FSM_ALERT_WEBHOOK_SECRET;
      },
      mailEndpoint: "https://echelbee.in/fsm-portal/api/support-alert.php",
    },
  }),
};
const backend = Object.fromEntries(
  Object.entries(handlers).map(([key, value]) => [key, { run: value }]),
);

const hex = () => randomBytes(32).toString("hex");
const authHost =
  "http://" +
  process.env.FIREBASE_AUTH_EMULATOR_HOST +
  "/identitytoolkit.googleapis.com/v1/accounts:";
async function login(method, data) {
  const response = await fetch(authHost + method + "?key=demo", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ ...data, returnSecureToken: true }),
  });
  assert.equal(response.status, 200);
  return (await response.json()).idToken;
}
test("password login, same-install upgrade, second device denial, admin revocation and fresh login", async () => {
  const uid = "emulator-employee",
    admin = "emulator-admin";
  const password = hex(),
    email = "employee@example.invalid";
  await getAuth().createUser({ uid, password, email });
  await db
    .doc("users/" + uid)
    .set({ role: "employee", accountStatus: "active" });
  await db
    .doc("users/" + admin)
    .set({ role: "admin", accountStatus: "active" });
  const device = {
    deviceId: hex(),
    hardwareDeviceId: hex(),
    proof: hex(),
    deviceLabel: "Emulated phone",
    platform: "android",
    appVersion: "60",
  };
  const passToken = await getAuth().verifyIdToken(
    await login("signInWithPassword", { email, password }),
  );
  const claim = (token, data = device) =>
    backend.claimEmployeeDevice.run({ auth: { uid, token }, data });
  const result = await claim(passToken);
  const deviceToken = await getAuth().verifyIdToken(
    await login("signInWithCustomToken", { token: result.token }),
  );
  assert.equal(deviceToken.fsmSession, result.sessionId);
  assert.deepEqual(await claim(deviceToken, { ...device, appVersion: "61" }), {
    sessionId: result.sessionId,
    token: null,
  });
  await assert.rejects(
    claim(passToken, { ...device, proof: hex(), appVersion: "62" }),
    { code: "already-exists" },
  );
  await assert.rejects(
    backend.endEmployeeDevices.run({ auth: { uid }, data: { uid: admin } }),
    { code: "permission-denied" },
  );
  await backend.endEmployeeDevices.run({ auth: { uid: admin }, data: { uid } });
  assert.equal(
    (await db.doc("activeEmployeeSessions/" + uid).get()).exists,
    false,
  );
  await assert.rejects(claim(deviceToken), { code: "unauthenticated" });
  await assert.rejects(claim(passToken), { code: "unauthenticated" });
  await new Promise((r) => setTimeout(r, 1200));
  const next = await claim(
    await getAuth().verifyIdToken(
      await login("signInWithPassword", { email, password }),
    ),
  );
  assert.notEqual(next.sessionId, result.sessionId);
});

test("non-root administrator can register a tracked mobile session; echelbee cannot", async () => {
  const suffix = randomBytes(8).toString("hex");
  const adminUid = `tracked-admin-${suffix}`;
  const rootUid = `tracked-root-${suffix}`;
  const password = hex();
  const adminEmail = `${adminUid}@example.invalid`;
  await getAuth().createUser({ uid: adminUid, email: adminEmail, password });
  await getAuth().createUser({ uid: rootUid, email: `${rootUid}@example.invalid`, password });
  await db.doc(`users/${adminUid}`).set({ username: "pramod", role: "admin", accountStatus: "active" });
  await db.doc(`users/${rootUid}`).set({ username: "echelbee", role: "admin", accountStatus: "active" });
  const data = { deviceId: hex(), hardwareDeviceId: hex(), proof: hex(), deviceLabel: "Admin phone", platform: "android", appVersion: "61" };
  const adminToken = await getAuth().verifyIdToken(await login("signInWithPassword", { email: adminEmail, password }));
  const session = await backend.claimEmployeeDevice.run({ auth: { uid: adminUid, token: adminToken }, data });
  assert.equal(session.sessionId.length, 64);
  const rootToken = await getAuth().verifyIdToken(await login("signInWithPassword", { email: `${rootUid}@example.invalid`, password }));
  await assert.rejects(
    backend.claimEmployeeDevice.run({ auth: { uid: rootUid, token: rootToken }, data: { ...data, deviceId: hex(), hardwareDeviceId: hex(), proof: hex() } }),
    { code: "permission-denied" },
  );
});

test("administrator passwords can be reset by another admin while echelbee stays support-only", async () => {
  const suffix = randomBytes(8).toString("hex");
  const actorUid = `reset-actor-${suffix}`;
  const adminUid = `reset-admin-${suffix}`;
  const rootUid = `reset-root-${suffix}`;
  const oldPassword = hex();
  await getAuth().createUser({ uid: actorUid, email: `${actorUid}@example.invalid`, password: oldPassword });
  await getAuth().createUser({ uid: adminUid, email: `${adminUid}@example.invalid`, password: oldPassword });
  await getAuth().createUser({ uid: rootUid, email: `${rootUid}@example.invalid`, password: oldPassword });
  await db.doc(`users/${actorUid}`).set({ username: "admin_operator", role: "admin", accountStatus: "active" });
  await db.doc(`users/${adminUid}`).set({ username: "pramod", role: "admin", accountStatus: "active" });
  await db.doc(`users/${rootUid}`).set({ username: "echelbee", role: "superadmin", accountStatus: "active" });

  const nextPassword = hex();
  await backend.adminSetEmployeePassword.run({
    auth: { uid: actorUid },
    data: { userId: adminUid, newPassword: nextPassword },
  });
  assert.equal(
    (await login("signInWithPassword", { email: `${adminUid}@example.invalid`, password: nextPassword })).length > 0,
    true,
  );
  await assert.rejects(
    backend.adminSetEmployeePassword.run({
      auth: { uid: actorUid },
      data: { userId: rootUid, newPassword: nextPassword },
    }),
    { code: "permission-denied" },
  );
  await login("signInWithPassword", { email: `${rootUid}@example.invalid`, password: oldPassword });
});
test("timeout task records a silent phone once, carries unknown signal values and stops at checkout", async () => {
  const uid = "timeout-employee",
    date = new Date(Date.now() + 19800000).toISOString().slice(0, 10);
  await db
    .doc("users/" + uid)
    .set({ role: "employee", accountStatus: "active" });
  await db.doc("activeEmployeeSessions/" + uid).set({ status: "active" });
  await db
    .doc("attendance/" + uid + "_" + date + "_in")
    .set({ eventAt: Timestamp.now() });
  const ref = db.doc("locationRequests/" + uid);
  const pending = {
    userId: uid,
    requestedByUid: "test-admin",
    status: "pending",
    requestId: "r1",
    attemptDate: date,
    consecutiveFailureCount: 2,
    timeoutSeconds: 5,
    requestedAt: Timestamp.fromMillis(Date.now() - 10000),
  };
  await ref.set(pending);
  await db.doc("locationRequestEvents/r1").set(pending);
  const run = (requestId) =>
    backend.expireLocationRequest.run({ data: { uid, requestId } });
  await run("r1");
  await run("r1");
  assert.equal((await ref.get()).get("consecutiveFailureCount"), 3);
  assert.equal(
    (await db.doc("locationAttemptEvents/manual_r1").get()).get(
      "mobileDataEnabled",
    ),
    null,
  );
  const attempt = await db.doc("locationAttemptEvents/manual_r1").get();
  await db
    .doc("locationFailureStates/" + uid + "_location_not_updated")
    .set({ count: 2 });
  const event = { params: { id: attempt.id }, data: attempt };
  await backend.recordMonitoringFailure.run(event);
  await backend.recordMonitoringFailure.run(event);
  assert.equal(
    (await db.collection("supportAlerts").where("userId", "==", uid).get())
      .size,
    1,
  );
  await db
    .doc("attendance/" + uid + "_" + date + "_out")
    .set({ eventAt: Timestamp.now() });
  await ref.set({ ...pending, requestId: "r2" });
  await run("r2");
  assert.equal((await ref.get()).get("status"), "outside_window");
  assert.equal((await ref.get()).get("consecutiveFailureCount"), 2);
});

test("GPS and confirmed cellular recoveries reset server counters and mail retries confirm acceptance", async () => {
  const uid = "recovery-employee";
  await db
    .doc("users/" + uid)
    .set({ role: "employee", accountStatus: "active" });
  const alerts = db.collection("supportAlerts");
  let firstId;
  for (let i = 1; i <= 3; i++) {
    const ref = db.doc("locationAttemptEvents/recovery_" + i);
    await ref.set({
      userId: uid,
      failureType: "location_not_updated",
      eventAt: Timestamp.now(),
      createdAt: Timestamp.now(),
      failureReason: "no_response_timeout",
      locationServicesEnabled: null,
      mobileDataEnabled: null,
    });
    await backend.recordMonitoringFailure.run({
      params: { id: ref.id },
      data: await ref.get(),
    });
  }
  const initial = await alerts.where("userId", "==", uid).get();
  assert.equal(initial.size, 1);
  firstId = initial.docs[0].id;
  await backend.resetLocationFailures.run({
    data: { data: () => ({ userId: uid, capturedAt: Timestamp.now() }) },
  });
  assert.equal(
    (
      await db
        .doc("locationFailureStates/" + uid + "_location_not_updated")
        .get()
    ).get("count"),
    0,
  );
  assert.equal((await alerts.doc(firstId).get()).get("status"), "resolved");
  const cellular = db.doc("locationFailureStates/" + uid + "_mobile_data_off");
  await cellular.set({ count: 2, lastFailureAt: Timestamp.now() });
  await backend.resetConnectivityFailures.run({
    params: { uid },
    data: {
      after: {
        data: () => ({ mobileDataEnabled: null, reportedAt: Timestamp.now() }),
      },
    },
  });
  assert.equal((await cellular.get()).get("count"), 2);
  await backend.resetConnectivityFailures.run({
    params: { uid },
    data: {
      after: {
        data: () => ({ mobileDataEnabled: true, reportedAt: Timestamp.now() }),
      },
    },
  });
  assert.equal((await cellular.get()).get("count"), 0);

  process.env.FSM_ALERT_WEBHOOK_SECRET = hex();
  const originalFetch = global.fetch;
  let calls = 0;
  global.fetch = async (url, options) => {
    assert.equal(url, "https://echelbee.in/fsm-portal/api/support-alert.php");
    assert.equal(options.headers["X-FSM-Signature"].length, 64);
    calls++;
    return { ok: true, json: async () => ({ sent: calls > 1 }) };
  };
  try {
    await assert.rejects(
      backend.deliverMonitoringMail.run({ data: { id: firstId } }),
    );
    assert.equal(
      (await alerts.doc(firstId).get()).get("emailStatus"),
      "failed",
    );
    await backend.deliverMonitoringMail.run({ data: { id: firstId } });
    await backend.deliverMonitoringMail.run({ data: { id: firstId } });
    assert.equal(calls, 2);
    assert.equal((await alerts.doc(firstId).get()).get("emailStatus"), "sent");
  } finally {
    global.fetch = originalFetch;
  }
});

test("server reconciles an accepted attendance fix once even if device upload is interrupted", async () => {
  const uid = "punch-reconcile";
  await db.doc("users/" + uid).set({
    fullName: "Synthetic Engineer",
    employeeId: "TEST",
    role: "employee",
    accountStatus: "active",
  });
  const capturedAt = Timestamp.now();
  const punch = {
    userId: uid,
    authSessionId: "verified-session",
    eventType: "checkOut",
    workDate: "2026-12-10",
    capturedAt,
    locationCapturedAt: capturedAt,
    locationStatus: "captured",
    latitude: 26.9,
    longitude: 75.7,
    accuracyMeters: 30,
    devicePlatform: "android",
    networkStatus: "offline",
  };
  const event = { data: { after: { data: () => punch } } };
  await backend.saveAttendanceLocation.run(event);
  await backend.saveAttendanceLocation.run(event);
  const results = await db
    .collection("locations")
    .where("userId", "==", uid)
    .get();
  assert.equal(results.size, 1);
  assert.equal(results.docs[0].get("source"), "attendance_check_out");
  assert.equal(
    (await db.doc("currentLocations/" + uid).get()).get("trackingStatus"),
    "stopped",
  );
});

test("legacy device IDs migrate only for a matching installation and future exits keep access", async () => {
  const uid = "legacy-employee",
    email = "legacy@example.invalid",
    password = hex();
  await getAuth().createUser({ uid, email, password });
  await db.doc("users/" + uid).set({
    role: "employee",
    accountStatus: "active",
    exitDateAt: Timestamp.fromMillis(Date.now() + 86400000),
  });
  const device = {
    deviceId: hex(),
    hardwareDeviceId: hex(),
    proof: hex(),
    deviceLabel: "Legacy",
    platform: "android",
    appVersion: "60",
  };
  await db.doc("activeEmployeeSessions/" + uid).set({
    uid,
    status: "active",
    deviceId: device.deviceId + hex(),
    sessionId: hex(),
    updatedAt: Timestamp.now(),
    appVersion: "57",
  });
  const token = await getAuth().verifyIdToken(
    await login("signInWithPassword", { email, password }),
  );
  await assert.rejects(
    backend.claimEmployeeDevice.run({
      auth: { uid, token },
      data: { ...device, deviceId: hex(), hardwareDeviceId: hex() },
    }),
    { code: "already-exists" },
  );
  const result = await backend.claimEmployeeDevice.run({
    auth: { uid, token },
    data: device,
  });
  assert.equal(result.sessionId.length, 64);
  assert.equal(
    (await db.doc("activeEmployeeSessions/" + uid).get()).get("deviceId"),
    device.deviceId,
  );
});


test("any successful location breaks the failure streak, including delayed delivery", async () => {
  const uid = "counter68-employee";
  await db.doc("users/" + uid).set({fullName:"Synthetic Counter QA",employeeId:"QA68",accountStatus:"active"});
  await db.doc("appSettings/organization").set({locationFailureThreshold:3},{merge:true});
  const state = db.doc("locationFailureStates/" + uid + "_location_not_updated");
  const coordinator = db.doc("locationRequests/" + uid);
  const base = Date.now() - 60000;
  const at = n => Timestamp.fromMillis(base + n * 1000);
  async function fail(id, n) {
    const ref = db.doc("locationAttemptEvents/" + uid + "_" + id);
    await ref.set({userId:uid,failureType:"location_not_updated",eventAt:at(n),createdAt:at(n),failureReason:"request_timeout"});
    const event = {params:{id:ref.id},data:await ref.get()};
    await backend.recordMonitoringFailure.run(event);
    return event;
  }
  await fail("one",1); await fail("two",2);
  assert.equal((await state.get()).get("count"),2);
  await db.doc("currentLocations/" + uid).set({userId:uid,capturedAt:at(3)});
  // The success handler deliberately has not run when this failure arrives.
  await fail("after_success",4);
  assert.equal((await state.get()).get("count"),1);
  assert.equal((await db.collection("supportAlerts").where("userId","==",uid).get()).size,0);
  await backend.resetLocationFailures.run({data:{data:()=>({userId:uid,capturedAt:at(3)})}});
  assert.equal((await state.get()).get("count"),1);
  await fail("new_two",5); const third = await fail("new_three",6);
  await backend.recordMonitoringFailure.run(third);
  let incidents = await db.collection("supportAlerts").where("userId","==",uid).get();
  assert.equal(incidents.size,1);
  await coordinator.set({userId:uid,status:"timed_out",consecutiveFailureCount:3,requestedAt:at(5),respondedAt:at(6)});
  await db.doc("currentLocations/" + uid).set({userId:uid,capturedAt:at(7)});
  await backend.resetLocationFailures.run({data:{data:()=>({userId:uid,capturedAt:at(7)})}});
  assert.equal((await state.get()).get("count"),0);
  assert.equal((await coordinator.get()).get("consecutiveFailureCount"),0);
  assert.equal((await db.doc("supportAlerts/"+incidents.docs[0].id).get()).get("status"),"resolved");
  await fail("late_old_failure",2);
  assert.equal((await state.get()).get("count"),0);
  await fail("cycle_two_one",8); await fail("cycle_two_two",9); await fail("cycle_two_three",10);
  incidents = await db.collection("supportAlerts").where("userId","==",uid).get();
  assert.equal(incidents.size,2);
  const open = incidents.docs.find(d=>d.get("status")==="open");
  await db.doc("currentLocations/" + uid).set({userId:uid,capturedAt:at(11)});
  await fail("new_failure_after_second_success",12);
  assert.equal((await state.get()).get("count"),1);
  assert.equal((await open.ref.get()).get("status"),"resolved");
});
