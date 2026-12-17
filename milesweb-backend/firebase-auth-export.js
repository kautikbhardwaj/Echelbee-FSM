"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { createDecipheriv } = require("node:crypto");

function inside(root, candidate) {
  const relative = path.relative(root, candidate);
  return relative !== "" && relative !== ".." && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative);
}

function keyBytes(filePath) {
  const stat = fs.statSync(filePath);
  if (process.platform !== "win32" && (stat.mode & 0o077) !== 0) {
    throw new Error("The private auth export key file permissions are too open.");
  }
  const text = fs.readFileSync(filePath, "utf8").trim();
  const key = /^[a-f0-9]{64}$/i.test(text) ? Buffer.from(text, "hex") : Buffer.from(text, "base64");
  if (key.length !== 32) throw new Error("The private auth export key is invalid.");
  return key;
}

function verifyPrivateDirectory(directory) {
  const stat = fs.statSync(directory);
  if (!stat.isDirectory() || (process.platform !== "win32" && (stat.mode & 0o077) !== 0)) {
    throw new Error("The auth export directory must be private to the hosting account.");
  }
}

function decryptEnvelope(envelope, key) {
  if (!envelope || typeof envelope !== "object" ||
      typeof envelope.iv !== "string" || typeof envelope.tag !== "string" || typeof envelope.data !== "string") {
    throw new Error("The encrypted auth export envelope is invalid.");
  }
  const iv = Buffer.from(envelope.iv, "base64");
  const tag = Buffer.from(envelope.tag, "base64");
  const cipherText = Buffer.from(envelope.data, "base64");
  if (iv.length !== 12 || tag.length !== 16 || cipherText.length < 2 || cipherText.length > 10 * 1024 * 1024) {
    throw new Error("The encrypted auth export metadata is invalid.");
  }
  const decipher = createDecipheriv("aes-256-gcm", key, iv);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(cipherText), decipher.final()]);
}

function loadFirebaseAuthExport({ privateDir, exportFile, keyFile }) {
  const root = fs.realpathSync(path.resolve(privateDir));
  const encryptedPath = fs.realpathSync(path.resolve(exportFile));
  const keyPath = fs.realpathSync(path.resolve(keyFile));
  if (!inside(root, encryptedPath) || !inside(root, keyPath)) {
    throw new Error("Auth export files must remain inside the private runtime directory.");
  }
  verifyPrivateDirectory(path.dirname(encryptedPath));
  if (path.dirname(keyPath) !== path.dirname(encryptedPath)) verifyPrivateDirectory(path.dirname(keyPath));
  const envelope = JSON.parse(fs.readFileSync(encryptedPath, "utf8"));
  const key = keyBytes(keyPath);
  let plaintext;
  try {
    plaintext = decryptEnvelope(envelope, key);
  } finally {
    key.fill(0);
  }
  let payload;
  try {
    payload = JSON.parse(plaintext.toString("utf8"));
  } finally {
    plaintext.fill(0);
  }
  if (!payload || !payload.hashConfig || !Array.isArray(payload.users) || payload.users.length < 1) {
    throw new Error("The decrypted auth export has an invalid shape.");
  }
  return payload;
}

module.exports = { loadFirebaseAuthExport };
