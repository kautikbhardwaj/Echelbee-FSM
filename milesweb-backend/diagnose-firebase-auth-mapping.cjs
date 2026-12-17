"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { createMysqlStore } = require("./mysql-store");
const { loadFirebaseAuthExport } = require("./firebase-auth-export");

function normalize(value) {
  return typeof value === "string" ? value.trim().toLowerCase() : "";
}

function countsBy(values, key) {
  return values.reduce((result, value) => {
    const label = String(value[key] || "unknown");
    result[label] = (result[label] || 0) + 1;
    return result;
  }, {});
}

async function main() {
  const privateDir = path.resolve(process.env.FSM_PRIVATE_DIR || path.join(__dirname, "private"));
  const exportDir = path.join(privateDir, "account-bootstrap-20261217-4fbe2");
  const exportFile = path.resolve(process.env.FSM_AUTH_EXPORT_FILE || path.join(exportDir, "firebase-auth-hashes-20261217.enc"));
  const keyFile = path.resolve(process.env.FSM_AUTH_EXPORT_KEY_FILE || path.join(exportDir, ".migration-key"));
  const mysqlPath = path.resolve(process.env.FSM_MYSQL_CONFIG || path.join(privateDir, "mysql-primary.json"));
  const config = JSON.parse(fs.readFileSync(mysqlPath, "utf8"));
  const payload = loadFirebaseAuthExport({ privateDir, exportFile, keyFile });
  const store = createMysqlStore({ config });
  const groups = new Map();
  const matched = [];
  const summary = {
    accounts: payload.users.length,
    profilesMissing: 0,
    usernamesMissing: 0,
    noDirectoryRecord: 0,
    directoryUidMismatch: 0,
    profileEmailMatches: 0,
    directoryEmailMatches: 0,
    legacyAliasMatches: 0,
    emailUnmatched: 0,
    rootUsernameProfiles: 0,
    disabledAuthAccounts: 0,
    duplicateUsernameGroups: [],
  };

  try {
    await store.initialize();
    for (const account of payload.users) {
      const email = normalize(account?.email);
      const profile = await store.getDocument(`users/${String(account?.uid || "")}`);
      if (!profile) {
        summary.profilesMissing++;
        continue;
      }
      const data = profile.data || {};
      const username = normalize(data.username);
      if (!username) summary.usernamesMissing++;
      if (username === "echelbee") summary.rootUsernameProfiles++;
      if (account.disabled === true) summary.disabledAuthAccounts++;

      const directory = username ? await store.getDocument(`loginDirectory/${username}`) : null;
      if (!directory) summary.noDirectoryRecord++;
      if (directory?.data?.uid && String(directory.data.uid) !== String(account.uid)) {
        summary.directoryUidMismatch++;
      }

      const profileEmail = normalize(data.authLoginEmail || data.authEmail || data.email || data.loginEmail);
      const directoryEmail = normalize(directory?.data?.authEmail || directory?.data?.email);
      const profileMatch = Boolean(profileEmail && profileEmail === email);
      const directoryMatch = Boolean(directoryEmail && directoryEmail === email);
      const legacyMatch = Boolean(username && username !== "echelbee" && email === `${username}@users.echelbee.invalid`);
      if (profileMatch) summary.profileEmailMatches++;
      if (directoryMatch) summary.directoryEmailMatches++;
      if (legacyMatch) summary.legacyAliasMatches++;
      if (!profileMatch && !directoryMatch && !legacyMatch) summary.emailUnmatched++;

      if (username) {
        const group = groups.get(username) || [];
        group.push({
          role: data.role,
          status: data.accountStatus,
          profileDeleted: data.isDeleted === true,
          authDisabled: account.disabled === true,
          emailMatched: profileMatch || directoryMatch || legacyMatch,
        });
        groups.set(username, group);
      }
      matched.push({ role: data.role, status: data.accountStatus });
    }
    summary.duplicateUsernameGroups = [...groups.values()]
      .filter((group) => group.length > 1)
      .map((group) => ({
        members: group.length,
        roles: countsBy(group, "role"),
        statuses: countsBy(group, "status"),
        deletedProfiles: group.filter((entry) => entry.profileDeleted).length,
        disabledAuthAccounts: group.filter((entry) => entry.authDisabled).length,
        emailMatched: group.filter((entry) => entry.emailMatched).length,
      }));
    summary.profileRoles = countsBy(matched, "role");
    summary.profileStatuses = countsBy(matched, "status");
    console.log(JSON.stringify({ status: "ok", summary }));
  } finally {
    for (const account of payload.users || []) {
      account.passwordHash = "";
      account.passwordSalt = "";
      account.email = "";
      account.uid = "";
    }
    payload.users = [];
    if (payload.hashConfig) {
      payload.hashConfig.signerKey = "";
      payload.hashConfig.saltSeparator = "";
    }
    payload.hashConfig = {};
    await store.close();
  }
}

main().catch(() => {
  console.error(JSON.stringify({ status: "failed", stage: "aggregate-diagnostic" }));
  process.exitCode = 1;
});
