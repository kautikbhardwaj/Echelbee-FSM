"use strict";
const {createSiteHealth}=require('./site-health');
const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const { initializeApp, cert } = require("firebase-admin/app");
const { getAuth } = require("firebase-admin/auth");
const { getFirestore, Timestamp, GeoPoint } = require("firebase-admin/firestore");
const { createSessionService, ApiError } = require("./sessions");
const { createMonitoringService } = require("./monitoring");
const { createWorkflowContext } = require('./workflow-common');
const { createAttendanceWorkflows } = require('./attendance-workflows');
const { createMachineWorkflows } = require('./machine-workflows');
const { createRelationalProjection } = require('./relational-store');
const { createMysqlStore } = require('./mysql-store');
const { createMysqlPrimaryActions } = require('./mysql-primary');
const { createIdentityService } = require('./identity-service');
const { loadFirebaseAuthExport } = require('./firebase-auth-export');
const { createWorkflowEvents } = require('./workflow-events');
const { createWorkflowNotifications } = require('./workflow-notifications');
const { createWorker } = require("./worker");
const { createMailboxSync } = require("./mailbox-sync");

function decodeMysqlValue(value, db) {
  if (Array.isArray(value)) return value.map((item) => decodeMysqlValue(item, db));
  if (!value || typeof value !== "object") return value;
  if (value.__fsmFirestoreType === "timestamp" && typeof value.value === "string") {
    const date = new Date(value.value);
    return Number.isFinite(date.getTime()) ? Timestamp.fromDate(date) : value;
  }
  if (value.__fsmFirestoreType === "geoPoint") {
    const latitude = Number(value.latitude), longitude = Number(value.longitude);
    if (Number.isFinite(latitude) && Number.isFinite(longitude)) return new GeoPoint(latitude, longitude);
  }
  if (value.__fsmFirestoreType === "reference" && typeof value.path === "string") return db.doc(value.path);
  if (value.__fsmFirestoreType === "bytes" && typeof value.base64 === "string") return Buffer.from(value.base64, "base64");
  return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, decodeMysqlValue(item, db)]));
}

