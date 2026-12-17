"use strict";

const fs = require("node:fs");
const path = require("node:path");
const readline = require("node:readline");
const crypto = require("node:crypto");
// Migration copies may be placed in a private staging directory on the host.
// Allow the application root to be supplied explicitly without changing the
// private snapshot/configuration boundary.
const root = path.resolve(process.env.FSM_APP_ROOT || path.resolve(__dirname, ".."));
const mysqlStorePath = [
  path.join(root, "milesweb-backend", "mysql-store.js"),
  path.join(root, "mysql-store.js"),
].find((candidate) => fs.existsSync(candidate));
if (!mysqlStorePath) throw new Error("The MilesWeb MySQL store module was not found under FSM_APP_ROOT.");
const { createMysqlStore } = require(mysqlStorePath);

function inside(parent, target) {
  const relative = path.relative(parent, target);
  return relative === "" || (!relative.startsWith("..") && !path.isAbsolute(relative));
}

function isPublicTree(target) {
  return [path.join(root, "public_html"), path.join(root, "website", "site")].some((directory) => inside(directory, target));
}

function digest(value) {
  return crypto.createHash("sha256").update(value).digest("hex");
}

function migrationKey() {
  const value = Buffer.from(process.env.FSM_MIGRATION_ENCRYPTION_KEY || "", "base64");
  if (value.length !== 32) throw new Error("Set the same base64 32-byte FSM_MIGRATION_ENCRYPTION_KEY used for export.");
  return value;
}

async function hashFile(filePath) {
  const hash = crypto.createHash("sha256");
  for await (const chunk of fs.createReadStream(filePath)) hash.update(chunk);
  return hash.digest("hex");
}

async function readEncryptedSnapshot(snapshotPath, manifest, key, onRecord) {
  const iv = Buffer.from(manifest.encryption?.iv || "", "hex");
  const tag = Buffer.from(manifest.encryption?.authTag || "", "hex");
  if (manifest.encryption?.algorithm !== "aes-256-gcm" || iv.length !== 12 || tag.length !== 16) {
    throw new Error("Snapshot encryption metadata is invalid.");
  }
  const decipher = crypto.createDecipheriv("aes-256-gcm", key, iv);
  decipher.setAuthTag(tag);
  const lines = readline.createInterface({ input: fs.createReadStream(snapshotPath).pipe(decipher), crlfDelay: Infinity });
  let total = 0;
  let userProfileCount = 0;
  for await (const line of lines) {
    if (!line) continue;
    const row = JSON.parse(line);
    const kind = row.kind || "document";
    if (kind === "document") {
      if (typeof row.path !== "string" || !row.data || typeof row.data !== "object" || row.sha256 !== digest(JSON.stringify(row.data)) || (row.deleted !== undefined && typeof row.deleted !== "boolean")) {
        throw new Error(`Invalid document snapshot record at line ${total + 1}.`);
      }
      if (Array.isArray(manifest.collections)) {
        const pathParts = row.path.split("/");
        if (!manifest.collections.includes(pathParts[0]) || (manifest.includesSubcollections === false && pathParts.length !== 2)) {
          throw new Error(`Snapshot document is outside its declared collection scope at line ${total + 1}.`);
        }
        if (pathParts[0] === "users" && pathParts.length === 2) userProfileCount += 1;
      }
    } else if (kind === "ledger") {
      if (!["syncEvent", "auditEvent", "migrationConflict"].includes(row.ledgerType) || !row.data || typeof row.data !== "object" || Array.isArray(row.data)) {
        throw new Error(`Invalid ledger snapshot record at line ${total + 1}.`);
      }
      if (Array.isArray(manifest.collections)) throw new Error("A collection-scoped document snapshot cannot contain database ledger records.");
    } else {
      throw new Error(`Unsupported snapshot record at line ${total + 1}.`);
    }
    total += 1;
    await onRecord(row, total);
  }
  if (total !== (manifest.recordCount ?? manifest.documentCount)) throw new Error("Snapshot record count does not match its manifest.");
  if (manifest.userProfileCount !== undefined && userProfileCount !== manifest.userProfileCount) throw new Error("User profile count does not match the snapshot manifest.");
  return total;
}

