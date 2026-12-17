"use strict";

const { createCipheriv, scrypt: scryptCallback, timingSafeEqual } = require("node:crypto");
const { promisify } = require("node:util");

const scrypt = promisify(scryptCallback);

function decodeBase64(value, label, { min = 1, max = 1024 } = {}) {
  if (typeof value !== "string" || value.length > Math.ceil(max * 4 / 3) + 4 || !/^[A-Za-z0-9+/_-]*={0,2}$/.test(value)) {
    throw new TypeError(`Invalid ${label}.`);
  }
  const unpadded = value.replace(/=+$/, "").replace(/-/g, "+").replace(/_/g, "/");
  if (unpadded.length % 4 === 1) throw new TypeError(`Invalid ${label}.`);
  const normalized = unpadded + "=".repeat((4 - unpadded.length % 4) % 4);
  const decoded = Buffer.from(normalized, "base64");
  if (decoded.length < min || decoded.length > max || decoded.toString("base64").replace(/=+$/, "") !== unpadded) {
    throw new TypeError(`Invalid ${label}.`);
  }
  return decoded;
}

function validateConfig(config) {
  if (!config || String(config.algorithm || "").toUpperCase() !== "SCRYPT") {
    throw new TypeError("Unsupported Firebase password hash algorithm.");
  }
  const memoryCost = Number(config.memoryCost);
  const rounds = Number(config.rounds);
  if (!Number.isInteger(memoryCost) || memoryCost < 1 || memoryCost > 14 ||
      !Number.isInteger(rounds) || rounds < 1 || rounds > 8) {
    throw new TypeError("Invalid Firebase SCRYPT work factors.");
  }
  return {
    signerKey: decodeBase64(config.signerKey, "Firebase signer key", { min: 16, max: 256 }),
    saltSeparator: config.saltSeparator
      ? decodeBase64(config.saltSeparator, "Firebase salt separator", { min: 0, max: 256 })
      : Buffer.alloc(0),
    memoryCost,
    rounds,
  };
}

async function verifyFirebaseScrypt(password, passwordHashB64, passwordSaltB64, config) {
  if (typeof password !== "string" || password.length > 1024) return false;
  const expected = decodeBase64(passwordHashB64, "Firebase password hash", { min: 16, max: 128 });
  const salt = decodeBase64(passwordSaltB64, "Firebase password salt", { min: 1, max: 256 });
  const settings = validateConfig(config);
  const N = 2 ** settings.memoryCost;
  const derived = await scrypt(
    Buffer.from(password, "utf8"),
    Buffer.concat([salt, settings.saltSeparator]),
    32,
    { N, r: settings.rounds, p: 1, maxmem: 64 * 1024 * 1024 },
  );
  const cipher = createCipheriv("aes-256-ctr", derived, Buffer.alloc(16));
  const actual = Buffer.concat([cipher.update(settings.signerKey), cipher.final()]);
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}

module.exports = { verifyFirebaseScrypt, validateConfig, decodeBase64 };
