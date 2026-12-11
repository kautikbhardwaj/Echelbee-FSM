"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { createWorker } = require("./worker");
if (
  !process.env.FIRESTORE_EMULATOR_HOST ||
  process.env.GCLOUD_PROJECT !== "demo-echelbee-location-rules"
)
  throw Error("Local demo emulator required");
initializeApp({ projectId: "demo-echelbee-location-rules" });
const db = getFirestore();
async function until(predicate) {
  const end = Date.now() + 7000;
  while (Date.now() < end) {
    if (await predicate()) return;
    await new Promise((r) => setTimeout(r, 50));
  }
  assert.fail("Worker did not reach its expected state");
}
test("pending tasks survive a worker restart and execute once", async () => {
  let count = 0;
  const handlers = {
    expireLocationRequest: async () => {
      count++;
    },
    deliverMonitoringMail: async () => {},
    watchLocationRequest: async () => {},
    queueMonitoringMail: async () => {},
    recordMonitoringFailure: async () => {},
    resetLocationFailures: async () => {},
    resetConnectivityFailures: async () => {},
    saveAttendanceLocation: async () => {},
  };
  const options = {
    db,
    monitoring: () => handlers,
    log: (...values) => console.error(...values),
  };
  let worker = createWorker(options);
  try {
    await worker.schedule(
      "expireLocationRequest",
      { uid: "durable-worker-case", requestId: "durable-one" },
      { scheduleTime: new Date(Date.now() + 500) },
    );
    await worker.start();
    await until(() => worker.status().ready);
    worker.stop();
    worker = createWorker(options);
    await worker.start();
    await until(() => count === 1);
    await worker.schedule("expireLocationRequest", {
      uid: "durable-worker-case",
      requestId: "durable-one",
    });
    await new Promise((r) => setTimeout(r, 200));
    assert.equal(count, 1);
  } finally {
    worker.stop();
    await db.terminate();
  }
});
