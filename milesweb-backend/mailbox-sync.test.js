"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { createMailboxSync, classifyEmail, MAILBOXES } = require("./mailbox-sync");

test("mail classification catches the supported operational categories", () => {
  assert.equal(classifyEmail("Paper jam", "copier repair needed"), "service");
  assert.equal(classifyEmail("Please install", "new copier setup"), "installation");
  assert.equal(classifyEmail("RFQ", "share your quotation"), "sales");
  assert.equal(classifyEmail("Payment due", "invoice attached"), "accounts");
  assert.equal(classifyEmail("Hello", "Good morning"), "other");
});

test("sync stores each mailbox record once and leaves excluded messages unanalysed", async () => {
  const records = new Map();
  const messages = [];
  const db = {
    doc(path) {
      if (path === "users/admin-1" || path === "users/admin") {
        return { get: async () => ({ exists: true, data: () => ({ role: "admin", accountStatus: "active" }) }) };
      }
      if (path === "adminCommunicationSettings/email") {
        return { get: async () => ({ get: key => key === "excludedValues" ? ["skip@example.com"] : null }) };
      }
      return { get: async () => ({ exists: records.has(path.split("/").at(-1)) }) };
    },
    collection(name) {
      return { doc(id) { return { get: async () => ({ exists: records.has(id) }), create: async row => { records.set(id, row); messages.push(row); } }; } };
    },
  };
  class FakeImap {
    constructor(options) { this.address = options.auth.user; this.mailbox = { uidValidity: "5", exists: 1 }; }
    async connect() {}
    async getMailboxLock() { return { release() {} }; }
    async *fetch() { yield { uid: 1, source: Buffer.from(this.address), internalDate: new Date("2026-12-20T04:00:00Z"), envelope: {} }; }
    async logout() {}
  }
  const mailboxes = [...MAILBOXES].map(address => ({ address, host: "mail.example", port: 993, user: address, password: "secret" }));
  const sync = createMailboxSync({
    db,
    actor: async (_auth, options) => { assert.equal(options.administrator, true); return { uid: "admin-1" }; },
    fail(code) { throw new Error(code); },
    stamp: () => "created",
    mailboxes,
    ImapClient: FakeImap,
    parse: async source => ({ from: { value: [{ address: source.toString() === "support@echelbee.com" ? "skip@example.com" : "customer@example.com" }] }, subject: "Service request", text: "Copier repair required", messageId: source.toString() }),
  });
  const first = await sync.syncAdminMailboxes({ auth: { uid: "admin-1" } });
  assert.equal(first.mailboxes, 4);
  assert.equal(first.newRecords, 4);
  assert.equal(first.excludedRecords, 1);
  assert.equal(messages.find(item => item.recordClass === "other").summary, "");
  const second = await sync.syncAdminMailboxes({ auth: { uid: "admin-1" } });
  assert.equal(second.newRecords, 0);
  assert.equal(records.size, 4);
});

test("sync requires every mailbox credential to stay on the backend", async () => {
  const sync = createMailboxSync({
    db: {}, actor: async () => ({ uid: "admin" }),
    fail(code) { throw new Error(code); }, stamp: () => null,
    mailboxes: [],
  });
  const db = { doc: () => ({ get: async () => ({ exists: true, data: () => ({ role: "admin", accountStatus: "active" }) }) }) };
  const blocked = createMailboxSync({ db, actor: async () => ({ uid: "admin" }), fail(code) { throw new Error(code); }, stamp: () => null, mailboxes: [] });
  await assert.rejects(blocked.syncAdminMailboxes({ auth: { uid: "admin" } }), /failed-precondition/);
});
