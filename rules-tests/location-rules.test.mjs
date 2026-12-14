import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { after, before, beforeEach, test } from "node:test";
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from "@firebase/rules-unit-testing";
import {
  Timestamp,
  doc,
  serverTimestamp,
  setDoc,
  updateDoc,
  writeBatch,
  getDoc,
  getDocs,
  collection,
  query,
  where,
} from "firebase/firestore";

const projectId = "demo-echelbee-location-rules";
const workDate = "2026-12-08";
const employeeUid = "employee-test-uid";
const adminUid = "admin-test-uid";
const sessionId = `${employeeUid}_${workDate}`;
const authSessionId = "test-active-session";
let env;

function attendancePunch(eventType, at) {
  return {
    userId: employeeUid,
    eventType,
    workDate,
    eventAt: Timestamp.fromDate(at),
    capturedAt: Timestamp.fromDate(at),
    voided: false,
  };
}

async function seedShift({
  checkedOut = false,
  override = null,
  checkInAgeHours = 4,
  checkOutAgeHours = 0.5,
} = {}) {
  const now = Date.now();
  const checkInAt = new Date(now - checkInAgeHours * 60 * 60 * 1000);
  const checkOutAt = new Date(now - checkOutAgeHours * 60 * 60 * 1000);
  await env.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, "users", employeeUid), {
      fullName: "Test Engineer",
      username: "testengineer",
      employeeId: "TEST-01",
      role: "employee",
      accountStatus: "active",
    });
    await setDoc(doc(db, "users", adminUid), {
      fullName: "Test Admin",
      username: "testadmin",
      employeeId: "ADMIN-01",
      role: "admin",
      accountStatus: "active",
    });
    await setDoc(doc(db, "activeEmployeeSessions", employeeUid), {
      uid: employeeUid,
      sessionId: authSessionId,
      status: "active",
    });
    await setDoc(
      doc(db, "attendance", `${employeeUid}_${workDate}_in`),
      attendancePunch("checkIn", checkInAt),
    );
    if (checkedOut) {
      await setDoc(
        doc(db, "attendance", `${employeeUid}_${workDate}_out`),
        attendancePunch("checkOut", checkOutAt),
      );
    }
    if (override) {
      await setDoc(doc(db, "locationOverrides", employeeUid), override);
    }
  });
  return { now, checkInAt, checkOutAt };
}

function locationCapture({
  capturedAt,
  networkStatus = "online",
  session = authSessionId,
}) {
  return {
    userId: employeeUid,
    authSessionId: session,
    employeeName: "Test Engineer",
    employeeId: "TEST-01",
    workDate,
    attendanceSessionId: sessionId,
    source: "automatic",
    latitude: 26.9124,
    longitude: 75.7873,
    accuracyMeters: 25,
    capturedAt: Timestamp.fromDate(capturedAt),
    serverSyncedAt: serverTimestamp(),
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    fetchStatus: "success",
    devicePlatform: "android",
    networkStatus,
    locationServicesEnabled: true,
    trackingStatus: "active",
    syncStatus: "synced",
    eventId: `test-${capturedAt.getTime()}`,
  };
}

before(async () => {
  const rules = await readFile(
    new URL("../firestore.rules", import.meta.url),
    "utf8",
  );
  env = await initializeTestEnvironment({
    projectId,
    firestore: { rules },
  });
});

beforeEach(async () => env.clearFirestore());
after(async () => env.cleanup());

