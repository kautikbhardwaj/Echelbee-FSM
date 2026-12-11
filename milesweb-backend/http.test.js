"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { createHttpServer } = require("./server");
test("HTTP routes require a verified bearer token, reject untrusted origins and return structured results", async () => {
  const server = createHttpServer({
    authApi: {
      verifyIdToken: async (token, revoked) => {
        assert.equal(token, "test-token");
        assert.equal(revoked, true);
        return { uid: "test-employee" };
      },
    },
    sessions: {
      claimEmployeeDevice: async ({ auth, data }) => ({
        uid: auth.uid,
        value: data.value,
      }),
    },
    worker: { status: () => ({ ready: true, streams: [] }) },
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const base = "http://127.0.0.1:" + server.address().port + "/fsm-api/";
  try {
    assert.equal((await fetch(base + "health")).status, 200);
    assert.equal(
      (
        await fetch(base + "claimEmployeeDevice", {
          method: "POST",
          body: "{}",
        })
      ).status,
      401,
    );
    assert.equal(
      (
        await fetch(base + "claimEmployeeDevice", {
          method: "POST",
          headers: { Origin: "https://untrusted.invalid" },
          body: "{}",
        })
      ).status,
      403,
    );
    const response = await fetch(base + "claimEmployeeDevice", {
      method: "POST",
      headers: { Authorization: "Bearer test-token" },
      body: JSON.stringify({ value: 42 }),
    });
    assert.deepEqual(await response.json(), {
      data: { uid: "test-employee", value: 42 },
    });
    assert.equal(
      (
        await fetch(base + "claimEmployeeDevice", {
          method: "POST",
          headers: { Authorization: "Bearer test-token" },
          body: "bad-json",
        })
      ).status,
      400,
    );
    assert.equal((await fetch(base + "private/runtime.json")).status, 404);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});
