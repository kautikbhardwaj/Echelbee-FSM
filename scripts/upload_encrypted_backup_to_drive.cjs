"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { createDriveBackupClient, fileSha256 } = require(path.resolve(__dirname, "../milesweb-backend/drive-backup.js"));

function inside(parent, target) {
  const relative = path.relative(parent, target);
  return relative === "" || (!relative.startsWith("..") && !path.isAbsolute(relative));
}

const projectRoot = path.resolve(__dirname, "..");

function isPublicTree(target) {
  return [path.join(projectRoot, "public_html"), path.join(projectRoot, "website", "site")].some((directory) => inside(directory, target));
}

async function main() {
  const snapshotPath = path.resolve(process.argv[2] || "");
  const privateDir = process.env.FSM_PRIVATE_DIR;
  const manifestPath = snapshotPath + ".manifest.json";
  const runtimePath = path.resolve(process.env.FSM_RUNTIME_CONFIG || path.join(__dirname, "../milesweb-backend/private/runtime.json"));
  if (!process.argv[2] || !privateDir || !path.isAbsolute(privateDir) || !inside(path.resolve(privateDir), snapshotPath) || isPublicTree(snapshotPath) || !fs.existsSync(snapshotPath) || !fs.existsSync(manifestPath)) throw new Error("Set an absolute FSM_PRIVATE_DIR and provide a private encrypted snapshot inside it: node scripts/upload_encrypted_backup_to_drive.cjs <private-encrypted-backup>");
  if (!inside(path.resolve(privateDir), runtimePath) || isPublicTree(runtimePath)) throw new Error("Private runtime configuration must remain inside FSM_PRIVATE_DIR.");
  const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
  const runtime = JSON.parse(fs.readFileSync(runtimePath, "utf8"));
  const config = runtime.googleDrive;
  if (manifest.projectId !== "ech-el-bee-fsm" || manifest.complete !== true || manifest.encryption?.algorithm !== "aes-256-gcm") throw new Error("Only a complete encrypted Ech El Bee snapshot can be uploaded.");
  if (!config?.enabled) throw new Error("Google Drive backup is not configured in the private runtime file.");
  const actualHash = await fileSha256(snapshotPath);
  if (actualHash !== manifest.snapshotSha256) throw new Error("Backup file and manifest hashes differ.");
  const client = createDriveBackupClient(config);
  const fileName = `echelbee-fsm-backup-${new Date(manifest.createdAt).toISOString().replaceAll(":", "-")}.enc`;
  const result = await client.uploadEncryptedBackup({ filePath: snapshotPath, fileName, sha256: manifest.snapshotSha256 });
  const report = { uploadedAt: new Date().toISOString(), driveFileId: result.id, driveFileName: result.name, sizeBytes: result.size, sha256: result.sha256, private: true };
  fs.writeFileSync(snapshotPath + ".drive-upload.json", JSON.stringify(report, null, 2) + "\n", { flag: "wx", mode: 0o600 });
  console.log(JSON.stringify({ uploaded: true, driveFileName: result.name, sizeBytes: result.size, sha256: result.sha256 }));
}

main().catch((error) => { console.error(error.message); process.exitCode = 1; });
