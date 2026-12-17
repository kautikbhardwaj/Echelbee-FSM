"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { createMysqlStore } = require("./mysql-store");
const { loadFirebaseAuthExport } = require("./firebase-auth-export");
const { decodeBase64 } = require("./firebase-scrypt");

function normalizedEmail(value) {
  return typeof value === "string" ? value.trim().toLowerCase() : "";
}

function normalizedUsername(value) {
  return typeof value === "string" ? value.trim().toLowerCase() : "";
}

let diagnosticStage = "read-config";
let mappedAccounts = 0;

async function main() {
  const apply = process.argv.includes("--apply");
  const runtimePath = path.resolve(process.env.FSM_RUNTIME_CONFIG || path.join(__dirname, "private", "runtime.json"));
  const privateDir = path.resolve(process.env.FSM_PRIVATE_DIR || path.dirname(runtimePath));
  const exportDir = path.join(privateDir, "account-bootstrap-20261217-4fbe2");
  const exportFile = path.resolve(process.env.FSM_AUTH_EXPORT_FILE || path.join(exportDir, "firebase-auth-hashes-20261217.enc"));
  const keyFile = path.resolve(process.env.FSM_AUTH_EXPORT_KEY_FILE || path.join(exportDir, ".migration-key"));
  const mysqlPath = path.resolve(process.env.FSM_MYSQL_CONFIG || path.join(privateDir, "mysql-primary.json"));
  const mysqlConfig = JSON.parse(fs.readFileSync(mysqlPath, "utf8"));
  const store = createMysqlStore({ config: mysqlConfig });
  let payload;
  try {
    diagnosticStage = "decrypt-private-export";
    payload = loadFirebaseAuthExport({ privateDir, exportFile, keyFile });
    diagnosticStage = "initialize-mysql";
    await store.initialize();
    diagnosticStage = "map-account-profiles";
    const rows = [];
    const usernames = new Set();
    const emails = new Set();
    const mappedRoles = {};
    const skippedDeletedRoles = {};
    const mappingIssues = {
      missingCredential: 0,
      invalidHashEncoding: 0,
      invalidSaltEncoding: 0,
      profileMissing: 0,
      usernameMissing: 0,
      directoryUidMismatch: 0,
      duplicateIdentity: 0,
    };
    let skippedDeletedProfiles = 0;
    let missingDirectoryRecords = 0;
    let emailAliasMismatches = 0;
    for (const account of payload.users) {
      const uid = String(account?.uid || "");
      const email = normalizedEmail(account?.email);
      if (!uid || !email || typeof account.passwordHash !== "string" || !account.passwordHash ||
          typeof account.passwordSalt !== "string" || !account.passwordSalt) {
        mappingIssues.missingCredential++;
        continue;
      }
      let passwordHashB64;
      let passwordSaltB64;
      try {
        passwordHashB64 = decodeBase64(account.passwordHash, "Firebase password hash", { min: 16, max: 128 }).toString("base64");
      } catch {
        mappingIssues.invalidHashEncoding++;
        continue;
      }
      try {
        passwordSaltB64 = decodeBase64(account.passwordSalt, "Firebase password salt", { min: 1, max: 256 }).toString("base64");
      } catch {
        mappingIssues.invalidSaltEncoding++;
        continue;
      }
      const profile = await store.getDocument(`users/${uid}`);
      if (!profile) {
        mappingIssues.profileMissing++;
        continue;
      }
      const username = normalizedUsername(profile?.data?.username);
      if (!username) {
        mappingIssues.usernameMissing++;
        continue;
      }
      // A deleted employee cannot sign in. Keep their archived Firestore
      // profile/history, but do not reserve a reusable active username here.
      if (profile.data?.isDeleted === true) {
        skippedDeletedProfiles++;
        const role = String(profile.data?.role || "unknown");
        skippedDeletedRoles[role] = (skippedDeletedRoles[role] || 0) + 1;
        continue;
      }
      const directory = await store.getDocument(`loginDirectory/${username}`);
      const directoryEmail = normalizedEmail(directory?.data?.authEmail || directory?.data?.email);
      const profileEmail = normalizedEmail(profile.data?.authLoginEmail || profile.data?.authEmail || profile.data?.email || profile.data?.loginEmail);
      if (!directory) missingDirectoryRecords++;
      if (directory?.data?.uid && String(directory.data.uid) !== uid) {
        mappingIssues.directoryUidMismatch++;
        continue;
      }
      const legacyEmail = username === "echelbee" ? "" : `${username}@users.echelbee.invalid`;
      if (![directoryEmail, profileEmail, legacyEmail].includes(email)) {
        // The UID-to-profile relationship is authoritative for a migration.
        // These aliases are only used by the old Firebase username resolver.
        emailAliasMismatches++;
      }
      if (usernames.has(username) || emails.has(email)) {
        mappingIssues.duplicateIdentity++;
        continue;
      }
      usernames.add(username);
      emails.add(email);
      mappedAccounts++;
      const role = String(profile.data?.role || "unknown");
      mappedRoles[role] = (mappedRoles[role] || 0) + 1;
      rows.push({
        uid,
        usernameKey: username,
        email,
        passwordHashB64,
        passwordSaltB64,
        customClaims: account.customClaims && typeof account.customClaims === "object" ? account.customClaims : {},
        disabled: account.disabled === true,
      });
    }
    const issueCount = Object.values(mappingIssues).reduce((sum, count) => sum + count, 0);
    if (issueCount > 0 || rows.length + skippedDeletedProfiles !== payload.users.length) {
      console.error(JSON.stringify({
        status: "failed",
        stage: "map-account-profiles",
        accountCount: payload.users.length,
        mappedAccounts: rows.length,
        skippedDeletedProfiles,
        mappedRoles,
        skippedDeletedRoles,
        mappingIssues,
        emailAliasMismatches,
        missingDirectoryRecords,
      }));
      process.exitCode = 2;
      return;
    }
    const recordValidation = { uid: 0, username: 0, email: 0, hash: 0, salt: 0 };
    for (const row of rows) {
      if (!/^[A-Za-z0-9_-]{1,128}$/.test(row.uid)) recordValidation.uid++;
      if (!/^[a-z0-9._-]{1,100}$/.test(row.usernameKey)) recordValidation.username++;
      if (!row.email || row.email.length > 320 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(row.email)) recordValidation.email++;
      if (!/^[A-Za-z0-9+/]+={0,2}$/.test(row.passwordHashB64) || row.passwordHashB64.length > 512) recordValidation.hash++;
      if (!/^[A-Za-z0-9+/]+={0,2}$/.test(row.passwordSaltB64) || row.passwordSaltB64.length > 256) recordValidation.salt++;
    }
    const invalidRecords = Object.values(recordValidation).reduce((sum, count) => sum + count, 0);
    if (invalidRecords > 0) {
      console.error(JSON.stringify({
        status: "failed",
        stage: "validate-credential-records",
        accountsMapped: rows.length,
        recordValidation,
      }));
      process.exitCode = 2;
      return;
    }
    diagnosticStage = apply ? "import-credentials" : "dry-run-complete";
    const result = apply ? await store.importAuthCredentials(rows) : { total: rows.length, imported: 0, identical: 0 };
    console.log(JSON.stringify({
      status: "ok",
      mode: apply ? "apply" : "dry-run",
      accountsMapped: rows.length,
      credentialsImported: result.imported,
      credentialsAlreadyIdentical: result.identical,
      accountsSkippedForDeletedProfiles: skippedDeletedProfiles,
      accountsMappedByRole: mappedRoles,
      deletedProfilesSkippedByRole: skippedDeletedRoles,
      emailAliasMismatches,
      missingDirectoryRecords,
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
  const code = typeof error?.code === "string" && /^[A-Z0-9_\-]{1,64}$/i.test(error.code) ? error.code : "unclassified";
  const type = typeof error?.name === "string" && /^[A-Z][A-Za-z0-9]{0,40}$/.test(error.name) ? error.name : "Error";
  console.error(JSON.stringify({ status: "failed", stage: diagnosticStage, mappedAccounts, errorCode: code, errorType: type }));
  process.exitCode = 1;
});