test("location writes are rejected after the employee login session changes", async () => {
  const { now } = await seedShift();
  await env.withSecurityRulesDisabled(async (context) => {
    await updateDoc(
      doc(context.firestore(), "activeEmployeeSessions", employeeUid),
      {
        sessionId: "replacement-session",
      },
    );
  });
  const employeeDb = env
    .authenticatedContext(employeeUid, { fsmSession: authSessionId })
    .firestore();
  await assertFails(
    setDoc(
      doc(employeeDb, "locations", "old-login-session-capture"),
      locationCapture({
        capturedAt: new Date(now - 60_000),
        session: authSessionId,
      }),
    ),
  );
  await assertSucceeds(
    setDoc(
      doc(
        env
          .authenticatedContext(employeeUid, {
            fsmSession: "replacement-session",
          })
          .firestore(),
        "locations",
        "new-login-session-capture",
      ),
      locationCapture({
        capturedAt: new Date(now - 30_000),
        session: "replacement-session",
      }),
    ),
  );
});

test("employee can save a real location capture during an active checked-in shift", async () => {
  const { now } = await seedShift();
  const employeeDb = env
    .authenticatedContext(employeeUid, { fsmSession: authSessionId })
    .firestore();
  await assertSucceeds(
    setDoc(
      doc(employeeDb, "locations", "active-shift-capture"),
      locationCapture({ capturedAt: new Date(now - 60_000) }),
    ),
  );
});

test("current location advances only to a newer capture timestamp", async () => {
  const { now } = await seedShift();
  const employeeDb = env
    .authenticatedContext(employeeUid, { fsmSession: authSessionId })
    .firestore();
  const current = doc(employeeDb, "currentLocations", employeeUid);
  await assertSucceeds(
    setDoc(
      current,
      locationCapture({ capturedAt: new Date(now - 2 * 60_000) }),
    ),
  );
  await assertSucceeds(
    setDoc(current, locationCapture({ capturedAt: new Date(now - 60_000) })),
  );
  await assertFails(
    setDoc(
      current,
      locationCapture({ capturedAt: new Date(now - 3 * 60_000) }),
    ),
  );
});

test("employee cannot add a live location after checkout without an exception", async () => {
  const { now, checkOutAt } = await seedShift({ checkedOut: true });
  const employeeDb = env
    .authenticatedContext(employeeUid, { fsmSession: authSessionId })
    .firestore();
  await assertFails(
    setDoc(
      doc(employeeDb, "locations", "post-checkout-capture"),
      locationCapture({
        capturedAt: new Date(Math.max(now - 60_000, checkOutAt.getTime() + 1)),
      }),
    ),
  );
});

test("pre-checkout exception permits captures only through its fixed 24-hour expiry", async () => {
  const now = Date.now();
  const enabledAt = new Date(now - 60 * 60 * 1000);
  const checkOutAt = new Date(now - 30 * 60 * 1000);
  const expiresAt = new Date(enabledAt.getTime() + 24 * 60 * 60 * 1000);
  await seedShift({
    checkedOut: true,
    override: {
      employeeUid,
      status: "active",
      enabledByUid: adminUid,
      enabledAt: Timestamp.fromDate(enabledAt),
      expiresAt: Timestamp.fromDate(expiresAt),
      workDate,
      attendanceSessionId: sessionId,
      reason: "Approved emergency coverage",
      updatedAt: Timestamp.fromDate(enabledAt),
    },
  });
  assert.ok(enabledAt < checkOutAt);
  assert.ok(Date.now() < expiresAt.getTime());
  const employeeDb = env
    .authenticatedContext(employeeUid, { fsmSession: authSessionId })
    .firestore();
  await assertSucceeds(
    setDoc(
      doc(employeeDb, "locations", "exception-capture"),
      locationCapture({ capturedAt: new Date(now - 10 * 60 * 1000) }),
    ),
  );
});

