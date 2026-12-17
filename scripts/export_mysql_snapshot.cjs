"use strict";

const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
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

async function main() {
  const privateDir = process.env.FSM_PRIVATE_DIR;
  const outputValue = process.env.FSM_MIGRATION_OUTPUT;
  const outputPath = outputValue ? path.resolve(outputValue) : "";
  const key = Buffer.from(process.env.FSM_MIGRATION_ENCRYPTION_KEY || "", "base64");
  if (!privateDir || !path.isAbsolute(privateDir) || !outputPath || !path.isAbsolute(outputValue) || key.length !== 32) throw new Error("Set an absolute FSM_PRIVATE_DIR, absolute FSM_MIGRATION_OUTPUT, and a base64 32-byte FSM_MIGRATION_ENCRYPTION_KEY.");
  if (!inside(path.resolve(privateDir), outputPath) || isPublicTree(outputPath)) throw new Error("Backup must remain in the private directory outside the website root.");
  const runtimePath = path.resolve(process.env.FSM_RUNTIME_CONFIG || path.join(root, "milesweb-backend", "private", "runtime.json"));
  if (!inside(path.resolve(privateDir), runtimePath) || isPublicTree(runtimePath)) throw new Error("Runtime configuration must stay inside FSM_PRIVATE_DIR and outside the public website directory.");
  const runtime = JSON.parse(fs.readFileSync(runtimePath, "utf8"));
  const mysqlConfigPath = process.env.FSM_MYSQL_CONFIG ? path.resolve(process.env.FSM_MYSQL_CONFIG) : null;
  if (mysqlConfigPath && (!inside(path.resolve(privateDir), mysqlConfigPath) || isPublicTree(mysqlConfigPath))) throw new Error("MySQL configuration must stay inside FSM_PRIVATE_DIR and outside the public website directory.");
  const mysqlConfig = mysqlConfigPath ? JSON.parse(fs.readFileSync(mysqlConfigPath, "utf8")) : runtime.mysql;
  if (runtime.projectId !== "ech-el-bee-fsm" || mysqlConfig?.enabled !== true) throw new Error("MilesWeb MySQL primary storage must be enabled in the private runtime configuration.");
  const manifestPath = outputPath + ".manifest.json";
  const manifestPartialPath = manifestPath + ".partial";
  if ([outputPath, outputPath + ".partial", manifestPath, manifestPartialPath].some((file) => fs.existsSync(file))) throw new Error("Backup output already exists; use a new timestamped name.");
  const store = createMysqlStore({ config: mysqlConfig });
  await store.initialize();
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
  const output = fs.createWriteStream(outputPath + ".partial", { flags: "wx", mode: 0o600 });
  const hash = crypto.createHash("sha256");
  cipher.on("data", (chunk) => hash.update(chunk));
  cipher.pipe(output);
  const finished = new Promise((resolve, reject) => {
    output.once("finish", resolve);
    output.once("error", reject);
    cipher.once("error", reject);
  });
  let cursor = null;
  let count = 0;
  let documentCount = 0;
  let snapshotRenamed = false;
  const ledgerCounts = {};
  try {
    while (true) {
      const batch = await store.listSnapshotBatch(cursor, 250);
      if (!batch.length) break;
      for (const record of batch) {
        const line = JSON.stringify({ kind: "document", path: record.path, data: record.data, sha256: record.sha256, deleted: record.deleted }) + "\n";
        if (!cipher.write(line)) await new Promise((resolve, reject) => {
          cipher.once("drain", resolve);
          cipher.once("error", reject);
        });
        cursor = record.cursor;
        count += 1;
        documentCount += 1;
      }
      if (batch.length < 250) break;
    }
    for (const ledgerType of ["syncEvent", "auditEvent", "migrationConflict"]) {
      let ledgerCursor = null;
      let ledgerCount = 0;
      while (true) {
        const batch = await store.listLedgerSnapshotBatch(ledgerType, ledgerCursor, 250);
        if (!batch.length) break;
        for (const record of batch) {
          const line = JSON.stringify({ kind: "ledger", ledgerType, data: record.data }) + "\n";
          if (!cipher.write(line)) await new Promise((resolve, reject) => {
            cipher.once("drain", resolve);
            cipher.once("error", reject);
          });
          ledgerCursor = record.cursor;
          count += 1;
          ledgerCount += 1;
        }
        if (batch.length < 250) break;
      }
      ledgerCounts[ledgerType] = ledgerCount;
    }
    cipher.end();
    await finished;
    const snapshotSha256 = hash.digest("hex");
    const encryption = { algorithm: "aes-256-gcm", iv: iv.toString("hex"), authTag: cipher.getAuthTag().toString("hex") };
    fs.renameSync(outputPath + ".partial", outputPath);
    snapshotRenamed = true;
    const report = { projectId: "ech-el-bee-fsm", createdAt: new Date().toISOString(), recordCount: count, documentCount, ledgerCounts, snapshotSha256, encryption, complete: true, source: "MilesWeb MySQL primary store" };
    fs.writeFileSync(manifestPartialPath, JSON.stringify(report, null, 2) + "\n", { flag: "wx", mode: 0o600 });
    fs.renameSync(manifestPartialPath, manifestPath);
    console.log(JSON.stringify({ complete: true, documentCount, ledgerCounts, snapshotSha256, outputPath }));
  } catch (error) {
    cipher.destroy();
    output.destroy();
    try { fs.unlinkSync(outputPath + ".partial"); } catch {}
    try { fs.unlinkSync(manifestPartialPath); } catch {}
    if (snapshotRenamed) try { fs.unlinkSync(outputPath); } catch {}
    throw error;
  } finally {
    await store.close();
  }
}

main().catch((error) => { console.error(error.message); process.exitCode = 1; });
