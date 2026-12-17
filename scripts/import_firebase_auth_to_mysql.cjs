"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { createMysqlStore } = require("../milesweb-backend/mysql-store");
const { loadFirebaseAuthExport } = require("../milesweb-backend/firebase-auth-export");

function normalizedEmail(value) {
  return typeof value === "string" ? value.trim().toLowerCase() : "";
}

function normalizedUsername(value) {
  return typeof value === "string" ? value.trim().toLowerCase() : "";
}

async function main() {
  const apply = process.argv.includes("--apply");
  const runtimePath = path.resolve(process.env.FSM_RUNTIME_CONFIG || path.join(__dirname, "..", "milesweb-backend", "private", "runtime.json"));
  const privateDir = path.resolve(process.env.FSM_PRIVATE_DIR || path.dirname(runtimePath));
  const exportDir = path.join(privateDir, "account-bootstrap-20261217-4fbe2");
  const exportFile = path.resolve(process.env.FSM_AUTH_EXPORT_FILE || path.join(exportDir, "firebase-auth-hashes-20261217.enc"));
  const keyFile = path.resolve(process.env.FSM_AUTH_EXPORT_KEY_FILE || path.join(exportDir, ".migration-key"));
  const mysqlPath = path.resolve(process.env.FSM_MYSQL_CONFIG || path.join(privateDir, "mysql-primary.json"));
  const mysqlConfig = JSON.parse(fs.readFileSync(mysqlPath, "utf8"));
  const store = createMysqlStore({ config: mysqlConfig });
  let payload;
  try {
    payload = loadFirebaseAuthExport({ privateDir, exportFile, keyFile });
    await store.initialize();
    const rows = [];
    const usernames = new Set();
    const emails = new Set();
    for (const account of payload.users) {
      const uid = String(account?.uid || "");
      const email = normalizedEmail(account?.email);
      if (!uid || !email || typeof account.passwordHash !== "string" || !account.passwordHash ||
          typeof account.passwordSalt !== "string" || !account.passwordSalt) {
        throw new Error("At least one Firebase account is missing an importable credential.");
      }
      const profile = await store.getDocument(`users/${uid}`);
      const username = normalizedUsername(profile?.data?.username);
      if (!profile || !username) throw new Error("An authentication account has no matching active MilesWeb profile.");
      const directory = await store.getDocument(`loginDirectory/${username}`);
      const directoryEmail = normalizedEmail(directory?.data?.authEmail || directory?.data?.email);
      const profileEmail = normalizedEmail(profile.data?.authEmail || profile.data?.email || profile.data?.loginEmail);
      const mappedEmail = directoryEmail || profileEmail;
      if (!directory || mappedEmail !== email) {
        throw new Error("An authentication account could not be matched to its MilesWeb login directory entry.");
      }
      if (usernames.has(username) || emails.has(email)) throw new Error("The account export contains duplicate sign-in identities.");
      usernames.add(username);
      emails.add(email);
      rows.push({
        uid,
        usernameKey: username,
        email,
        passwordHashB64: account.passwordHash,
        passwordSaltB64: account.passwordSalt,
        customClaims: account.customClaims && typeof account.customClaims === "object" ? account.customClaims : {},
        disabled: account.disabled === true,
      });
    }
    const result = apply ? await store.importAuthCredentials(rows) : { total: rows.length, imported: 0, identical: 0 };
    console.log(JSON.stringify({
      status: "ok",
      mode: apply ? "apply" : "dry-run",
      accountsMapped: rows.length,
      credentialsImported: result.imported,
      credentialsAlreadyIdentical: result.identical,
      hashAlgorithm: String(payload.hashConfig.algorithm || "").toUpperCase(),
      projectHashConfigAvailable: true,
    }));
  } finally {
    if (payload) {
      for (const account of payload.users || []) {
        account.passwordHash = "";
        account.passwordSalt = "";
        account.email = "";
        account.uid = "";
      }
      if (payload.hashConfig) {
        payload.hashConfig.signerKey = "";
        payload.hashConfig.saltSeparator = "";
      }
      payload.users = [];
      payload.hashConfig = {};
    }
    await store.close();
  }
}

main().catch((error) => {
  console.error(JSON.stringify({ status: "failed", errorCode: String(error.code || error.name || "migration-error").slice(0, 80) }));
  process.exitCode = 1;
});