test("offline queued fix captured during the exception can sync after expiry", async () => {
  const { now, checkOutAt } = await seedShift({
    checkedOut: true,
    checkInAgeHours: 31,
    checkOutAgeHours: 29,
  });
  const enabledAt = new Date(checkOutAt.getTime() - 60 * 60 * 1000);
  const expiresAt = new Date(enabledAt.getTime() + 24 * 60 * 60 * 1000);
  await env.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), "locationOverrides", employeeUid), {
      employeeUid,
      status: "active",
      enabledByUid: adminUid,
      enabledAt: Timestamp.fromDate(enabledAt),
      expiresAt: Timestamp.fromDate(expiresAt),
      workDate,
      attendanceSessionId: sessionId,
      reason: "Approved emergency coverage",
      updatedAt: Timestamp.fromDate(enabledAt),
    });
  });
  assert.ok(checkOutAt > enabledAt && checkOutAt < expiresAt);
  assert.ok(now > expiresAt.getTime());
  const employeeDb = env
    .authenticatedContext(employeeUid, { fsmSession: authSessionId })
    .firestore();
  await assertSucceeds(
    setDoc(
      doc(employeeDb, "locations", "offline-exception-capture"),
      locationCapture({
        capturedAt: new Date(checkOutAt.getTime() + 10 * 60 * 1000),
        networkStatus: "offline",
      }),
    ),
  );
});

test("administrator may arm exception only before checkout", async () => {
  const { now } = await seedShift();
  const adminDb = env.authenticatedContext(adminUid).firestore();
  const enabledAt = new Date(now - 10_000);
  await assertSucceeds(
    setDoc(doc(adminDb, "locationOverrides", employeeUid), {
      employeeUid,
      status: "active",
      enabledByUid: adminUid,
      enabledAt: serverTimestamp(),
      expiresAt: Timestamp.fromDate(
        new Date(enabledAt.getTime() + 23 * 60 * 60 * 1000),
      ),
      workDate,
      attendanceSessionId: sessionId,
      reason: "Approved overnight customer deployment",
      updatedAt: serverTimestamp(),
    }),
  );
});

test("administrator cannot newly arm an exception after checkout", async () => {
  const { now } = await seedShift({ checkedOut: true });
  const adminDb = env.authenticatedContext(adminUid).firestore();
  await assertFails(
    setDoc(doc(adminDb, "locationOverrides", employeeUid), {
      employeeUid,
      status: "active",
      enabledByUid: adminUid,
      enabledAt: serverTimestamp(),
      expiresAt: Timestamp.fromDate(new Date(now + 12 * 60 * 60 * 1000)),
      workDate,
      attendanceSessionId: sessionId,
      reason: "Too late after checkout",
      updatedAt: serverTimestamp(),
    }),
  );
});

test("request event creation must be paired atomically with the matching request", async () => {
  await seedShift();
  const adminDb = env.authenticatedContext(adminUid).firestore();
  const requestId = "request-test-001";
  const batch = writeBatch(adminDb);
  batch.set(doc(adminDb, "locationRequests", employeeUid), {
    userId: employeeUid,
    requestId,
    status: "pending",
    requestedByUid: adminUid,
    requestedAt: serverTimestamp(),
    attemptCount: 1,
    attemptDate: workDate,
    timeoutSeconds: 45,
    consecutiveFailureCount: 0,
  });
  batch.set(doc(adminDb, "locationRequestEvents", requestId), {
    userId: employeeUid,
    requestId,
    requestedByUid: adminUid,
    attemptNumber: 1,
    attemptDate: workDate,
    timeoutSeconds: 45,
    status: "pending",
    requestedAt: serverTimestamp(),
    createdAt: serverTimestamp(),
  });
  await assertSucceeds(batch.commit());

  const badId = "request-test-002";
  await assertFails(
    setDoc(doc(adminDb, "locationRequestEvents", badId), {
      userId: employeeUid,
      requestId: badId,
      requestedByUid: adminUid,
      attemptNumber: 2,
      attemptDate: workDate,
      timeoutSeconds: 45,
      status: "pending",
      requestedAt: serverTimestamp(),
      createdAt: serverTimestamp(),
    }),
  );
});

