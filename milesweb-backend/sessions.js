"use strict";
const { createHash, randomBytes } = require("node:crypto");
const { FieldValue } = require("firebase-admin/firestore");
class ApiError extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}
function createSessionService({ db, authApi }) {
  const getAuth = () => authApi;
  const handlers = {};
  const stamp = () => FieldValue.serverTimestamp();
  const hash = (value) => createHash("sha256").update(value).digest("hex");
  const deny = (message) => {
    throw new ApiError("permission-denied", message);
  };
  const isAdminRole = (value) =>
    typeof value === "string" &&
    ["admin", "superadmin"].includes(value.toLowerCase().replace(/[_\s-]/g, ""));
  const asMillis = (value) => value?.toMillis?.();
  const tokenHex = (value) =>
    typeof value === "string" && /^[0-9a-f]{64}$/.test(value);

  handlers.claimEmployeeDevice = async ({ auth, data }) => {
    if (!auth) throw new ApiError("unauthenticated", "Sign in again.");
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
      throw new ApiError("invalid-argument", "Invalid device registration.");
    const uid = auth.uid;
    const ref = db.doc("activeEmployeeSessions/" + uid);
    const guard = db.doc("privateEmployeeSessions/" + uid);
    const owner = hash(proof);
    const user = await getAuth().getUser(uid);
    if (
      user.disabled ||
      auth.token.auth_time * 1000 < Date.parse(user.tokensValidAfterTime)
    )
      throw new ApiError("unauthenticated", "Please sign in again.");
    const sessionId = await db.runTransaction(async (tx) => {
      const [profile, session, binding] = await tx.getAll(
        db.doc("users/" + uid),
        ref,
        guard,
      );
      const p = profile.data() || {};
      const now = Date.now();
      if (
        !["employee", "admin"].includes(String(p.role || "").toLowerCase()) ||
        (String(p.username || "").trim().toLowerCase() === "echelbee") ||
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
        throw new ApiError(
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
          throw new ApiError(
            "unauthenticated",
            "Your device session ended. Sign in again.",
          );
      } else if (provider !== "password")
        deny("Sign in with your employee password.");
      if (fresh && !(state.proofHash ? bound : legacyDevice))
        throw new ApiError(
          "already-exists",
          "Another device is signed in. Ask an administrator to sign it out.",
        );
      const id =
        (bound || (legacyDevice && !state.proofHash)) &&
        tokenHex(prior.sessionId)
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
  };

  handlers.endEmployeeDevices = async ({ auth, data }) => {
    if (!auth) throw new ApiError("unauthenticated", "Sign in again.");
    const uid = data?.uid;
    if (
      typeof uid !== "string" ||
      !/^[A-Za-z0-9_-]{1,128}$/.test(uid)
    )
      throw new ApiError("invalid-argument", "Choose an account.");
    const audit = db.collection("auditLogs").doc();
    await db.runTransaction(async (tx) => {
      const [actor, target] = await tx.getAll(
        db.doc("users/" + auth.uid),
        db.doc("users/" + uid),
      );
      const targetRole = target.get("role");
      const targetIsRoot =
        String(target.get("username") || "").trim().toLowerCase() === "echelbee";
      if (
        !isAdminRole(actor.get("role")) ||
        actor.get("accountStatus") !== "active" ||
        actor.get("isDeleted") === true ||
        !( ["employee", "admin"].includes(targetRole) ||
          (targetRole === "superadmin" && targetIsRoot) )
      )
        deny("Administrator access required.");
      tx.delete(db.doc("activeEmployeeSessions/" + uid));
      tx.delete(db.doc("employeeWebSessions/" + uid));
      tx.delete(db.doc("privateEmployeeWebSessions/" + uid));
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
  };

  handlers.adminSetEmployeePassword = async ({ auth, data }) => {
    if (!auth) throw new ApiError("unauthenticated", "Sign in again.");
    const uid = data?.userId,
      password = data?.newPassword;
    if (
      typeof uid !== "string" ||
      !/^[A-Za-z0-9_-]{1,128}$/.test(uid) ||
      uid === auth.uid ||
      typeof password !== "string" ||
      password.length < 8 ||
      password.length > 128
    )
      throw new ApiError(
        "invalid-argument",
        "Choose a password of 8 to 128 characters.",
      );
    const actor = await db.doc("users/" + auth.uid).get();
    const target = await db.doc("users/" + uid).get();
    const targetRole = target.get("role");
    const targetIsRoot =
      String(target.get("username") || "").trim().toLowerCase() === "echelbee";
    if (
      !isAdminRole(actor.get("role")) ||
      actor.get("accountStatus") !== "active" ||
      actor.get("isDeleted") === true ||
      !( ["employee", "admin"].includes(targetRole) ||
        (targetRole === "superadmin" && targetIsRoot) ) ||
      target.get("accountStatus") !== "active" ||
      target.get("isDeleted") === true
    )
      throw new ApiError(
        "permission-denied",
        "Only an active employee or administrator account can be reset here.",
      );
    await authApi.updateUser(uid, { password });
    await handlers.endEmployeeDevices({ auth, data: { uid } });
    return { success: true };
  };
  return handlers;
}
module.exports = { createSessionService, ApiError };