function createHttpServer({ authApi, sessions, worker, relational, primaryStore = null, identity = null, allowedOrigins = [], publicServiceMachineOptions = null }) {
  const buckets = new Map();
  const statuses = {
    "invalid-argument": 400,
    unauthenticated: 401,
    "permission-denied": 403,
    "not-found": 404,
    "already-exists": 409,
    "resource-exhausted": 429,
    unavailable: 503,
    "failed-precondition": 412,
    aborted: 409,
  };
  return http.createServer(async (req, res) => {
    res.setHeader("Content-Type", "application/json; charset=utf-8");
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("X-Content-Type-Options", "nosniff");
    const origin = req.headers.origin;
    if (
      origin &&
      ![
        "https://echelbee.in",
        "https://www.echelbee.in",
        "http://localhost:8080",
        "http://127.0.0.1:8080",
        ...allowedOrigins,
      ].includes(origin)
    ) {
      res.writeHead(403);
      return res.end(
        JSON.stringify({
          error: {
            code: "permission-denied",
            message: "Origin is not allowed.",
          },
        }),
      );
    }
    if (origin) {
      res.setHeader("Access-Control-Allow-Origin", origin);
      res.setHeader("Vary", "Origin");
    }
    res.setHeader(
      "Access-Control-Allow-Headers",
      "Authorization, Content-Type",
    );
    res.setHeader("Access-Control-Allow-Methods", "POST, GET, OPTIONS");
    if (req.method === "OPTIONS") {
      res.writeHead(204);
      return res.end();
    }
    const name = new URL(req.url, "http://localhost").pathname
      .split("/")
      .filter(Boolean)
      .pop();
    const pathname = new URL(req.url, "http://localhost").pathname.replace(/\/+$/, "");
    if (req.method === "POST" && pathname === "/v1/public/service-machine-options") {
      const key = (req.socket.remoteAddress || "unknown") + ":publicServiceMachineOptions";
      const now = Date.now(), bucket = buckets.get(key);
      if (!bucket || now - bucket.start >= 600000) buckets.set(key, { start: now, count: 1 });
      else if (++bucket.count > 30) {
        res.writeHead(429);
        return res.end(JSON.stringify({ error: { code: "resource-exhausted", message: "Please wait before checking saved machines again." } }));
      }
      try {
        let body = "";
        for await (const chunk of req) {
          body += chunk;
          if (Buffer.byteLength(body) > 8192) throw new ApiError("invalid-argument", "Request is too large.");
        }
        let data;
        try { data = JSON.parse(body); } catch { throw new ApiError("invalid-argument", "Invalid lookup request."); }
        const result = await publicServiceMachineOptions(data);
        return res.end(JSON.stringify(result));
      } catch (error) {
        const code = Object.hasOwn(statuses, error.code) ? error.code : "internal";
        res.writeHead(statuses[code] || 500);
        return res.end(JSON.stringify({ error: { code, message: code === "internal" ? "Saved machine lookup is unavailable." : error.message } }));
      }
    }
    if (req.method === "GET" && name === "health") {
      const primary = primaryStore ? await primaryStore.status() : { configured: false, ready: false };
      const workerStatus = worker.status();
      const relationalStatus = relational?.status();
      const ready = !primary.configured || primary.ready;
      if (!ready) res.writeHead(503);
      return res.end(JSON.stringify({
        build: 92,
        version: "1.1.73",
        ...workerStatus,
        ready,
        workerReady: workerStatus.ready,
        relational: relationalStatus,
        primaryStore: primary,
        milesWebIdentityReady: Boolean(identity),
      }));
    }
    if (req.method === "POST" && ["/v1/auth/sign-in", "/v1/auth/sign-out", "/v1/auth/session"].includes(pathname)) {
      try {
        if (!identity) throw new ApiError("unavailable", "MilesWeb sign-in is not enabled yet.");
        if (pathname === "/v1/auth/sign-in") {
          let body = "";
          for await (const chunk of req) {
            body += chunk;
            if (Buffer.byteLength(body) > 16384) throw new ApiError("invalid-argument", "Request is too large.");
          }
          let data;
          try { data = JSON.parse(body); } catch { throw new ApiError("invalid-argument", "Invalid sign-in request."); }
          const result = await identity.signIn({ ...data, requestKey: req.socket.remoteAddress || "unknown" });
          return res.end(JSON.stringify({ data: result }));
        }
        const authorization = req.headers.authorization;
        if (typeof authorization !== "string" || !authorization.startsWith("Bearer ") || authorization.length > 256) {
          throw new ApiError("unauthenticated", "Sign in again.");
        }
        const bearer = authorization.slice(7);
        if (pathname === "/v1/auth/sign-out") {
          await identity.signOut(bearer);
          return res.end(JSON.stringify({ data: { signedOut: true } }));
        }
        const session = await identity.authenticate(bearer);
        if (!session) throw new ApiError("unauthenticated", "Your sign-in session has expired. Sign in again.");
        const profile = session.profile || {};
        return res.end(JSON.stringify({ data: {
          sessionId: session.sessionId,
          platform: session.platform,
          expiresAt: session.expiresAt,
          user: {
            uid: session.uid,
            username: profile.username || "",
            fullName: profile.fullName || profile.name || profile.username || "",
            employeeId: profile.employeeId || "",
            role: profile.role || "employee",
            department: profile.department || "",
            designation: profile.designation || "",
            accountStatus: profile.accountStatus || "active",
          },
        } }));
      } catch (error) {
        const code = Object.hasOwn(statuses, error.code) ? error.code : "internal";
        res.writeHead(statuses[code] || 500);
        return res.end(JSON.stringify({ error: {
          code,
          message: code === "internal" ? "The sign-in service could not finish this action." : error.message,
        } }));
      }
    }
    if (req.method !== "POST" || !Object.hasOwn(sessions, name)) {
      res.writeHead(404);
      return res.end(
        JSON.stringify({
          error: { code: "not-found", message: "Endpoint unavailable." },
        }),
      );
    }
    try {
      const authorization = req.headers.authorization;
      if (
        typeof authorization !== "string" ||
        !authorization.startsWith("Bearer ") ||
        authorization.length > 8192
      )
        throw new ApiError("unauthenticated", "Sign in again.");
      const bearer = authorization.slice(7);
      let token;
      let milesSession = null;
      // Firebase ID tokens are JWTs. MilesWeb sessions are opaque random
      // bearers; distinguish them by format and validate them only against
      // the hashed session table in MySQL.
      if (!bearer.includes(".") && identity) {
        milesSession = await identity.authenticate(bearer);
        if (!milesSession) throw new ApiError("unauthenticated", "Your sign-in session has expired. Sign in again.");
        token = {
          uid: milesSession.uid,
          fsmSession: milesSession.platform === "android" ? milesSession.sessionId : undefined,
          fsmWebSession: milesSession.platform === "web" ? milesSession.sessionId : undefined,
          firebase: { sign_in_provider: "password" },
        };
      } else {
        token = await authApi.verifyIdToken(bearer, true);
      }
      const now = Date.now(),
        key = token.uid + ":" + name;
      const requestLimit = name === "primaryQuery" ? 120 :
        name === "primaryGetDocument" || name === "primaryGetOwnProfile" ? 90 : 30;
      const bucket = buckets.get(key);
      if (!bucket || now - bucket.start >= 60000)
        buckets.set(key, { start: now, count: 1 });
      else if (++bucket.count > requestLimit)
        throw new ApiError("resource-exhausted", "Wait a minute and retry.");
      if (buckets.size > 10000)
        for (const [key, value] of buckets)
          if (now - value.start > 60000) buckets.delete(key);
      let body = "";
      for await (const chunk of req) {
        body += chunk;
        if (Buffer.byteLength(body) > (name === 'machineAttachmentUpload' ? 11300000 : name === 'updateWorkOrder' ? 1250000 : 262144))
          throw new ApiError("invalid-argument", "Request is too large.");
      }
      let data;
      try {
        data = JSON.parse(body);
      } catch {
        throw new ApiError("invalid-argument", "Invalid request.");
      }
      const result = await sessions[name]({
        auth: { uid: token.uid, token, ...(milesSession ? { milesIdentity: { platform: milesSession.platform, sessionId: milesSession.sessionId } } : {}) },
        data,
      });
      res.end(JSON.stringify({ data: result }));
    } catch (error) {
      const code =
        typeof error.code === "string" && error.code.startsWith("auth/")
          ? "unauthenticated"
          : Object.hasOwn(statuses, error.code)
            ? error.code
            : "internal";
      res.writeHead(statuses[code] || 500);
      res.end(
        JSON.stringify({
          error: {
            code,
            message:
              code === "internal"
                ? "The server could not finish this action."
                : error.message,
          },
        }),
      );
      if (code === "internal")
        console.error("Backend request failed", name, error.stack || error.message || error.code || error.name);
    }
  });
}
async function main() {
  const configPath =
    process.env.FSM_RUNTIME_CONFIG ||
    path.join(__dirname, "private/runtime.json");
  const config = JSON.parse(fs.readFileSync(configPath, "utf8"));
  if (
    config.projectId !== "ech-el-bee-fsm" ||
    typeof config.mailSecret !== "string" ||
    config.mailSecret.length < 32
  )
    throw Error("Invalid private backend configuration");
  const credentials = JSON.parse(
    fs.readFileSync(
      path.resolve(path.dirname(configPath), config.serviceAccountFile),
      "utf8",
    ),
  );
  if (credentials.project_id !== config.projectId)
    throw Error("Credential project mismatch");
  const app = initializeApp({
    credential: cert(credentials),
    projectId: config.projectId,
  });
  const db = getFirestore(app),
    authApi = getAuth(app);
  const mysqlConfigPath = process.env.FSM_MYSQL_CONFIG || path.join(path.dirname(configPath), "mysql-primary.json");
  let mysqlConfig = config.mysql || null;
  if (fs.existsSync(mysqlConfigPath)) {
    mysqlConfig = JSON.parse(fs.readFileSync(mysqlConfigPath, "utf8"));
  }
  let primaryStore = null;
  let mysqlInitTimer = null;
  if (mysqlConfig?.enabled === true) {
    primaryStore = createMysqlStore({ config: mysqlConfig });
    try {
      await primaryStore.initialize();
    } catch (error) {
      console.error("MySQL mirror initialization deferred", error.code || error.name);
      mysqlInitTimer = setInterval(async () => {
        try {
          await primaryStore.initialize();
          clearInterval(mysqlInitTimer);
          mysqlInitTimer = null;
          console.log("MySQL mirror initialized");
        } catch (retryError) {
          console.error("MySQL mirror retry deferred", retryError.code || retryError.name);
        }
      }, 30000);
      mysqlInitTimer.unref();
    }
  }
  let identity = null;
  if (process.env.FSM_MILESWEB_IDENTITY_ENABLED === "true" && primaryStore) {
    const mysqlStatus = await primaryStore.status();
    const credentialCount = mysqlStatus.ready ? await primaryStore.authCredentialCount() : 0;
    if (mysqlStatus.ready && credentialCount > 0) {
      const privateDir = path.resolve(path.dirname(configPath));
      const exportDir = path.join(privateDir, "account-bootstrap-20261217-4fbe2");
      const payload = loadFirebaseAuthExport({
        privateDir,
        exportFile: process.env.FSM_AUTH_EXPORT_FILE || path.join(exportDir, "firebase-auth-hashes-20261217.enc"),
        keyFile: process.env.FSM_AUTH_EXPORT_KEY_FILE || path.join(exportDir, ".migration-key"),
      });
      identity = createIdentityService({ store: primaryStore, hashConfig: payload.hashConfig, sessionDays: config.identitySessionDays });
      payload.users.length = 0;
    } else {
      console.error("MilesWeb identity remains disabled until MySQL is ready and credentials are imported");
    }
  }
  const context = createWorkflowContext({ db, authApi, config });
  const relational = createRelationalProjection({ db, filename: path.join(path.dirname(configPath), 'fsm-relational.sqlite'), primaryStore });
  context.relational = relational;
  const attendance = createAttendanceWorkflows(context);
  const machines = createMachineWorkflows(context);
  const notifications = createWorkflowNotifications(context);
  const events = createWorkflowEvents(context, { attendance, machines });
  const siteHealth = createSiteHealth(context);
  let monitoring;
  const worker = createWorker({ db, monitoring: () => monitoring, attendance, machines, notifications, events });
  monitoring = createMonitoringService({
    db,
    schedule: worker.schedule,
    config,
  });
  const mysqlActions = primaryStore ? createMysqlPrimaryActions(primaryStore) : {};
  const mailboxActions = createMailboxSync({ ...context, mailboxes: config.mailboxes || [] });
  const sessions = {
    ...createSessionService({ db, authApi }),
    ...attendance.actions,
    ...machines.actions,
    ...notifications.actions,
    ...mysqlActions,
    ...mailboxActions,
  };
  if (primaryStore) {
    async function requireAdminEmployeeTarget(request, targetUid) {
      if (typeof targetUid !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(targetUid) || targetUid === request.auth?.uid) {
        throw new ApiError("invalid-argument", "Choose an employee account.");
      }
      const actor = request.auth?.uid ? await primaryStore.profile(request.auth.uid) : null;
      const target = typeof targetUid === "string" ? await primaryStore.profile(targetUid) : null;
      const role = String(actor?.role || "").toLowerCase().replace(/[_\s-]/g, "");
      const [firebaseActor, firebaseTarget] = await Promise.all([
        db.doc(`users/${request.auth.uid}`).get(),
        db.doc(`users/${targetUid}`).get(),
      ]);
      const firebaseRole = String(firebaseActor.get("role") || "").toLowerCase().replace(/[_\s-]/g, "");
      const targetRole = String(target?.role || "").toLowerCase().replace(/[_\s-]/g, "");
      const targetUsername = String(target?.username || "").trim().toLowerCase();
      const firebaseTargetRole = String(firebaseTarget.get("role") || "").toLowerCase().replace(/[_\s-]/g, "");
      const firebaseTargetUsername = String(firebaseTarget.get("username") || "").trim().toLowerCase();
      const validTarget = (["employee", "admin"].includes(targetRole) || (targetRole === "superadmin" && targetUsername === "echelbee")) &&
        (["employee", "admin"].includes(firebaseTargetRole) || (firebaseTargetRole === "superadmin" && firebaseTargetUsername === "echelbee"));
      if (!actor || actor.accountStatus !== "active" || actor.isDeleted === true || !["admin", "superadmin"].includes(role) ||
          !firebaseActor.exists || !["admin", "superadmin"].includes(firebaseRole) || firebaseActor.get("accountStatus") !== "active" || firebaseActor.get("isDeleted") === true ||
          !target || !validTarget || target.accountStatus !== "active" || target.isDeleted === true ||
          !firebaseTarget.exists || firebaseTarget.get("accountStatus") !== "active" || firebaseTarget.get("isDeleted") === true) {
        throw new ApiError("permission-denied", "Administrator access is required.");
      }
    }
    const endEmployeeDevices = sessions.endEmployeeDevices;
    if (endEmployeeDevices) {
      sessions.endEmployeeDevices = async (request) => {
        await requireAdminEmployeeTarget(request, request.data?.uid);
        await primaryStore.revokeAuthSessionsForUser(request.data.uid);
        return endEmployeeDevices(request);
      };
    }
    const adminSetEmployeePassword = sessions.adminSetEmployeePassword;
    if (adminSetEmployeePassword) {
      sessions.adminSetEmployeePassword = async (request) => {
        await requireAdminEmployeeTarget(request, request.data?.userId);
        // Firebase remains the active password provider during this stage. Drop
        // the previous imported hash before changing it there, so an old
        // password cannot continue to open a MilesWeb session.
        await primaryStore.invalidateAuthCredential(request.data.userId);
        return adminSetEmployeePassword(request);
      };
    }
  }
  if (mysqlActions.reviewLeaveRequest) {
    const mysqlReview = mysqlActions.reviewLeaveRequest;
    const firestoreReview = attendance.actions.reviewLeaveRequest;
    sessions.reviewLeaveRequest = async (request) => {
      const result = await mysqlReview(request);
      try {
        await firestoreReview(request);
      } catch (error) {
        // MySQL is authoritative. Keep the compatibility copy best-effort
        // while older client screens are still being moved to MySQL reads.
        console.error("Leave compatibility mirror failed", error.code || error.name);
      }
      return result;
    };
  }
  if (mysqlActions.updateWorkOrder) {
    const mysqlUpdateWorkOrder = mysqlActions.updateWorkOrder;
    sessions.updateWorkOrder = async (request) => {
      const result = await mysqlUpdateWorkOrder(request);
      try {
        if (result.workOrder) {
          await db.doc(`serviceCalls/${result.workOrderId}`).set(decodeMysqlValue(result.workOrder, db), { merge: false });
        }
      } catch (error) {
        // MySQL is authoritative; this copy supports older screens while they are migrated.
        console.error("Work order compatibility mirror failed", error.code || error.name);
      }
      return result;
    };
  }
  if (mysqlActions.primaryCommitDocuments) {
    const mysqlCommitDocuments = mysqlActions.primaryCommitDocuments;
    sessions.primaryCommitDocuments = async (request) => {
      const result = await mysqlCommitDocuments(request);
      for (const mutation of request.data?.mutations || []) {
        if (!mutation || mutation.operation === "delete" || typeof mutation.path !== "string") continue;
        try {
          const row = await primaryStore.getDocument(mutation.path);
          if (row) await db.doc(mutation.path).set(decodeMysqlValue(row.data, db), { merge: false });
        } catch (error) {
          // MySQL is authoritative; keep legacy Firestore readers updated best-effort.
          console.error("Primary record compatibility mirror failed", mutation.path, error.code || error.name);
        }
      }
      return result;
    };
  }
  const server = createHttpServer({ authApi, sessions, worker, relational, primaryStore, identity, publicServiceMachineOptions: machines.publicServiceMachineOptions });
  const port = Number(process.env.PORT || config.port || 3000);
  server.listen(port, "0.0.0.0", () =>
    console.log("FSM backend build 92 listening on port " + port),
  );
  relational.start();
  await worker.start();
  events.start();
  siteHealth.start();
  const stop = () => {
    relational.stop();
    events.stop();
    siteHealth.stop();
    worker.stop();
    clearInterval(mysqlInitTimer);
    server.close(async () => {
      try { await primaryStore?.close(); } finally { process.exit(0); }
    });
  };
  process.on("SIGTERM", stop);
  process.on("SIGINT", stop);
}
if (require.main === module)
  main().catch((error) => {
    console.error("Backend startup failed", error.code || error.name);
    process.exit(1);
  });
module.exports = { createHttpServer };