test("location request timeout and request history must transition together", async () => {
  const { now } = await seedShift();
  const adminDb = env.authenticatedContext(adminUid).firestore();
  const requestId = "request-timeout-001";
  const requestedAt = Timestamp.fromDate(new Date(now - 10 * 60 * 1000));
  await env.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, "locationRequests", employeeUid), {
      userId: employeeUid,
      requestId,
      status: "pending",
      requestedByUid: adminUid,
      requestedAt,
      attemptCount: 1,
      attemptDate: workDate,
      timeoutSeconds: 5,
      consecutiveFailureCount: 0,
    });
    await setDoc(doc(db, "locationRequestEvents", requestId), {
      userId: employeeUid,
      requestId,
      requestedByUid: adminUid,
      attemptNumber: 1,
      attemptDate: workDate,
      timeoutSeconds: 5,
      status: "pending",
      requestedAt,
      createdAt: requestedAt,
    });
  });
  const batch = writeBatch(adminDb);
  batch.update(doc(adminDb, "locationRequests", employeeUid), {
    status: "timed_out",
    responseRequestId: requestId,
    respondedAt: serverTimestamp(),
    failureReason: "no_response_timeout",
    consecutiveFailureCount: 1,
  });
  batch.update(doc(adminDb, "locationRequestEvents", requestId), {
    status: "timed_out",
    responseRequestId: requestId,
    respondedAt: serverTimestamp(),
    failureReason: "no_response_timeout",
  });
  batch.set(doc(adminDb, "locationAttemptEvents", `manual_${requestId}`), {
    userId: employeeUid,
    attemptId: `manual_${requestId}`,
    requestId,
    attemptNumber: 1,
    source: "admin_manual",
    status: "failed",
    failureType: "location_not_updated",
    failureReason: "no_response_timeout",
    locationServicesEnabled: null,
    mobileDataEnabled: null,
    requestedByUid: adminUid,
    eventAt: serverTimestamp(),
    createdAt: serverTimestamp(),
  });
  await assertSucceeds(batch.commit());

  await assertFails(
    updateDoc(doc(adminDb, "locationRequestEvents", requestId), {
      status: "outside_window",
      failureReason: "outside_monitoring_window",
    }),
  );
});

test("device outbox can check an unused own history ID without reading a coworker record", async () => {
  await seedShift();
  const db = env
    .authenticatedContext(employeeUid, { fsmSession: authSessionId })
    .firestore();
  await assertSucceeds(getDoc(doc(db, "locations", employeeUid + "_auto_123")));
  await assertFails(getDoc(doc(db, "locations", "coworker_auto_123")));
  await assertSucceeds(
    getDocs(query(collection(db, "holidays"), where("isDeleted", "==", false))),
  );
});

test("password-only and revoked tokens cannot use an employee attendance session", async () => {
  await seedShift();
  for (const claims of [{}, { fsmSession: "revoked-session" }]) {
    const db = env.authenticatedContext(employeeUid, claims).firestore();
    await assertFails(getDoc(doc(db, "attendance", sessionId + "_in")));
    await assertFails(
      setDoc(doc(db, "activeEmployeeSessions", employeeUid), {
        status: "active",
      }),
    );
  }
});

