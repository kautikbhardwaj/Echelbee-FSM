"use strict";

const { createHash, randomBytes } = require("node:crypto");
const { ApiError } = require("./sessions");
const { verifyFirebaseScrypt } = require("./firebase-scrypt");

function normalizedUsername(value) {
  return typeof value === "string" ? value.trim().toLowerCase() : "";
}

function roleName(value) {
  return String(value || "").toLowerCase().replace(/[_\s-]/g, "");
}

function timestamp(value) {
  if (!value) return null;
  if (typeof value === "object") {
    if (typeof value.value === "string") value = value.value;
    else if (Number.isFinite(Number(value.seconds))) value = Number(value.seconds) * 1000 + (Number(value.nanoseconds) || 0) / 1e6;
  }
  const result = value instanceof Date ? value : new Date(value);
  return Number.isFinite(result.getTime()) ? result.getTime() : null;
}

function accountCanSignIn(credential, now = Date.now()) {
  const profile = credential?.profile;
  if (!profile || credential.disabled || profile.disabled === true || profile.isDeleted === true ||
      (profile.accountStatus && String(profile.accountStatus).toLowerCase() !== "active")) return false;
  const role = roleName(profile.role);
  if (!role) return false;
  if (role === "employee" && profile.exitDateAt) {
    const exitAt = timestamp(profile.exitDateAt);
    const accessUntil = timestamp(profile.exitAccessUntil) || (exitAt ? exitAt + 4 * 86400000 : null);
    if (exitAt && now >= exitAt && accessUntil && now >= accessUntil) return false;
  }
  return true;
}

function safeUser(credential) {
  const profile = credential.profile || {};
  return {
    uid: credential.uid,
    username: profile.username || credential.usernameKey,
    fullName: profile.fullName || profile.name || profile.username || credential.usernameKey,
    employeeId: profile.employeeId || "",
    role: profile.role || "employee",
    department: profile.department || "",
    designation: profile.designation || "",
    accountStatus: profile.accountStatus || "active",
  };
}

function createIdentityService({ store, hashConfig, sessionDays = 30 }) {
  if (!store || typeof store.authCredentialByUsername !== "function" || !hashConfig) {
    throw new TypeError("MilesWeb identity service is not configured.");
  }
  const attemptBuckets = new Map();
  const sessionLifetime = Math.max(1, Math.min(90, Number(sessionDays) || 30)) * 86400000;

  function consumeAttempt(identityKey) {
    const now = Date.now();
    let bucket = attemptBuckets.get(identityKey);
    if (!bucket || now - bucket.start >= 60000) {
      bucket = { start: now, count: 0 };
      attemptBuckets.set(identityKey, bucket);
    }
    bucket.count++;
    if (attemptBuckets.size > 10000) {
      for (const [key, value] of attemptBuckets) if (now - value.start > 60000) attemptBuckets.delete(key);
    }
    return bucket.count <= 12;
  }

  async function signIn({ username, password, platform, deviceId = null, deviceSessionId = null, requestKey = "" }) {
    const usernameKey = normalizedUsername(username);
    if (!/^[a-z0-9._-]{1,100}$/.test(usernameKey) || typeof password !== "string" ||
        password.length < 1 || password.length > 1024 || !["android", "web", "admin_phone"].includes(platform)) {
      throw new ApiError("invalid-argument", "Enter a valid username and password.");
    }
    const bucketKey = createHash("sha256").update(`${String(requestKey).slice(0, 128)}\n${usernameKey}`).digest("hex");
    if (!consumeAttempt(bucketKey)) throw new ApiError("resource-exhausted", "Too many sign-in attempts. Wait a minute and try again.");

    const credential = await store.authCredentialByUsername(usernameKey);
    if (!credential) {
      // Perform equivalent password-hash work for unknown usernames to reduce account enumeration.
      await verifyFirebaseScrypt(password, Buffer.alloc(64).toString("base64"), Buffer.alloc(12, 0xA5).toString("base64"), hashConfig);
      throw new ApiError("unauthenticated", "Username or password is incorrect.");
    }
    const lockedUntil = timestamp(credential.lockedUntil);
    if (lockedUntil && lockedUntil > Date.now()) throw new ApiError("unauthenticated", "Username or password is incorrect.");
    const valid = await verifyFirebaseScrypt(password, credential.passwordHashB64, credential.passwordSaltB64, hashConfig);
    if (!valid) {
      await store.recordAuthFailure(credential.uid);
      throw new ApiError("unauthenticated", "Username or password is incorrect.");
    }
    if (!accountCanSignIn(credential)) {
      throw new ApiError("permission-denied", "This account is not active. Contact an administrator.");
    }
    const role = roleName(credential.profile.role);
    if (role === "employee" && platform !== "android") {
      throw new ApiError("permission-denied", "Employee sign-in is available in the mobile app only.");
    }
    if (["admin", "superadmin"].includes(role) && !["web", "admin_phone", "android"].includes(platform)) {
      throw new ApiError("permission-denied", "Administrator sign-in is unavailable on this platform.");
    }
    if (deviceId !== null && !/^[a-f0-9]{64}$/.test(deviceId)) throw new ApiError("invalid-argument", "Invalid device registration.");
    if (deviceSessionId !== null && !/^[a-f0-9]{64}$/.test(deviceSessionId)) throw new ApiError("invalid-argument", "Invalid device session.");

    await store.recordAuthSuccess(credential.uid);
    const bearer = randomBytes(32).toString("base64url");
    const tokenHash = createHash("sha256").update(bearer).digest();
    const sessionId = randomBytes(32).toString("hex");
    const expiresAt = new Date(Date.now() + sessionLifetime);
    await store.createAuthSession({
      tokenHash,
      userUid: credential.uid,
      sessionId,
      platform,
      deviceId,
      deviceSessionId,
      expiresAt,
      singleSession: role === "employee",
    });
    return { accessToken: bearer, tokenType: "Bearer", expiresAt: expiresAt.toISOString(), user: safeUser(credential) };
  }

  async function authenticate(accessToken) {
    if (typeof accessToken !== "string" || !/^[A-Za-z0-9_-]{40,64}$/.test(accessToken)) return null;
    const tokenHash = createHash("sha256").update(accessToken).digest();
    const session = await store.authSessionByTokenHash(tokenHash);
    if (!session || session.disabled || !accountCanSignIn({ profile: session.profile, disabled: session.disabled })) return null;
    return session;
  }

  async function signOut(accessToken) {
    if (typeof accessToken !== "string" || !/^[A-Za-z0-9_-]{40,64}$/.test(accessToken)) return false;
    return store.revokeAuthSession(createHash("sha256").update(accessToken).digest());
  }

  return { signIn, authenticate, signOut };
}

module.exports = { createIdentityService, accountCanSignIn, normalizedUsername };
