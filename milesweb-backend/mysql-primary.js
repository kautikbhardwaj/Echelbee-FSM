"use strict";

const { validateDocumentPath } = require("./mysql-store");
const { ApiError } = require("./sessions");

const SHARED_EMPLOYEE_COLLECTIONS = new Set([
  "holidays",
  "attendancePolicyVersions",
  "appSettings",
  "salesProducts",
]);

const EMPLOYEE_QUERY_COLLECTIONS = new Set([
  "users",
  "attendance",
  "attendanceDays",
  "locations",
  "locationAttemptEvents",
  "leaveRequests",
  "leaveAdjustmentLedger",
  "payrollEntries",
  "salaryRecords",
  "notifications",
  "serviceCalls",
  "installations",
  "workOrders",
  "machines",
  "counterReadings",
  "counterTemplates",
  "serviceHistory",
  "timeline",
]);

function isAdminRole(role) {
  return typeof role === "string" && ["admin", "superadmin"].includes(role.toLowerCase().replace(/[_\s-]/g, ""));
}

function isSharedRootCollection(collectionPath) {
  return typeof collectionPath === "string" && !collectionPath.includes("/") && SHARED_EMPLOYEE_COLLECTIONS.has(collectionPath);
}

function createMysqlPrimaryActions(store) {
  if (!store) throw new TypeError("MySQL primary store is required.");

  async function actor(auth) {
    if (!auth?.uid) throw new ApiError("unauthenticated", "Sign in again.");
    const profile = await store.profile(auth.uid);
    if (!profile || profile.accountStatus !== "active" || profile.isDeleted === true) {
      throw new ApiError("permission-denied", "This account is unavailable.");
    }
    const admin = isAdminRole(profile.role);
    const employee = profile.role === "employee";
    if (!admin && !employee) throw new ApiError("permission-denied", "FSM access is required.");
    if (employee) {
      const exit = parseDate(profile.exitDateAt || profile.exitDate);
      const graceEnd = parseDate(profile.exitAccessUntil) || (exit ? exit + 4 * 86400000 : null);
      if (exit && Date.now() >= exit && (!graceEnd || Date.now() >= graceEnd)) {
        throw new ApiError("permission-denied", "Employee access has ended.");
      }
      if (auth.milesIdentity) {
        if (auth.milesIdentity.platform !== "android") {
          throw new ApiError("permission-denied", "Employee access is available in the mobile app only.");
        }
      } else {
        const session = await store.getDocument(`activeEmployeeSessions/${auth.uid}`);
        if (
          session?.data?.status !== "active" ||
          !auth.token?.fsmSession ||
          session.data.sessionId !== auth.token.fsmSession
        ) {
          throw new ApiError("unauthenticated", "This employee session is no longer active.");
        }
      }
    }
    return { uid: auth.uid, profile, admin, employee };
  }

  function parseDate(value) {
    if (!value) return null;
    const time = value?.toMillis?.() ?? new Date(value).getTime();
    return Number.isFinite(time) ? time : null;
  }

  async function canRead(who, documentPath, row) {
    if (who.admin) return true;
    if (row.ownerUid === who.uid || documentPath === `users/${who.uid}`) return true;
    if (await store.hasReader(documentPath, who.uid)) return true;
    const { collectionName } = validateDocumentPath(documentPath);
    return isSharedRootCollection(documentPath.split("/").slice(0, -1).join("/"));
  }

  const actions = {};

  // The employee app needs its own profile before it can claim its device
  // session. Restrict this bootstrap read to the authenticated user's profile;
  // all other employee data calls still require the active device session.
  actions.primaryGetOwnProfile = async ({ auth }) => {
    if (!auth?.uid) throw new ApiError("unauthenticated", "Sign in again.");
    const row = await store.getDocument(`users/${auth.uid}`);
    if (!row) throw new ApiError("not-found", "Account profile not found.");
    return { document: row };
  };

  actions.invalidateOwnIdentityCredential = async ({ auth }) => {
    if (!auth?.uid || auth.milesIdentity) {
      throw new ApiError("unauthenticated", "Use your current account sign-in to continue.");
    }
    const profile = await store.profile(auth.uid);
    if (!profile || profile.accountStatus !== "active" || profile.isDeleted === true || !["admin", "superadmin", "employee"].includes(String(profile.role || "").toLowerCase())) {
      throw new ApiError("permission-denied", "This account is unavailable.");
    }
    await store.invalidateAuthCredential(auth.uid);
    return { invalidated: true };
  };

  actions.primaryGetDocument = async ({ auth, data }) => {
    const who = await actor(auth);
    if (typeof data?.path !== "string") throw new ApiError("invalid-argument", "Choose a record.");
    const row = await store.getDocument(data.path);
    if (!row) throw new ApiError("not-found", "Record not found.");
    if (!(await canRead(who, data.path, row))) throw new ApiError("permission-denied", "You may not access this record.");
    return { document: row };
  };

  actions.primaryQuery = async ({ auth, data }) => {
    const who = await actor(auth);
    if (typeof data?.collectionPath !== "string") throw new ApiError("invalid-argument", "Choose a record list.");
    const collectionName = data.collectionPath.split("/").at(-1);
    const parts = data.collectionPath.split("/");
    const allowedNestedMachineHistory = parts.length === 3 && parts[0] === "machines" && ["serviceHistory", "timeline", "counterReadings"].includes(parts[2]);
    if (who.employee && !isSharedRootCollection(data.collectionPath) && !(parts.length === 1 && EMPLOYEE_QUERY_COLLECTIONS.has(collectionName)) && !allowedNestedMachineHistory) {
      throw new ApiError("permission-denied", "This list is not available to employee accounts.");
    }
    let employeeMachineHistoryAccess = false;
    if (who.employee && allowedNestedMachineHistory) {
      const parentPath = `machines/${parts[1]}`;
      const parent = await store.getDocument(parentPath);
      employeeMachineHistoryAccess =
        parent?.ownerUid === who.uid ||
        (Array.isArray(parent?.data?.historyReaderUids) && parent.data.historyReaderUids.includes(who.uid)) ||
        await store.hasReader(parentPath, who.uid);
      if (!employeeMachineHistoryAccess) {
        throw new ApiError("permission-denied", "This machine history is not assigned to your account.");
      }
    }
    if (parts.length % 2 !== 1 || parts.some((part) => !part || part === "." || part === "..")) {
      throw new ApiError("invalid-argument", "Choose a valid record list.");
    }
    const rows = await store.listDocuments(data.collectionPath, {
      actorUid: who.uid,
      isAdmin: who.admin || isSharedRootCollection(data.collectionPath) || employeeMachineHistoryAccess,
      filters: data.filters || [],
      orderBy: data.orderBy || null,
      descending: data.descending === true,
      limit: data.limit,
      offset: data.offset,
    });
    return { documents: rows };
  };

  actions.primaryCommitDocuments = async ({ auth, data }) => {
    const who = await actor(auth);
    if (!who.admin) throw new ApiError("permission-denied", "Administrator access is required for this change.");
    if (!Array.isArray(data?.mutations) || data.mutations.length < 1 || data.mutations.length > 200) {
      throw new ApiError("invalid-argument", "Choose up to 200 record changes.");
    }
    try {
      return await store.commitDocuments(who.uid, data.mutations);
    } catch (error) {
      if (error?.code === "ER_DUP_ENTRY") {
        throw new ApiError("already-exists", "That username or employee code is already in use.");
      }
      if (["permission-denied", "invalid-argument", "not-found", "failed-precondition", "aborted"].includes(error.code)) {
        throw new ApiError(error.code, error.message);
      }
      throw error;
    }
  };

  actions.primarySyncEvent = async ({ auth, data }) => {
    const who = await actor(auth);
    const event = data?.event;
    if (!event || typeof event !== "object" || Array.isArray(event)) {
      throw new ApiError("invalid-argument", "The offline event is invalid.");
    }
    if (who.admin && (event.type === "location_capture" || String(event.type || "").startsWith("attendance_"))) {
      if (String(who.profile.username || "").trim().toLowerCase() === "echelbee") {
        throw new ApiError("permission-denied", "This account is excluded from work location and attendance tracking.");
      }
      const session = await store.getDocument(`activeEmployeeSessions/${who.uid}`);
      if (session?.data?.status !== "active" || !auth.token?.fsmSession || session.data.sessionId !== auth.token.fsmSession) {
        throw new ApiError("unauthenticated", "This administrator device session is no longer active.");
      }
      if (event.type === "location_capture") {
        const payload = event.payload || {};
        const day = payload.workDate;
        if (payload.authSessionId !== auth.token.fsmSession || !/^\d{4}-\d{2}-\d{2}$/.test(day || "")) {
          throw new ApiError("permission-denied", "A location fix must belong to this signed-in shift.");
        }
        const checkIn = await store.getDocument(`attendance/${who.uid}_${day}_in`);
        const checkOut = await store.getDocument(`attendance/${who.uid}_${day}_out`);
        const captured = parseDate(payload.capturedAt || event.occurredAt);
        const start = parseDate(checkIn?.data?.eventAt);
        const end = checkOut?.data?.voided !== true ? parseDate(checkOut?.data?.eventAt) : null;
        if (!checkIn || checkIn.data?.voided === true || start === null || captured === null || captured < start || captured > Date.now() + 60000) {
          throw new ApiError("permission-denied", "Location is only accepted during a checked-in shift.");
        }
        if (end !== null && (!Number.isFinite(end) || captured > end)) {
          const override = await store.getDocument(`locationOverrides/${who.uid}`);
          const row = override?.data || {};
          const enabled = parseDate(row.enabledAt);
          const expires = parseDate(row.expiresAt);
          if (end === null || enabled === null || expires === null || captured < end || captured < enabled || captured > expires || expires > enabled + 86400000 || row.workDate !== day || row.status !== "active") {
            throw new ApiError("permission-denied", "Location collection ended at checkout.");
          }
        }
      }
    }
    try {
      return await store.appendSyncEvent({
        eventId: event.eventId,
        actorUid: who.uid,
        eventType: event.type,
        occurredAt: event.occurredAt,
        payload: event.payload,
      });
    } catch (error) {
      if (error instanceof ApiError) throw error;
      if (["permission-denied", "invalid-argument", "already-exists", "unauthenticated"].includes(error.code)) {
        throw new ApiError(error.code, error.message);
      }
      throw error;
    }
  };

  actions.reviewLeaveRequest = async ({ auth, data }) => {
    const who = await actor(auth);
    if (typeof data?.id !== "string" || typeof data?.status !== "string") {
      throw new ApiError("invalid-argument", "Choose a leave request and status.");
    }
    try {
      return await store.reviewLeaveRequest({
        actorUid: who.uid,
        actorUsername: who.profile.username || who.profile.fullName || who.uid,
        requestId: data.id,
        status: data.status,
        reason: typeof data.reason === "string" ? data.reason : "",
      });
    } catch (error) {
      if (["permission-denied", "invalid-argument", "not-found", "failed-precondition", "already-exists", "aborted"].includes(error.code)) {
        throw new ApiError(error.code, error.message);
      }
      throw error;
    }
  };

  actions.updateWorkOrder = async ({ auth, data }) => {
    const who = await actor(auth);
    if (typeof data?.workOrderId !== "string" || !data.updates || typeof data.updates !== "object" || Array.isArray(data.updates)) {
      throw new ApiError("invalid-argument", "Choose a work order and valid updates.");
    }
    try {
      return await store.updateWorkOrder({
        actorUid: who.uid,
        actorUsername: who.profile.username || who.profile.fullName || who.uid,
        workOrderId: data.workOrderId,
        updates: data.updates,
      });
    } catch (error) {
      if (["permission-denied", "invalid-argument", "not-found", "failed-precondition", "aborted"].includes(error.code)) {
        throw new ApiError(error.code, error.message);
      }
      throw error;
    }
  };

  return actions;
}

module.exports = { createMysqlPrimaryActions, SHARED_EMPLOYEE_COLLECTIONS, EMPLOYEE_QUERY_COLLECTIONS, isAdminRole, isSharedRootCollection };