test("online punch uses server time and exports its exact punch-time location after checkout", async () => {
  const { now } = await seedShift();
  const employeeDb = env
    .authenticatedContext(employeeUid, { fsmSession: authSessionId })
    .firestore();
  const out = doc(employeeDb, "attendance", sessionId + "_out");
  const captured = Timestamp.fromMillis(now - 2000);
  const values = {
    userId: employeeUid,
    eventType: "checkOut",
    workDate: indiaDate(Date.now()),
    authSessionId,
    eventAt: serverTimestamp(),
    createdAt: serverTimestamp(),
    capturedAt: Timestamp.fromMillis(now - 1000),
    locationCapturedAt: captured,
    latitude: 26.9124,
    longitude: 75.7873,
    accuracyMeters: 25,
    locationStatus: "captured",
    devicePlatform: "android",
    networkStatus: "online",
  };
  // Seed the business date used by the actual server clock.
  const date = values.workDate;
  await env.withSecurityRulesDisabled(async (context) => {
    await setDoc(
      doc(context.firestore(), "attendance", employeeUid + "_" + date + "_in"),
      attendancePunch("checkIn", new Date(now - 3600000)),
    );
  });
  const outRef = doc(
    employeeDb,
    "attendance",
    employeeUid + "_" + date + "_out",
  );
  await assertFails(
    setDoc(outRef, { ...values, eventAt: Timestamp.fromMillis(now - 5000) }),
  );
  await assertSucceeds(setDoc(outRef, values));
  const fix = {
    ...locationCapture({ capturedAt: captured.toDate() }),
    source: "attendance_check_out",
    workDate: date,
    attendanceSessionId: employeeUid + "_" + date,
    eventId: employeeUid + "_punch_" + date + "_out",
  };
  await assertSucceeds(setDoc(doc(employeeDb, "locations", fix.eventId), fix));
  await assertFails(setDoc(outRef, values));
});

function indiaDate(milliseconds) {
  return new Date(milliseconds + 19800000).toISOString().slice(0, 10);
}

test("approved payroll cannot be recalculated and an offline punch needs an audited approval", async () => {
  const { now } = await seedShift();
  const adminDb = env.authenticatedContext(adminUid).firestore();
  const entry = doc(adminDb, "payrollEntries", "test-payroll");
  await env.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), "payrollEntries", "test-payroll"), {
      userId: employeeUid,
      period: "2026-10",
      status: "processed",
      netPay: 10000,
    });
  });
  await assertFails(updateDoc(entry, { netPay: 5000 }));
  await assertSucceeds(
    updateDoc(entry, {
      status: "paid",
      paidByUid: adminUid,
      paidAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }),
  );
  await assertFails(updateDoc(entry, { status: "draft" }));
  const ref = doc(adminDb, "attendance", sessionId + "_in");
  await env.withSecurityRulesDisabled(async (context) => {
    await updateDoc(doc(context.firestore(), "attendance", sessionId + "_in"), {
      networkStatus: "offline",
    });
  });
  await assertFails(
    updateDoc(ref, {
      clockApprovedBy: adminUid,
      clockApprovedAt: serverTimestamp(),
      clockAuditId: "missing-audit",
    }),
  );
  const batch = writeBatch(adminDb);
  batch.set(doc(adminDb, "auditLogs", "clock-review"), {
    action: "offline_attendance_review",
    recordIds: [ref.id],
    createdAt: serverTimestamp(),
  });
  batch.update(ref, {
    clockApprovedBy: adminUid,
    clockApprovedAt: serverTimestamp(),
    clockAuditId: "clock-review",
  });
  await assertSucceeds(batch.commit());
});

test("standard attendance replacement archives both original punches atomically", async () => {
  await seedShift({ checkedOut: true });
  const db = env.authenticatedContext(adminUid).firestore();
  const batch = writeBatch(db);
  for (const [suffix, eventType] of [
    ["in", "checkIn"],
    ["out", "checkOut"],
  ]) {
    const ref = doc(db, "attendance", sessionId + "_" + suffix);
    const before = (await getDoc(ref)).data();
    batch.set(doc(db, "attendanceArchives", ref.id), {
      userId: employeeUid,
      workDate,
      eventType,
      latest: {
        punch: before,
        archivedAt: serverTimestamp(),
        archivedByUid: adminUid,
        clearRequestId: "atomic-default",
      },
      history: [],
    });
    batch.set(ref, {
      userId: employeeUid,
      workDate,
      eventType,
      eventAt: Timestamp.fromMillis(Date.now() - 100000),
      source: "admin_standard_day",
      adminUid,
      createdAt: serverTimestamp(),
    });
  }
  await assertSucceeds(batch.commit());
});

