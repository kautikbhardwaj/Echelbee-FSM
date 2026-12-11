"use strict";
const { createHash, randomBytes } = require("node:crypto");
const { initializeApp } = require("firebase-admin/app");
const { getAuth } = require("firebase-admin/auth");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
initializeApp();
const db = getFirestore();
const region = "asia-south1";
const stamp = () => FieldValue.serverTimestamp();
const hash = (value) => createHash("sha256").update(value).digest("hex");
const deny = (message) => {
  throw new HttpsError("permission-denied", message);
};
const asMillis = (value) => value?.toMillis?.();
const tokenHex = (value) =>
  typeof value === "string" && /^[0-9a-f]{64}$/.test(value);

exports.claimEmployeeDevice = onCall({ region }, async ({ auth, data }) => {
  if (!auth) throw new HttpsError("unauthenticated", "Sign in again.");
  const {
    deviceId,
    hardwareDeviceId,
    proof,
    platform,
    deviceLabel,
    appVersion,
  } = data || {};
  if (
    ![deviceId, hardwareDeviceId, proof].every(tokenHex) ||
    platform !== "android" ||
    typeof deviceLabel !== "string" ||
    deviceLabel.length > 100 ||
    typeof appVersion !== "string" ||
    appVersion.length > 32
  )
    throw new HttpsError("invalid-argument", "Invalid device registration.");
  const uid = auth.uid;
  const ref = db.doc("activeEmployeeSessions/" + uid);
  const guard = db.doc("privateEmployeeSessions/" + uid);
  const owner = hash(proof);
  const user = await getAuth().getUser(uid);
  if (
    user.disabled ||
    auth.token.auth_time * 1000 < Date.parse(user.tokensValidAfterTime)
  )
    throw new HttpsError("unauthenticated", "Please sign in again.");
  const sessionId = await db.runTransaction(async (tx) => {
    const [profile, session, binding] = await tx.getAll(
      db.doc("users/" + uid),
      ref,
      guard,
    );
    const p = profile.data() || {};
    const now = Date.now();
    if (
      p.role !== "employee" ||
      p.accountStatus !== "active" ||
      p.isDeleted ||
      (p.exitDateAt &&
        now >= asMillis(p.exitDateAt) &&
        now >=
          Math.min(
            asMillis(p.exitAccessUntil) || 0,
            asMillis(p.exitDateAt) + 4 * 86400000,
          ))
    )
      deny("This employee account is unavailable.");
    const prior = session.data() || {};
    const state = binding.data() || {};
    if (auth.token.auth_time * 1000 <= (asMillis(state.revokedAt) || 0))
      throw new HttpsError(
        "unauthenticated",
        "Your administrator signed you out. Sign in again.",
      );
    const bound = state.proofHash === owner;
    const legacyDevice =
      prior.deviceId === deviceId ||
      (/^[0-9a-f]{128}$/.test(prior.deviceId || "") &&
        prior.deviceId.slice(0, 64) === deviceId) ||
      prior.hardwareDeviceId === hardwareDeviceId;
    const fresh =
      prior.status === "active" &&
      now - (asMillis(prior.updatedAt) || now) < 86400000;
    const provider = auth.token.firebase?.sign_in_provider;
    if (provider === "custom") {
      if (
        !bound ||
        !session.exists ||
        prior.sessionId !== auth.token.fsmSession
      )
        throw new HttpsError(
          "unauthenticated",
          "Your device session ended. Sign in again.",
        );
    } else if (provider !== "password")
      deny("Sign in with your employee password.");
    if (fresh && !(state.proofHash ? bound : legacyDevice))
      throw new HttpsError(
        "already-exists",
        "Another device is signed in. Ask an administrator to sign it out.",
      );
    const id =
      (bound || (legacyDevice && !state.proofHash)) && tokenHex(prior.sessionId)
        ? prior.sessionId
        : randomBytes(32).toString("hex");
    tx.set(guard, { proofHash: owner }, { merge: true });
    tx.set(ref, {
      uid,
      deviceId,
      hardwareDeviceId,
      deviceLabel,
      deviceIdVersion: 3,
      sessionId: id,
      platform,
      appVersion,
      status: "active",
      createdAt: prior.createdAt || stamp(),
      lastLoginAt: stamp(),
      lastActivityAt: stamp(),
      updatedAt: stamp(),
    });
    return id;
  });
  const token =
    auth.token.fsmSession === sessionId
      ? null
      : await getAuth().createCustomToken(uid, { fsmSession: sessionId });
  return { sessionId, token };
});

exports.endEmployeeDevices = onCall({ region }, async ({ auth, data }) => {
  if (!auth) throw new HttpsError("unauthenticated", "Sign in again.");
  const uid = data?.uid;
  if (
    typeof uid !== "string" ||
    !/^[A-Za-z0-9_-]{1,128}$/.test(uid) ||
    uid === auth.uid
  )
    throw new HttpsError("invalid-argument", "Choose an employee.");
  const audit = db.collection("auditLogs").doc();
  await db.runTransaction(async (tx) => {
    const [actor, target] = await tx.getAll(
      db.doc("users/" + auth.uid),
      db.doc("users/" + uid),
    );
    if (
      actor.get("role") !== "admin" ||
      actor.get("accountStatus") !== "active" ||
      actor.get("isDeleted") === true ||
      target.get("role") !== "employee"
    )
      deny("Administrator access required.");
    tx.delete(db.doc("activeEmployeeSessions/" + uid));
    tx.set(db.doc("privateEmployeeSessions/" + uid), { revokedAt: stamp() });
    tx.create(audit, {
      action: "employee_logout_everywhere",
      targetUserId: uid,
      performedByUid: auth.uid,
      createdAt: stamp(),
      outcome: "access_revoked",
    });
  });
  await getAuth().revokeRefreshTokens(uid);
  await audit.update({ outcome: "success" });
  return { ended: true };
});

Object.assign(exports, require("./monitoring"));
