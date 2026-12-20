"use strict";

const { createHash } = require("node:crypto");
const { ImapFlow } = require("imapflow");
const { simpleParser } = require("mailparser");

const MAILBOXES = new Set([
  "pramod@echelbee.com",
  "support@echelbee.com",
  "admin@echelbee.in",
  "support@echelbee.in",
]);

function classifyEmail(subject, body) {
  const text = `${subject} ${body}`.toLowerCase();
  if (/\b(service|repair|breakdown|copier fault|toner|paper jam)\b/.test(text)) return "service";
  if (/\b(install|installation|commission|setup)\b/.test(text)) return "installation";
  if (/\b(quote|quotation|tender|purchase order|pricing|rfq|sales)\b/.test(text)) return "sales";
  if (/\b(requirement|enquiry|inquiry|proposal|need|request)\b/.test(text)) return "requirement";
  if (/\b(invoice|payment|accounts|payroll|salary|gst|receipt)\b/.test(text)) return "accounts";
  return "other";
}

function digest(value) {
  return createHash("sha256").update(value).digest("hex").slice(0, 48);
}

function emailAddress(value) {
  if (typeof value === "string") return value.trim().toLowerCase();
  if (Array.isArray(value)) return emailAddress(value[0]);
  return value?.value?.[0]?.address?.trim().toLowerCase() || "";
}

function createMailboxSync({ db, fail, stamp, mailboxes = [], ImapClient = ImapFlow, parse = simpleParser }) {
  async function syncAdminMailboxes({ auth }) {
    if (!auth?.uid) fail("unauthenticated", "Sign in again.");
    const profile = await db.doc(`users/${auth.uid}`).get();
    const account = profile.data() || {};
    const role = String(account.role || "").toLowerCase().replace(/[_\s-]/g, "");
    if (!profile.exists || account.accountStatus !== "active" || account.isDeleted === true ||
        !["admin", "superadmin"].includes(role) ||
        (role === "superadmin" && String(account.username || "").toLowerCase() !== "echelbee")) {
      fail("permission-denied", "Administrator access is required.");
    }
    const administrator = { uid: auth.uid };
    if (!Array.isArray(mailboxes) || mailboxes.length !== MAILBOXES.size) {
      fail("failed-precondition", "Mailbox connection is not configured on the secure server.");
    }
    const configured = new Map();
    for (const item of mailboxes) {
      const address = String(item?.address || "").trim().toLowerCase();
      if (!MAILBOXES.has(address) || configured.has(address) ||
          !item.host || !item.user || !item.password ||
          !Number.isInteger(Number(item.port)) || Number(item.port) < 1 || Number(item.port) > 65535) {
        fail("failed-precondition", "One or more mailbox connections need valid secure settings.");
      }
      configured.set(address, item);
    }
    if ([...MAILBOXES].some(address => !configured.has(address))) {
      fail("failed-precondition", "All four mailbox connections must be configured.");
    }

    const setting = await db.doc("adminCommunicationSettings/email").get();
    const excluded = new Set((setting.get("excludedValues") || []).map(value => String(value).toLowerCase()));
    const result = { mailboxes: 0, newRecords: 0, excludedRecords: 0, errors: [] };

    for (const address of MAILBOXES) {
      const config = configured.get(address);
      const client = new ImapClient({
        host: config.host,
        port: Number(config.port),
        secure: config.secure !== false,
        auth: { user: config.user, pass: config.password },
        logger: false,
        socketTimeout: 20000,
        greetingTimeout: 15000,
        connectionTimeout: 15000,
      });
      try {
        await client.connect();
        const lock = await client.getMailboxLock(config.folder || "INBOX");
        try {
          const mailbox = client.mailbox;
          const uidValidity = String(mailbox?.uidValidity || "unknown");
          const total = Number(mailbox?.exists || 0);
          if (total < 1) {
            result.mailboxes++;
            continue;
          }
          const start = Math.max(1, total - Math.min(Number(config.batchSize) || 50, 100) + 1);
          for await (const message of client.fetch(`${start}:*`, { uid: true, source: true, internalDate: true, envelope: true })) {
            if (!message.source) continue;
            const recordId = digest(`${address}|${uidValidity}|${message.uid}`);
            const ref = db.collection("adminEmailRecords").doc(recordId);
            if ((await ref.get()).exists) continue;
            const parsed = await parse(message.source, { skipHtmlToText: false, maxHtmlLengthToParse: 100000 });
            const sender = emailAddress(parsed.from) || emailAddress(message.envelope?.from);
            const subject = String(parsed.subject || message.envelope?.subject || "(no subject)").slice(0, 300);
            const fullText = String(parsed.text || parsed.html || "").replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim();
            const bodyPreview = fullText.slice(0, 1800);
            const isExcluded = excluded.has(sender);
            const category = isExcluded ? "other" : classifyEmail(subject, fullText);
            const summary = isExcluded ? "" : (fullText ? fullText.slice(0, 480) : subject);
            const receivedAt = message.internalDate instanceof Date ? message.internalDate : new Date();
            await ref.create({
              mailboxAddress: address,
              counterpartAddress: sender,
              direction: "incoming",
              subject,
              bodyPreview,
              recordClass: isExcluded ? "other" : "analyzed",
              category,
              summary,
              analysisStatus: isExcluded ? "excluded" : "automatic",
              messageId: String(parsed.messageId || `${uidValidity}:${message.uid}`).slice(0, 500),
              threadId: String(parsed.references?.[0] || parsed.inReplyTo || parsed.messageId || "").slice(0, 500),
              receivedAt,
              recordedByUid: administrator.uid,
              createdAt: stamp(),
              source: "imap_sync",
            });
            result.newRecords++;
            if (isExcluded) result.excludedRecords++;
          }
          result.mailboxes++;
        } finally {
          lock.release();
        }
      } catch (error) {
        result.errors.push({ mailboxAddress: address, message: error.code === "AUTHENTICATIONFAILED" ? "Mailbox authentication failed." : "Mailbox sync failed; check its secure settings and connection." });
      } finally {
        try { await client.logout(); } catch (_) {}
      }
    }
    return result;
  }
  return { syncAdminMailboxes };
}

module.exports = { createMailboxSync, classifyEmail, MAILBOXES };