test('locked attendance rejects direct administrative changes and clients cannot finalize payroll', async()=>{
  await seedShift();
  await env.withSecurityRulesDisabled(async context=>{
    await setDoc(doc(context.firestore(),'monthlyAttendance',employeeUid+'_'+workDate.slice(0,7)),{userId:employeeUid,period:workDate.slice(0,7),locked:true,status:'attendance_locked'});
  });
  const db=env.authenticatedContext(adminUid).firestore();
  await assertFails(updateDoc(doc(db,'attendance',sessionId+'_in'),{voided:true,voidedByUid:adminUid,voidedAt:serverTimestamp(),voidRequestId:'blocked-after-lock'}));
  await assertFails(setDoc(doc(db,'payrollEntries',employeeUid+'_2026-10'),{userId:employeeUid,period:'2026-10',status:'processed',netPay:10000}));
  await assertFails(setDoc(doc(db,'monthlyAttendance','forged-approval'),{userId:employeeUid,locked:true,status:'attendance_locked'}));
});

test('employees see finalized payroll only and cannot change web permission or counter verification',async()=>{
  await seedShift();
  await env.withSecurityRulesDisabled(async context=>{
    const db=context.firestore();
    await setDoc(doc(db,'payrollEntries','draft-own'),{userId:employeeUid,period:'2026-10',status:'draft'});
    await setDoc(doc(db,'payrollEntries','final-own'),{userId:employeeUid,period:'2026-09',status:'processed',netPay:10000});
    await setDoc(doc(db,'payrollEntries','final-other'),{userId:'other-employee',period:'2026-09',status:'processed'});
    await setDoc(doc(db,'machines','test-machine'),{historyReaderUids:[employeeUid],isDeleted:false});
    await setDoc(doc(db,'machines','test-machine','counterReadings','r1'),{status:'pending_verification',counters:{total:100}});
  });
  const db=env.authenticatedContext(employeeUid,{fsmSession:authSessionId}).firestore();
  await assertFails(getDoc(doc(db,'payrollEntries','draft-own')));
  await assertSucceeds(getDoc(doc(db,'payrollEntries','final-own')));
  await assertFails(getDoc(doc(db,'payrollEntries','final-other')));
  await assertSucceeds(getDocs(query(collection(db,'payrollEntries'),where('userId','==',employeeUid),where('status','in',['processed','paid']))));
  await assertFails(updateDoc(doc(db,'users',employeeUid),{webAccessEnabled:true}));
  await assertSucceeds(getDoc(doc(db,'machines','test-machine','counterReadings','r1')));
  await assertFails(updateDoc(doc(db,'machines','test-machine','counterReadings','r1'),{status:'verified'}));
});

test('web permission and a separate web claim are both required without disrupting native access',async()=>{
  await seedShift();
  await env.withSecurityRulesDisabled(async context=>{
    const db=context.firestore();
    await setDoc(doc(db,'employeeWebSessions',employeeUid),{uid:employeeUid,sessionId:'web-session',status:'active'});
    await setDoc(doc(db,'notifications','web-notice'),{userId:employeeUid,title:'Test',message:'Synthetic'});
  });
  const web=env.authenticatedContext(employeeUid,{fsmWebSession:'web-session'}).firestore();
  await assertFails(getDoc(doc(web,'notifications','web-notice')));
  await env.withSecurityRulesDisabled(async context=>updateDoc(doc(context.firestore(),'users',employeeUid),{webAccessEnabled:true}));
  await assertSucceeds(getDoc(doc(web,'notifications','web-notice')));
  await assertFails(updateDoc(doc(web,'employeeWebSessions',employeeUid),{sessionId:'forged'}));
  await env.withSecurityRulesDisabled(async context=>updateDoc(doc(context.firestore(),'users',employeeUid),{webAccessEnabled:false}));
  await assertFails(getDoc(doc(web,'notifications','web-notice')));
  const native=env.authenticatedContext(employeeUid,{fsmSession:authSessionId}).firestore();
  await assertSucceeds(getDoc(doc(native,'notifications','web-notice')));
});