async function main() {
  const args = process.argv.slice(2);
  const snapshotFlag = args.indexOf("--snapshot");
  if (snapshotFlag < 0 || !args[snapshotFlag + 1]) throw new Error("Usage: node scripts/import_mysql_snapshot.cjs --snapshot <private-jsonl> [--apply]");
  const snapshotPath = path.resolve(args[snapshotFlag + 1]);
  const privateDir = process.env.FSM_PRIVATE_DIR;
  if (!privateDir || !path.isAbsolute(privateDir) || !inside(path.resolve(privateDir), snapshotPath) || isPublicTree(snapshotPath)) {
    throw new Error("Snapshot must remain inside FSM_PRIVATE_DIR, outside the public website directory.");
  }
  const apply = args.includes("--apply");
  const manifestPath = snapshotPath + ".manifest.json";
  const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
  if (manifest.projectId !== "ech-el-bee-fsm" || manifest.complete !== true || !/^[a-f0-9]{64}$/.test(manifest.snapshotSha256 || "")) {
    throw new Error("A complete snapshot from ech-el-bee-fsm is required.");
  }
  if (manifest.collections !== undefined && (!Array.isArray(manifest.collections) || manifest.collections.length === 0 || manifest.collections.some((name) => typeof name !== "string" || !/^[A-Za-z0-9_-]{1,120}$/.test(name)) || typeof manifest.includesSubcollections !== "boolean")) {
    throw new Error("The snapshot collection scope is invalid.");
  }
  if (Array.isArray(manifest.collections) && manifest.collections.includes("users") && (!Number.isSafeInteger(manifest.userProfileCount) || manifest.userProfileCount < 1)) {
    throw new Error("The scoped account snapshot contains no verified user profiles.");
  }
  const key = migrationKey();
  if (await hashFile(snapshotPath) !== manifest.snapshotSha256) throw new Error("Encrypted snapshot file hash does not match its manifest.");
  const total = await readEncryptedSnapshot(snapshotPath, manifest, key, async () => {});
  const configPath = path.resolve(process.env.FSM_RUNTIME_CONFIG || path.join(root, "milesweb-backend", "private", "runtime.json"));
  if (!inside(path.resolve(privateDir), configPath)) throw new Error("Private runtime configuration must remain inside FSM_PRIVATE_DIR.");
  const runtime = JSON.parse(fs.readFileSync(configPath, "utf8"));
  const mysqlConfigPath = process.env.FSM_MYSQL_CONFIG
    ? path.resolve(process.env.FSM_MYSQL_CONFIG)
    : null;
  if (mysqlConfigPath && !inside(path.resolve(privateDir), mysqlConfigPath)) {
    throw new Error("Private MySQL configuration must remain inside FSM_PRIVATE_DIR.");
  }
  const mysqlConfig = mysqlConfigPath
    ? JSON.parse(fs.readFileSync(mysqlConfigPath, "utf8"))
    : runtime.mysql;
  if (runtime.projectId !== "ech-el-bee-fsm" || mysqlConfig?.enabled !== true) {
    throw new Error("A MilesWeb runtime and enabled MySQL configuration for this project are required.");
  }
  const store = createMysqlStore({ config: mysqlConfig });
  let imported = 0;
  let identical = 0;
  let conflicts = 0;
  let ledgerImported = 0;
  let ledgerIdentical = 0;
  try {
    if (apply) await store.initialize();
    if (apply) {
      await readEncryptedSnapshot(snapshotPath, manifest, key, async (row) => {
      if ((row.kind || "document") === "ledger") {
        const result = await store.importLedgerSnapshotRecord(row.ledgerType, row.data);
        if (result.conflict) conflicts += 1;
        else if (result.imported) ledgerImported += 1;
        else ledgerIdentical += 1;
      } else {
        const result = await store.importSnapshotDocument(row.path, row.data, row.sha256, row.deleted === true);
        if (result.conflict) conflicts += 1;
        else if (result.imported) imported += 1;
        else identical += 1;
      }
      });
    }
    const report = { projectId: manifest.projectId, snapshotSha256: manifest.snapshotSha256, recordCount: total, imported, identical, ledgerImported, ledgerIdentical, conflicts, dryRun: !apply, completedAt: new Date().toISOString() };
    console.log(JSON.stringify(report));
    if (conflicts > 0) process.exitCode = 2;
  } finally {
    await store.close();
  }
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
