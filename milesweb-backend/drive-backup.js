"use strict";

const fs = require("node:fs");
const crypto = require("node:crypto");

const UPLOAD_CHUNK_BYTES = 8 * 1024 * 1024;

function delay(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function fileSha256(filePath) {
  const hash = crypto.createHash("sha256");
  for await (const chunk of fs.createReadStream(filePath)) hash.update(chunk);
  return hash.digest("hex");
}

function createDriveBackupClient({ clientId, clientSecret, refreshToken, folderId, fetchImpl = fetch }) {
  if (![clientId, clientSecret, refreshToken, folderId].every((v) => typeof v === "string" && v.length > 0)) {
    throw new Error("Google Drive backup credentials and folder ID are required.");
  }
  let cachedToken = null;
  let tokenExpiry = 0;

  async function accessToken() {
    if (cachedToken && Date.now() < tokenExpiry - 60000) return cachedToken;
    const body = new URLSearchParams({
      client_id: clientId,
      client_secret: clientSecret,
      refresh_token: refreshToken,
      grant_type: "refresh_token",
    });
    const response = await fetchImpl("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body,
    });
    if (!response.ok) throw new Error(`Google Drive token refresh failed (${response.status}).`);
    const token = await response.json();
    if (typeof token.access_token !== "string" || !Number.isFinite(token.expires_in)) throw new Error("Google Drive returned an invalid access token.");
    cachedToken = token.access_token;
    tokenExpiry = Date.now() + token.expires_in * 1000;
    return cachedToken;
  }

  async function uploadEncryptedBackup({ filePath, fileName, sha256 }) {
    const size = fs.statSync(filePath).size;
    if (!size || size > 20 * 1024 * 1024 * 1024) throw new Error("Backup file size is invalid.");
    const localHash = await fileSha256(filePath);
    if (localHash !== sha256) throw new Error("Encrypted backup hash does not match its manifest.");
    const token = await accessToken();
    const metadata = {
      name: fileName,
      mimeType: "application/octet-stream",
      parents: [folderId],
      description: "Encrypted Ech El Bee FSM database snapshot. Keep private; AES-256-GCM encrypted before upload.",
      appProperties: { echelbeeSha256: sha256, echelbeeBackupVersion: "1" },
    };
    const start = await fetchImpl("https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&fields=id,name,size,appProperties", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json; charset=UTF-8",
        "X-Upload-Content-Type": "application/octet-stream",
        "X-Upload-Content-Length": String(size),
      },
      body: JSON.stringify(metadata),
    });
    if (!start.ok) throw new Error(`Google Drive could not start the private backup upload (${start.status}).`);
    const uploadUrl = start.headers.get("location");
    if (!uploadUrl || !uploadUrl.startsWith("https://www.googleapis.com/upload/drive/")) throw new Error("Google Drive returned an invalid resumable upload URL.");

    const handle = await fs.promises.open(filePath, "r");
    try {
      let offset = 0;
      let completed = null;
      while (offset < size) {
        const length = Math.min(UPLOAD_CHUNK_BYTES, size - offset);
        const buffer = Buffer.allocUnsafe(length);
        const { bytesRead } = await handle.read(buffer, 0, length, offset);
        if (bytesRead !== length) throw new Error("Encrypted backup changed during upload.");
        const end = offset + length - 1;
        let response = null;
        for (let attempt = 0; attempt < 5; attempt += 1) {
          try {
            response = await fetchImpl(uploadUrl, {
              method: "PUT",
              headers: {
                "Content-Type": "application/octet-stream",
                "Content-Length": String(length),
                "Content-Range": `bytes ${offset}-${end}/${size}`,
              },
              body: buffer,
            });
          } catch (error) {
            if (attempt === 4) throw error;
            await delay(Math.min(8000, 500 * (2 ** attempt)));
            continue;
          }
          if (response.ok || response.status === 308) break;
          if (response.status !== 429 && response.status < 500) throw new Error(`Google Drive rejected the backup chunk (${response.status}).`);
          if (attempt === 4) throw new Error(`Google Drive backup upload failed (${response.status}).`);
          await delay(Math.min(8000, 500 * (2 ** attempt)));
        }
        if (response.ok) {
          completed = await response.json();
          offset = size;
        } else if (response?.status === 308) {
          offset += length;
        } else {
          throw new Error("Google Drive did not acknowledge the backup chunk.");
        }
      }
      if (!completed?.id || completed.appProperties?.echelbeeSha256 !== sha256) throw new Error("Google Drive upload confirmation did not match the encrypted backup.");
      return { id: completed.id, name: completed.name, size: Number(completed.size || size), sha256 };
    } finally {
      await handle.close();
    }
  }

  return { uploadEncryptedBackup };
}

module.exports = { createDriveBackupClient, fileSha256 };
