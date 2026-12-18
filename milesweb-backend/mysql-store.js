"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { createHash } = require("node:crypto");
const mysql = require("mysql2/promise");
const { encodeFirestoreValue } = require("./firestore-json");

const MAX_QUERY_LIMIT = 500;
const VALID_OPERATORS = new Set(["==", "!=", "<", "<=", ">", ">="]);
const SNAPSHOT_LEDGERS = Object.freeze({
  syncEvent: { table: "fsm_sync_events", cursor: "event_id", columns: "event_id,actor_uid,event_type,client_created_at,received_at,payload_json,result_path" },
  auditEvent: { table: "fsm_audit_events", cursor: "audit_id", columns: "audit_id,actor_uid,action,target_path,before_json,after_json,reason,occurred_at" },
  migrationConflict: { table: "fsm_migration_conflicts", cursor: "path_hash", columns: "HEX(path_hash) AS path_hash_hex,document_path,source_sha256,existing_sha256,detected_at,resolved_at" },
});

function sha256(value) {
  return createHash("sha256").update(value).digest();
}

function sha256Hex(value) {
  return createHash("sha256").update(value).digest("hex");
}

function validateDocumentPath(value) {
  if (typeof value !== "string" || Buffer.byteLength(value, "utf8") > 1024) {
    throw new TypeError("Invalid document path.");
  }
  const segments = value.split("/");
  if (
    segments.length < 2 ||
    segments.length % 2 !== 0 ||
    segments.length > 100 ||
    segments.some((segment) => !segment || segment === "." || segment === "..")
  ) {
    throw new TypeError("Document path must identify a Firestore-style document.");
  }
  return {
    documentPath: value,
    collectionPath: segments.slice(0, -1).join("/"),
    collectionName: segments.at(-2),
    documentId: segments.at(-1),
    pathHash: sha256(value),
  };
}

function validateFieldPath(value) {
  if (
    typeof value !== "string" ||
    value.length > 200 ||
    !/^[A-Za-z0-9_$.-]+$/.test(value) ||
    value.startsWith(".") ||
    value.endsWith(".") ||
    value.includes("..")
  ) {
    throw new TypeError("Invalid query field.");
  }
  return "$" + value.split(".").map((part) => `.${JSON.stringify(part)}`).join("");
}

function ownerOf(documentPath, value) {
  const segments = documentPath.split("/");
  if (segments[0] === "users" && segments.length === 2) return segments[1];
  for (const key of ["userId", "ownerUid", "employeeUid", "recipientUid"]) {
    if (typeof value?.[key] === "string" && value[key]) return value[key];
  }
  return null;
}

function readerUids(value) {
  const readers = new Set();
  for (const key of ["assignedUserIds", "assignedEngineerUids", "engineerUids", "historyReaderUids"]) {
    if (Array.isArray(value?.[key])) {
      for (const uid of value[key]) if (typeof uid === "string" && uid) readers.add(uid);
    }
  }
  for (const key of ["userId", "ownerUid", "employeeUid", "recipientUid", "assignedToUid"]) {
    if (typeof value?.[key] === "string" && value[key]) readers.add(value[key]);
  }
  return [...readers];
}

function isAdminRole(role) {
  return typeof role === "string" && ["admin", "superadmin"].includes(role.toLowerCase().replace(/[_\s-]/g, ""));
}

function jsonValue(value) {
  const encoded = JSON.stringify(value);
  if (encoded === undefined) throw new TypeError("Document data must be JSON serializable.");
  return encoded;
}

function stableJson(value) {
  if (value instanceof Date) return JSON.stringify(value.toISOString());
  if (Array.isArray(value)) return `[${value.map(stableJson).join(",")}]`;
  if (value && typeof value === "object") {
    return `{${Object.keys(value).sort().map((key) => `${JSON.stringify(key)}:${stableJson(value[key])}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

function cloneJson(value) {
  return value == null ? value : JSON.parse(JSON.stringify(value));
}

function setDottedValue(target, field, value, remove = false) {
  const parts = field.split(".");
  let current = target;
  for (const part of parts.slice(0, -1)) {
    if (!current[part] || typeof current[part] !== "object" || Array.isArray(current[part])) current[part] = {};
    current = current[part];
  }
  if (remove) delete current[parts.at(-1)];
  else current[parts.at(-1)] = value;
}

function applyFieldPatch(target, patch, { merge = true } = {}) {
  const result = merge ? cloneJson(target || {}) : {};
  for (const [field, incoming] of Object.entries(patch || {})) {
    const segments = field.split(".");
    if (
      !field || field.length > 200 ||
      segments.some((part) => !part || part === "__proto__" || part === "prototype" || part === "constructor")
    ) {
      throw Object.assign(new Error("Invalid record field."), { code: "invalid-argument" });
    }
    const parts = field.split(".");
    let current = result;
    for (const part of parts.slice(0, -1)) current = current?.[part];
    const oldValue = current && typeof current === "object" ? current[parts.at(-1)] : undefined;
    if (incoming && typeof incoming === "object" && !Array.isArray(incoming) && typeof incoming.__fsmOp === "string") {
      switch (incoming.__fsmOp) {
        case "serverTimestamp": setDottedValue(result, field, new Date().toISOString()); break;
        case "delete": setDottedValue(result, field, null, true); break;
        case "increment": {
          const amount = Number(incoming.operand);
          if (!Number.isFinite(amount)) throw Object.assign(new Error("Invalid increment value."), { code: "invalid-argument" });
          setDottedValue(result, field, (Number(oldValue) || 0) + amount);
          break;
        }
        case "arrayUnion": {
          if (!Array.isArray(incoming.operand)) throw Object.assign(new Error("Invalid array update."), { code: "invalid-argument" });
          const values = Array.isArray(oldValue) ? [...oldValue] : [];
          for (const item of incoming.operand) if (!values.some((prior) => stableJson(prior) === stableJson(item))) values.push(item);
          setDottedValue(result, field, values);
          break;
        }
        case "arrayRemove": {
          if (!Array.isArray(incoming.operand)) throw Object.assign(new Error("Invalid array update."), { code: "invalid-argument" });
          const remove = new Set(incoming.operand.map(stableJson));
          setDottedValue(result, field, (Array.isArray(oldValue) ? oldValue : []).filter((item) => !remove.has(stableJson(item))));
          break;
        }
        default: throw Object.assign(new Error("Unsupported field operation."), { code: "invalid-argument" });
      }
      continue;
    }
    if (incoming && typeof incoming === "object" && !Array.isArray(incoming)) {
      const base = oldValue && typeof oldValue === "object" && !Array.isArray(oldValue) ? oldValue : {};
      setDottedValue(result, field, applyFieldPatch(base, incoming, { merge: true }));
    } else {
      setDottedValue(result, field, incoming);
    }
  }
  return result;
}

function mysqlDate(value) {
  if (!value) return null;
  if (value && typeof value === "object") {
    if (value.__fsmFirestoreType === "timestamp" && value.value) value = value.value;
    else if (Number.isFinite(Number(value.seconds))) {
      value = Number(value.seconds) * 1000 + (Number(value.nanoseconds) || 0) / 1e6;
    }
  }
  const date = value instanceof Date ? value : new Date(value);
  if (!Number.isFinite(date.getTime())) return null;
  return date.toISOString().slice(0, 23).replace("T", " ");
}

function timestampMillis(value) {
  const date = mysqlDate(value);
  return date ? new Date(`${date.replace(" ", "T")}Z`).getTime() : null;
}

function locationColumns(data) {
  if (data?.latitude === null || data?.longitude === null || data?.latitude === undefined || data?.longitude === undefined) return null;
  const latitude = Number(data?.latitude);
  const longitude = Number(data?.longitude);
  if (
    !Number.isFinite(latitude) || latitude < -90 || latitude > 90 ||
    !Number.isFinite(longitude) || longitude < -180 || longitude > 180
  ) return null;
  return {
    latitude,
    longitude,
    accuracy: Number.isFinite(Number(data.accuracyMeters)) ? Number(data.accuracyMeters) : null,
  };
}

function createMysqlStore({ config, schemaPath = path.join(__dirname, "db", "mysql-schema.sql") }) {
  if (!config || config.enabled !== true) throw new Error("MilesWeb MySQL primary storage is not enabled.");
  for (const field of ["host", "database", "user", "password"]) {
    if (typeof config[field] !== "string" || !config[field]) throw new Error(`Missing MySQL configuration: ${field}.`);
  }
  const pool = mysql.createPool({
    host: config.host,
    port: Number(config.port || 3306),
    database: config.database,
    user: config.user,
    password: config.password,
    charset: "utf8mb4",
    timezone: "Z",
    waitForConnections: true,
    connectionLimit: Math.min(10, Math.max(2, Number(config.connectionLimit || 5))),
    queueLimit: Math.max(10, Number(config.queueLimit || 40)),
    connectTimeout: 10000,
    enableKeepAlive: true,
    keepAliveInitialDelay: 0,
    ssl: config.ssl === true ? { rejectUnauthorized: true } : undefined,
  });
  let initialized = false;

  async function initialize() {
    if (initialized) return;
    const schema = fs.readFileSync(schemaPath, "utf8");
    const connection = await pool.getConnection();
    try {
      for (const statement of schema.split(";").map((part) => part.trim()).filter(Boolean)) {
        await connection.query(statement);
      }
      const [profiles] = await connection.execute(
        "SELECT document_id,document_json FROM fsm_documents WHERE collection_path='users' AND is_deleted=0",
      );
      for (const profileRow of profiles) {
        const profileData = typeof profileRow.document_json === "string"
          ? JSON.parse(profileRow.document_json)
          : profileRow.document_json;
        const username = String(profileData?.username || "").trim().toLowerCase();
        if (!profileData?.isDeleted && username && username.length <= 100) {
          await connection.execute(
            "INSERT IGNORE INTO fsm_username_index(user_uid,username_key) VALUES (?,?)",
            [profileRow.document_id, username],
          );
        }
        const employeeCode = String(profileData?.employeeId || "").trim().toUpperCase();
        if (!profileData?.isDeleted && profileData?.role === "employee" && employeeCode && employeeCode.length <= 64) {
          await connection.execute(
            "INSERT IGNORE INTO fsm_employee_code_index(user_uid,employee_code_key) VALUES (?,?)",
            [profileRow.document_id, employeeCode],
          );
        }
      }
      await connection.ping();
      initialized = true;
    } finally {
      connection.release();
    }
  }

  async function profile(uid, connection = pool) {
    const pathInfo = validateDocumentPath(`users/${uid}`);
    const [rows] = await connection.execute(
      "SELECT document_json FROM fsm_documents WHERE path_hash=? AND is_deleted=0 LIMIT 1",
      [pathInfo.pathHash],
    );
    if (!rows.length) return null;
    return typeof rows[0].document_json === "string"
      ? JSON.parse(rows[0].document_json)
      : rows[0].document_json;
  }

  async function importAuthCredentials(records) {
    if (!initialized) throw new Error("MySQL store is not initialized.");
    if (!Array.isArray(records) || records.length < 1 || records.length > 1000) {
      throw Object.assign(new TypeError("Invalid credential import batch."), { code: "invalid-auth-import-batch" });
    }
    const connection = await pool.getConnection();
    let imported = 0;
    let identical = 0;
    try {
      await connection.beginTransaction();
      for (const record of records) {
        const uid = String(record?.uid || "");
        const username = String(record?.usernameKey || "").trim().toLowerCase();
        const email = String(record?.email || "").trim().toLowerCase();
        const hash = String(record?.passwordHashB64 || "");
        const salt = String(record?.passwordSaltB64 || "");
        const claims = record?.customClaims && typeof record.customClaims === "object" && !Array.isArray(record.customClaims)
          ? record.customClaims
          : {};
        if (!/^[A-Za-z0-9_-]{1,128}$/.test(uid) || !/^[a-z0-9._-]{1,100}$/.test(username) ||
            !email || email.length > 320 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
            !/^[A-Za-z0-9+/]+={0,2}$/.test(hash) || hash.length > 512 ||
            !/^[A-Za-z0-9+/]+={0,2}$/.test(salt) || salt.length > 256) {
          throw Object.assign(new TypeError("A credential record failed validation."), { code: "invalid-auth-credential-record" });
        }
        const indexed = await connection.execute(
          "SELECT username_key FROM fsm_username_index WHERE user_uid=? FOR UPDATE",
          [uid],
        );
        if (!indexed[0].length || indexed[0][0].username_key !== username) {
          throw new Error("A credential does not match an active MilesWeb account index.");
        }
        const [existing] = await connection.execute(
          `SELECT user_uid,username_key,auth_email,password_hash_b64,password_salt_b64,
             custom_claims_json,disabled,credential_scheme
           FROM fsm_auth_credentials
           WHERE user_uid=? OR username_key=? OR auth_email=? FOR UPDATE`,
          [uid, username, email],
        );
        if (existing.length) {
          const row = existing[0];
          const oldClaims = typeof row.custom_claims_json === "string"
            ? JSON.parse(row.custom_claims_json)
            : row.custom_claims_json;
          const same = row.user_uid === uid && row.username_key === username && row.auth_email === email &&
            row.password_hash_b64 === hash && row.password_salt_b64 === salt &&
            Number(row.disabled) === (record.disabled ? 1 : 0) &&
            stableJson(oldClaims) === stableJson(claims) && row.credential_scheme === "firebase-scrypt";
          if (!same) throw new Error("Credential import conflicts with existing identity data; no records were changed.");
          identical++;
          continue;
        }
        await connection.execute(
          `INSERT INTO fsm_auth_credentials
            (user_uid,username_key,auth_email,password_hash_b64,password_salt_b64,custom_claims_json,disabled,credential_scheme)
           VALUES (?,?,?,?,?,?,?,'firebase-scrypt')`,
          [uid, username, email, hash, salt, jsonValue(claims), record.disabled ? 1 : 0],
        );
        imported++;
      }
      await connection.commit();
      return { total: records.length, imported, identical };
    } catch (error) {
      await connection.rollback();
      throw error;
    } finally {
      connection.release();
    }
  }

  async function authCredentialByUsername(usernameKey) {
    const username = String(usernameKey || "").trim().toLowerCase();
    if (!/^[a-z0-9._-]{1,100}$/.test(username)) return null;
    const [rows] = await pool.execute(
      `SELECT c.user_uid,c.username_key,c.auth_email,c.password_hash_b64,c.password_salt_b64,
         c.custom_claims_json,c.disabled,c.credential_scheme,c.failed_login_count,c.locked_until,
         d.document_json AS profile_json
       FROM fsm_auth_credentials c
       LEFT JOIN fsm_documents d ON d.collection_path='users' AND d.document_id=c.user_uid AND d.is_deleted=0
       WHERE c.username_key=? LIMIT 1`,
      [username],
    );
    if (!rows.length) return null;
    const row = rows[0];
    return {
      uid: row.user_uid,
      usernameKey: row.username_key,
      email: row.auth_email,
      passwordHashB64: row.password_hash_b64,
      passwordSaltB64: row.password_salt_b64,
      customClaims: typeof row.custom_claims_json === "string" ? JSON.parse(row.custom_claims_json) : row.custom_claims_json,
      disabled: Boolean(row.disabled),
      credentialScheme: row.credential_scheme,
      failedLoginCount: Number(row.failed_login_count),
      lockedUntil: row.locked_until,
      profile: row.profile_json ? (typeof row.profile_json === "string" ? JSON.parse(row.profile_json) : row.profile_json) : null,
    };
  }

  async function authCredentialCount() {
    const [rows] = await pool.execute("SELECT COUNT(*) AS total FROM fsm_auth_credentials");
    return Number(rows[0]?.total || 0);
  }

  async function recordAuthFailure(userUid, maxFailures = 5, lockSeconds = 900) {
    const threshold = Math.max(3, Math.min(10, Number(maxFailures) || 5));
    const lockFor = Math.max(60, Math.min(3600, Number(lockSeconds) || 900));
    await pool.execute(
      `UPDATE fsm_auth_credentials SET failed_login_count=failed_login_count+1,
       locked_until=CASE WHEN failed_login_count+1>=? THEN DATE_ADD(UTC_TIMESTAMP(3), INTERVAL ? SECOND) ELSE locked_until END
       WHERE user_uid=?`,
      [threshold, lockFor, userUid],
    );
  }

  async function recordAuthSuccess(userUid) {
    await pool.execute(
      "UPDATE fsm_auth_credentials SET failed_login_count=0,locked_until=NULL,last_login_at=UTC_TIMESTAMP(3) WHERE user_uid=?",
      [userUid],
    );
  }

  async function createAuthSession({ tokenHash, userUid, sessionId, platform, deviceId = null, deviceSessionId = null, expiresAt, singleSession = false }) {
    if (!Buffer.isBuffer(tokenHash) || tokenHash.length !== 32 ||
        !/^[A-Za-z0-9_-]{1,128}$/.test(String(userUid || "")) ||
        !/^[a-f0-9]{64}$/.test(String(sessionId || "")) ||
        !["android", "web", "admin_phone"].includes(platform) ||
        (deviceId !== null && !/^[a-f0-9]{64}$/.test(String(deviceId))) ||
        (deviceSessionId !== null && !/^[a-f0-9]{64}$/.test(String(deviceSessionId)))) {
      throw new TypeError("Invalid sign-in session data.");
    }
    const expiry = expiresAt instanceof Date ? expiresAt : new Date(expiresAt);
    if (!Number.isFinite(expiry.getTime()) || expiry.getTime() <= Date.now()) throw new TypeError("Invalid sign-in session expiry.");
    const connection = await pool.getConnection();
    try {
      await connection.beginTransaction();
      if (singleSession) {
        const [owner] = await connection.execute(
          "SELECT user_uid FROM fsm_auth_credentials WHERE user_uid=? FOR UPDATE",
          [userUid],
        );
        if (!owner.length) throw new Error("Account credentials are unavailable.");
        await connection.execute(
          "UPDATE fsm_auth_sessions SET revoked_at=UTC_TIMESTAMP(3) WHERE user_uid=? AND revoked_at IS NULL AND expires_at>UTC_TIMESTAMP(3)",
          [userUid],
        );
      }
      await connection.execute(
        `INSERT INTO fsm_auth_sessions
          (token_hash,user_uid,session_id,platform,device_id,device_session_id,expires_at)
         VALUES (?,?,?,?,?,?,?)`,
        [tokenHash, userUid, sessionId, platform, deviceId, deviceSessionId, expiry.toISOString().slice(0, 23).replace("T", " ")],
      );
      await connection.commit();
      return true;
    } catch (error) {
      await connection.rollback();
      throw error;
    } finally {
      connection.release();
    }
  }

  async function authSessionByTokenHash(tokenHash, { touch = true } = {}) {
    if (!Buffer.isBuffer(tokenHash) || tokenHash.length !== 32) return null;
    const [rows] = await pool.execute(
      `SELECT s.user_uid,s.session_id,s.platform,s.device_id,s.device_session_id,s.expires_at,
         c.custom_claims_json,c.disabled,d.document_json AS profile_json
       FROM fsm_auth_sessions s
       JOIN fsm_auth_credentials c ON c.user_uid=s.user_uid
       LEFT JOIN fsm_documents d ON d.collection_path='users' AND d.document_id=s.user_uid AND d.is_deleted=0
       WHERE s.token_hash=? AND s.revoked_at IS NULL AND s.expires_at>UTC_TIMESTAMP(3) LIMIT 1`,
      [tokenHash],
    );
    if (!rows.length) return null;
    if (touch) {
      await pool.execute("UPDATE fsm_auth_sessions SET last_seen_at=UTC_TIMESTAMP(3) WHERE token_hash=?", [tokenHash]);
    }
    const row = rows[0];
    return {
      uid: row.user_uid,
      sessionId: row.session_id,
      platform: row.platform,
      deviceId: row.device_id,
      deviceSessionId: row.device_session_id,
      expiresAt: row.expires_at,
      customClaims: typeof row.custom_claims_json === "string" ? JSON.parse(row.custom_claims_json) : row.custom_claims_json,
      disabled: Boolean(row.disabled),
      profile: row.profile_json ? (typeof row.profile_json === "string" ? JSON.parse(row.profile_json) : row.profile_json) : null,
    };
  }

  async function revokeAuthSession(tokenHash) {
    if (!Buffer.isBuffer(tokenHash) || tokenHash.length !== 32) return false;
    const [result] = await pool.execute(
      "UPDATE fsm_auth_sessions SET revoked_at=UTC_TIMESTAMP(3) WHERE token_hash=? AND revoked_at IS NULL",
      [tokenHash],
    );
    return result.affectedRows > 0;
  }

  async function revokeAuthSessionsForUser(userUid) {
    const [result] = await pool.execute(
      "UPDATE fsm_auth_sessions SET revoked_at=UTC_TIMESTAMP(3) WHERE user_uid=? AND revoked_at IS NULL",
      [userUid],
    );
    return Number(result.affectedRows || 0);
  }

  async function invalidateAuthCredential(userUid) {
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(String(userUid || ""))) {
      throw Object.assign(new TypeError("Invalid account reference."), { code: "invalid-argument" });
    }
    const connection = await pool.getConnection();
    try {
      await connection.beginTransaction();
      await connection.execute(
        "UPDATE fsm_auth_sessions SET revoked_at=UTC_TIMESTAMP(3) WHERE user_uid=? AND revoked_at IS NULL",
        [userUid],
      );
      const [result] = await connection.execute(
        "DELETE FROM fsm_auth_credentials WHERE user_uid=?",
        [userUid],
      );
      await connection.commit();
      return { credentialRemoved: result.affectedRows > 0 };
    } catch (error) {
      await connection.rollback();
      throw error;
    } finally {
      connection.release();
    }
  }

  async function getDocument(documentPath, connection = pool) {
    const pathInfo = validateDocumentPath(documentPath);
    const [rows] = await connection.execute(
      "SELECT document_path, document_json, revision, updated_at, is_deleted, owner_uid FROM fsm_documents WHERE path_hash=? LIMIT 1",
      [pathInfo.pathHash],
    );
    if (!rows.length || rows[0].is_deleted) return null;
    const data = typeof rows[0].document_json === "string"
      ? JSON.parse(rows[0].document_json)
      : rows[0].document_json;
    return { id: pathInfo.documentId, path: documentPath, data, ownerUid: rows[0].owner_uid, revision: Number(rows[0].revision), updatedAt: rows[0].updated_at };
  }

  async function putDocument(connection, documentPath, data, { expectedRevision = null, ownerUid = null, isDeleted = false, allowIndexConflicts = false } = {}) {
    const pathInfo = validateDocumentPath(documentPath);
    if (!data || typeof data !== "object" || Array.isArray(data)) throw new TypeError("Document data must be an object.");
    const payload = jsonValue(data);
    const digest = sha256Hex(payload);
    const resolvedOwner = ownerUid || ownerOf(documentPath, data);
    const [current] = await connection.execute(
      "SELECT revision,payload_sha256,is_deleted FROM fsm_documents WHERE path_hash=? FOR UPDATE",
      [pathInfo.pathHash],
    );
    const priorRevision = current.length ? Number(current[0].revision) : 0;
    if (expectedRevision !== null && expectedRevision !== priorRevision) {
      const error = new Error("This record changed on another device. Refresh and retry.");
      error.code = "aborted";
      throw error;
    }
    if (current.length && current[0].payload_sha256 === digest && Number(current[0].is_deleted) === (isDeleted ? 1 : 0)) {
      return { path: documentPath, revision: priorRevision, payloadSha256: digest, unchanged: true };
    }
    const nextRevision = priorRevision + 1;
    await connection.execute(
      `INSERT INTO fsm_documents
        (path_hash,document_path,collection_path,collection_name,document_id,owner_uid,document_json,payload_sha256,revision,is_deleted)
       VALUES (?,?,?,?,?,?,?,?,?,?)
       ON DUPLICATE KEY UPDATE owner_uid=VALUES(owner_uid),document_json=VALUES(document_json),
        payload_sha256=VALUES(payload_sha256),revision=VALUES(revision),is_deleted=VALUES(is_deleted),updated_at=CURRENT_TIMESTAMP(3)`,
      [pathInfo.pathHash, pathInfo.documentPath, pathInfo.collectionPath, pathInfo.collectionName,
        pathInfo.documentId, resolvedOwner, payload, digest, nextRevision, isDeleted ? 1 : 0],
    );
    if (pathInfo.collectionName === "users" && pathInfo.documentPath.split("/").length === 2) {
      await connection.execute("DELETE FROM fsm_username_index WHERE user_uid=?", [pathInfo.documentId]);
      await connection.execute("DELETE FROM fsm_employee_code_index WHERE user_uid=?", [pathInfo.documentId]);
      const username = String(data.username || "").trim().toLowerCase();
      if (!isDeleted && data.isDeleted !== true && username && username.length <= 100) {
        await connection.execute(
          `${allowIndexConflicts ? "INSERT IGNORE" : "INSERT"} INTO fsm_username_index(user_uid,username_key) VALUES (?,?)`,
          [pathInfo.documentId, username],
        );
      }
      const employeeCode = String(data.employeeId || "").trim().toUpperCase();
      if (!isDeleted && data.isDeleted !== true && data.role === "employee" && employeeCode && employeeCode.length <= 64) {
        await connection.execute(
          `${allowIndexConflicts ? "INSERT IGNORE" : "INSERT"} INTO fsm_employee_code_index(user_uid,employee_code_key) VALUES (?,?)`,
          [pathInfo.documentId, employeeCode],
        );
      }
    }
    await connection.execute("DELETE FROM fsm_document_readers WHERE path_hash=?", [pathInfo.pathHash]);
    for (const uid of readerUids(data)) {
      await connection.execute("INSERT IGNORE INTO fsm_document_readers(path_hash,reader_uid) VALUES (?,?)", [pathInfo.pathHash, uid]);
    }
    if (pathInfo.collectionName === "locations" && !isDeleted) {
      const columns = locationColumns(data);
      const uid = resolvedOwner || data.userId;
      const eventId = String(data.eventId || pathInfo.documentId).slice(0, 180);
      if (columns && typeof uid === "string" && uid) {
        const date = /^\d{4}-\d{2}-\d{2}$/.test(data.workDate || "") ? data.workDate : null;
        await connection.execute(
          `INSERT INTO employee_location_events
            (path_hash,employee_uid,event_id,work_date,captured_at,received_at,latitude,longitude,accuracy_meters,source,network_status)
           VALUES (?,?,?,?,?,CURRENT_TIMESTAMP(3),?,?,?,?,?)
           ON DUPLICATE KEY UPDATE captured_at=VALUES(captured_at),latitude=VALUES(latitude),longitude=VALUES(longitude),
            accuracy_meters=VALUES(accuracy_meters),network_status=VALUES(network_status)`,
          [pathInfo.pathHash, uid, eventId, date, mysqlDate(data.capturedAt || data.createdAt), columns.latitude,
            columns.longitude, columns.accuracy, String(data.source || "unknown").slice(0, 32), String(data.networkStatus || "").slice(0, 24) || null],
        );
      }
    }
    return { path: documentPath, revision: nextRevision, payloadSha256: digest };
  }

  async function mirrorFirestoreDocument(documentPath, firestoreData, isDeleted = false) {
    const data = encodeFirestoreValue(firestoreData);
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      throw new TypeError("Firestore mirror data must be an object.");
    }
    const connection = await pool.getConnection();
    try {
      await connection.beginTransaction();
      const saved = await putDocument(connection, documentPath, data, {
        ownerUid: ownerOf(documentPath, data),
        isDeleted: isDeleted === true,
        allowIndexConflicts: true,
      });
      await connection.commit();
      return saved;
    } catch (error) {
      await connection.rollback();
      throw error;
    } finally {
      connection.release();
    }
  }

  async function listDocuments(collectionPath, { actorUid, isAdmin = false, filters = [], orderBy = null, descending = false, limit = 100, offset = 0 } = {}) {
    if (typeof collectionPath !== "string" || !collectionPath || collectionPath.split("/").length % 2 !== 1 || Buffer.byteLength(collectionPath) > 512) {
      throw new TypeError("Invalid collection path.");
    }
    if (!Array.isArray(filters) || filters.length > 12) throw new TypeError("Invalid query filters.");
    const clauses = ["d.collection_path=?", "d.is_deleted=0"];
    const args = [collectionPath];
    if (!isAdmin) {
      if (!actorUid) throw Object.assign(new Error("Sign in again."), { code: "unauthenticated" });
      clauses.push("(d.owner_uid=? OR EXISTS (SELECT 1 FROM fsm_document_readers r WHERE r.path_hash=d.path_hash AND r.reader_uid=?))");
      args.push(actorUid, actorUid);
    }
    for (const filter of filters) {
      if (!filter || !VALID_OPERATORS.has(filter.operator)) throw new TypeError("Unsupported query operator.");
      const jsonPath = validateFieldPath(filter.field);
      clauses.push(`JSON_EXTRACT(d.document_json, ?) ${filter.operator === "==" ? "=" : filter.operator} JSON_EXTRACT(?, '$')`);
      args.push(jsonPath, jsonValue(filter.value));
    }
    const take = Math.max(1, Math.min(MAX_QUERY_LIMIT, Number.isInteger(limit) ? limit : 100));
    const skip = Math.max(0, Math.min(1000000, Number.isInteger(offset) ? offset : 0));
    let ordering = "d.updated_at DESC";
    if (orderBy) {
      const jsonPath = validateFieldPath(orderBy);
      ordering = `JSON_UNQUOTE(JSON_EXTRACT(d.document_json, ?)) ${descending ? "DESC" : "ASC"}, d.path_hash ASC`;
      args.push(jsonPath);
    }
    const sql = `SELECT d.document_path,d.document_id,d.document_json,d.revision,d.updated_at
      FROM fsm_documents d WHERE ${clauses.join(" AND ")} ORDER BY ${ordering} LIMIT ? OFFSET ?`;
    args.push(take, skip);
    const [rows] = await pool.execute(sql, args);
    return rows.map((row) => ({
      id: row.document_id,
      path: row.document_path,
      data: typeof row.document_json === "string" ? JSON.parse(row.document_json) : row.document_json,
      revision: Number(row.revision),
      updatedAt: row.updated_at,
    }));
  }

  async function hasReader(documentPath, uid) {
    const pathInfo = validateDocumentPath(documentPath);
    const [rows] = await pool.execute(
      "SELECT 1 FROM fsm_document_readers WHERE path_hash=? AND reader_uid=? LIMIT 1",
      [pathInfo.pathHash, uid],
    );
    return rows.length > 0;
  }

  async function listSnapshotBatch(afterHash = null, limit = 250) {
    const take = Math.max(1, Math.min(500, Number.isInteger(limit) ? limit : 250));
    const [rows] = afterHash
      ? await pool.execute(
          "SELECT document_path,document_json,payload_sha256,is_deleted,HEX(path_hash) AS path_hash_hex FROM fsm_documents WHERE path_hash>? ORDER BY path_hash LIMIT ?",
          [Buffer.from(afterHash, "hex"), take],
        )
      : await pool.execute(
          "SELECT document_path,document_json,payload_sha256,is_deleted,HEX(path_hash) AS path_hash_hex FROM fsm_documents ORDER BY path_hash LIMIT ?",
          [take],
        );
    return rows.map((row) => ({
      path: row.document_path,
      data: typeof row.document_json === "string" ? JSON.parse(row.document_json) : row.document_json,
      sha256: row.payload_sha256,
      deleted: Boolean(row.is_deleted),
      cursor: String(row.path_hash_hex).toLowerCase(),
    }));
  }

  async function listLedgerSnapshotBatch(kind, afterCursor = null, limit = 250) {
    const definition = SNAPSHOT_LEDGERS[kind];
    if (!definition) throw new TypeError("Unsupported snapshot ledger.");
    const take = Math.max(1, Math.min(500, Number.isInteger(limit) ? limit : 250));
    const cursorColumn = kind === "migrationConflict" ? "path_hash" : definition.cursor;
    const query = kind === "migrationConflict"
      ? afterCursor
        ? `SELECT ${definition.columns} FROM ${definition.table} WHERE path_hash>UNHEX(?) ORDER BY path_hash LIMIT ?`
        : `SELECT ${definition.columns} FROM ${definition.table} ORDER BY path_hash LIMIT ?`
      : afterCursor
        ? `SELECT ${definition.columns} FROM ${definition.table} WHERE ${cursorColumn}>? ORDER BY ${cursorColumn} LIMIT ?`
        : `SELECT ${definition.columns} FROM ${definition.table} ORDER BY ${cursorColumn} LIMIT ?`;
    const args = afterCursor ? [afterCursor, take] : [take];
    const [rows] = await pool.execute(query, args);
    return rows.map((row) => {
      const data = Object.fromEntries(Object.entries(row).map(([key, value]) => {
        if (value instanceof Date) return [key, value.toISOString()];
        if (typeof value === "string" && ["payload_json", "before_json", "after_json"].includes(key)) {
          try { return [key, JSON.parse(value)]; } catch { return [key, value]; }
        }
        return [key, value];
      }));
      const cursor = kind === "migrationConflict" ? String(row.path_hash_hex).toLowerCase() : String(row[definition.cursor]);
      return { kind, data, cursor };
    });
  }

  async function importLedgerSnapshotRecord(kind, data) {
    if (!data || typeof data !== "object" || Array.isArray(data)) throw new TypeError("Snapshot ledger record is invalid.");
    let id;
    let selectSql;
    let insertSql;
    let parameters;
    let jsonFields = [];
    let dateFields = [];
    if (kind === "syncEvent") {
      if (typeof data.event_id !== "string" || typeof data.actor_uid !== "string" || typeof data.event_type !== "string") throw new TypeError("Snapshot sync event is invalid.");
      id = data.event_id;
      selectSql = "SELECT event_id,actor_uid,event_type,client_created_at,received_at,payload_json,result_path FROM fsm_sync_events WHERE event_id=? LIMIT 1";
      insertSql = "INSERT INTO fsm_sync_events(event_id,actor_uid,event_type,client_created_at,received_at,payload_json,result_path) VALUES (?,?,?,?,?,?,?)";
      parameters = [data.event_id, data.actor_uid, data.event_type, mysqlDate(data.client_created_at), mysqlDate(data.received_at), jsonValue(data.payload_json || {}), data.result_path || null];
      jsonFields = ["payload_json"];
      dateFields = ["client_created_at", "received_at"];
    } else if (kind === "auditEvent") {
      if (typeof data.audit_id !== "string" || typeof data.actor_uid !== "string" || typeof data.action !== "string") throw new TypeError("Snapshot audit event is invalid.");
      id = data.audit_id;
      selectSql = "SELECT audit_id,actor_uid,action,target_path,before_json,after_json,reason,occurred_at FROM fsm_audit_events WHERE audit_id=? LIMIT 1";
      insertSql = "INSERT INTO fsm_audit_events(audit_id,actor_uid,action,target_path,before_json,after_json,reason,occurred_at) VALUES (?,?,?,?,?,?,?,?)";
      parameters = [data.audit_id, data.actor_uid, data.action, data.target_path || null, data.before_json == null ? null : jsonValue(data.before_json), data.after_json == null ? null : jsonValue(data.after_json), data.reason || null, mysqlDate(data.occurred_at)];
      jsonFields = ["before_json", "after_json"];
      dateFields = ["occurred_at"];
    } else if (kind === "migrationConflict") {
      if (!/^[a-f0-9]{64}$/i.test(data.path_hash_hex || "") || typeof data.document_path !== "string" || typeof data.source_sha256 !== "string") throw new TypeError("Snapshot migration conflict is invalid.");
      id = data.path_hash_hex.toLowerCase();
      selectSql = "SELECT HEX(path_hash) AS path_hash_hex,document_path,source_sha256,existing_sha256,detected_at,resolved_at FROM fsm_migration_conflicts WHERE path_hash=UNHEX(?) LIMIT 1";
      insertSql = "INSERT INTO fsm_migration_conflicts(path_hash,document_path,source_sha256,existing_sha256,detected_at,resolved_at) VALUES (UNHEX(?),?,?,?,?,?)";
      parameters = [id, data.document_path, data.source_sha256, data.existing_sha256 || null, mysqlDate(data.detected_at), mysqlDate(data.resolved_at)];
      dateFields = ["detected_at", "resolved_at"];
    } else {
      throw new TypeError("Unsupported snapshot ledger.");
    }

    const [existingRows] = await pool.execute(selectSql, [id]);
    const normalize = (row) => Object.fromEntries(Object.entries(row).map(([key, value]) => {
      if (value instanceof Date) return [key, value.toISOString()];
      if (dateFields.includes(key) && value) {
        const parsed = new Date(value);
        return [key, Number.isFinite(parsed.getTime()) ? parsed.toISOString() : value];
      }
      if (jsonFields.includes(key) && typeof value === "string") {
        try { return [key, JSON.parse(value)]; } catch { return [key, value]; }
      }
      if (key === "path_hash_hex" && typeof value === "string") return [key, value.toLowerCase()];
      return [key, value];
    }));
    if (existingRows.length) {
      const existing = normalize(existingRows[0]);
      const incoming = normalize(data);
      if (stableJson(existing) === stableJson(incoming)) return { imported: false, conflict: false };
      const conflictPath = `__ledger__/${kind}/${id}`;
      const conflictHash = sha256(conflictPath);
      await pool.execute(
        `INSERT INTO fsm_migration_conflicts(path_hash,document_path,source_sha256,existing_sha256)
         VALUES (?,?,?,?) ON DUPLICATE KEY UPDATE source_sha256=VALUES(source_sha256),existing_sha256=VALUES(existing_sha256),detected_at=CURRENT_TIMESTAMP(3),resolved_at=NULL`,
        [conflictHash, conflictPath, sha256Hex(stableJson(incoming)), sha256Hex(stableJson(existing))],
      );
      return { imported: false, conflict: true };
    }
    await pool.execute(insertSql, parameters);
    return { imported: true, conflict: false };
  }

  async function commitDocuments(actorUid, mutations) {
    if (typeof actorUid !== "string" || !Array.isArray(mutations) || mutations.length < 1 || mutations.length > 200) {
      throw Object.assign(new Error("The record update batch is invalid."), { code: "invalid-argument" });
    }
    const paths = new Set();
    for (const mutation of mutations) {
      validateDocumentPath(mutation?.path);
      if (paths.has(mutation.path)) throw Object.assign(new Error("A batch may update each record only once."), { code: "invalid-argument" });
      paths.add(mutation.path);
      if (!["set", "update", "delete"].includes(mutation.operation)) throw Object.assign(new Error("Unsupported record operation."), { code: "invalid-argument" });
      if (mutation.operation !== "delete" && (!mutation.data || typeof mutation.data !== "object" || Array.isArray(mutation.data))) throw Object.assign(new Error("Record data must be an object."), { code: "invalid-argument" });
    }
    const connection = await pool.getConnection();
    try {
      await connection.beginTransaction();
      const actorProfile = await profile(actorUid, connection);
      if (!actorProfile || actorProfile.accountStatus !== "active" || actorProfile.isDeleted === true || !isAdminRole(actorProfile.role)) {
        throw Object.assign(new Error("Administrator access is required."), { code: "permission-denied" });
      }
      const actorRole = String(actorProfile.role).toLowerCase().replace(/[_\s-]/g, "");
      const actorUsername = String(actorProfile.username || "").trim().toLowerCase();
      const superAdmin = actorRole === "superadmin" && actorUsername === "echelbee";
      const canManagePrivilegedAccounts = superAdmin ||
        (actorRole === "admin" && actorUsername === "pramod");
      const results = [];
      const audit = [];
      for (const mutation of mutations) {
        const pathInfo = validateDocumentPath(mutation.path);
        const [rows] = await connection.execute(
          "SELECT document_json,revision,is_deleted FROM fsm_documents WHERE path_hash=? FOR UPDATE",
          [pathInfo.pathHash],
        );
        const current = rows.length ? (typeof rows[0].document_json === "string" ? JSON.parse(rows[0].document_json) : rows[0].document_json) : null;
        const revision = rows.length ? Number(rows[0].revision) : 0;
        const deleted = rows.length && Boolean(rows[0].is_deleted);
        if (mutation.expectedRevision != null && Number(mutation.expectedRevision) !== revision) {
          throw Object.assign(new Error("This record changed on another device. Refresh and retry."), { code: "aborted" });
        }
        if (mutation.operation === "update" && (!current || deleted)) {
          throw Object.assign(new Error("The record no longer exists."), { code: "not-found" });
        }
        if (pathInfo.collectionName === "users" && pathInfo.documentPath.split("/").length === 2) {
          if (mutation.operation === "delete") throw Object.assign(new Error("Employee accounts must be archived through the employee lifecycle action."), { code: "failed-precondition" });
          const candidate = mutation.operation === "set" && mutation.merge !== true
            ? applyFieldPatch({}, mutation.data, { merge: false })
            : applyFieldPatch(current || {}, mutation.data, { merge: true });
          if (!current && !canManagePrivilegedAccounts && (candidate.role !== "employee" || candidate.accountStatus !== "active" || candidate.isDeleted === true)) {
            throw Object.assign(new Error("Only Super Admin can create or grant privileged accounts."), { code: "permission-denied" });
          }
          const candidateUsername = String(candidate.username || "").trim().toLowerCase();
          if (candidate.role === "superadmin" && (!superAdmin || candidateUsername !== "echelbee")) {
            throw Object.assign(new Error("Only the echelbee account may be Super Admin."), { code: "permission-denied" });
          }
          if (candidateUsername === "echelbee" && (!current || String(current.username || "").trim().toLowerCase() !== "echelbee") && !superAdmin) {
            throw Object.assign(new Error("Only the echelbee Super Admin can use this username."), { code: "permission-denied" });
          }
          if (current && String(current.username || "").trim().toLowerCase() === "echelbee" && !superAdmin) {
            throw Object.assign(new Error("Only the echelbee Super Admin can change this account."), { code: "permission-denied" });
          }
          const protectedFields = [
            "role",
            "accountStatus",
            "isDeleted",
            "username",
            "webAccessEnabled",
            "isAdmin",
            "isSuperAdmin",
            "superAdmin",
            "isRoot",
            "rootAccess",
            "permissions",
            "customClaims",
          ];
          if (current && !canManagePrivilegedAccounts && protectedFields.some((field) => stableJson(current?.[field] ?? null) !== stableJson(candidate[field] ?? null))) {
            throw Object.assign(new Error("Super Admin approval is required to change account access or identity."), { code: "permission-denied" });
          }
        }
        let next = current;
        let softDelete = false;
        if (mutation.operation === "delete") {
          if (!current || deleted) throw Object.assign(new Error("The record no longer exists."), { code: "not-found" });
          next = current;
          softDelete = true;
        } else if (mutation.operation === "set") {
          next = mutation.merge === true
            ? applyFieldPatch(current || {}, mutation.data, { merge: true })
            : applyFieldPatch({}, mutation.data, { merge: false });
        } else {
          next = applyFieldPatch(current, mutation.data, { merge: true });
        }
        const saved = await putDocument(connection, mutation.path, next, { expectedRevision: revision, isDeleted: softDelete });
        results.push({ path: mutation.path, revision: saved.revision, deleted: softDelete });
        audit.push({
          auditId: `mutation_${sha256Hex(`${actorUid}:${mutation.path}:${saved.revision}:${Date.now()}`).slice(0, 40)}`,
          actorUid,
          action: softDelete ? "record_soft_delete" : `record_${mutation.operation}`,
          targetPath: mutation.path,
          before: current,
          after: next,
          reason: typeof mutation.reason === "string" ? mutation.reason.slice(0, 2000) : null,
        });
      }
      for (const record of audit) {
        await connection.execute(
          "INSERT INTO fsm_audit_events(audit_id,actor_uid,action,target_path,before_json,after_json,reason,occurred_at) VALUES (?,?,?,?,?,?,?,CURRENT_TIMESTAMP(3))",
          [record.auditId, record.actorUid, record.action, record.targetPath, record.before == null ? null : jsonValue(record.before), record.after == null ? null : jsonValue(record.after), record.reason],
        );
      }
      await connection.commit();
      return { committed: true, results };
    } catch (error) {
      await connection.rollback();
      throw error;
    } finally {
      connection.release();
    }
  }

  async function reviewLeaveRequest({ actorUid, requestId, status, reason = "", actorUsername = "" }) {
    if (typeof requestId !== "string" || !/^[A-Za-z0-9_-]{8,180}$/.test(requestId)) {
      throw Object.assign(new Error("Choose a valid leave request."), { code: "invalid-argument" });
    }
    if (!["approved", "rejected", "held", "cancelled"].includes(status)) {
      throw Object.assign(new Error("Choose a valid leave status."), { code: "invalid-argument" });
    }
    const connection = await pool.getConnection();
    try {
      await connection.beginTransaction();
      const actorProfile = await profile(actorUid, connection);
      if (!actorProfile || actorProfile.accountStatus !== "active" || actorProfile.isDeleted === true) {
        throw Object.assign(new Error("This account is unavailable."), { code: "permission-denied" });
      }
      const isAdmin = isAdminRole(actorProfile.role);
      const requestPath = `leaveRequests/${requestId}`;
      const request = await getDocument(requestPath, connection);
      if (!request) throw Object.assign(new Error("Leave request not found."), { code: "not-found" });
      const current = request.data;
      if (!isAdmin && (current.userId !== actorUid || status !== "cancelled" || !["pending", "approved"].includes(current.status))) {
        throw Object.assign(new Error("You may only cancel your own pending or approved leave."), { code: "permission-denied" });
      }
      const first = current.startDate;
      const last = current.endDate;
      if (!/^\d{4}-\d{2}-\d{2}$/.test(first || "") || !/^\d{4}-\d{2}-\d{2}$/.test(last || "") || last < first) {
        throw Object.assign(new Error("Correct the leave dates before review."), { code: "failed-precondition" });
      }
      const firstPeriod = first.slice(0, 7);
      const lastPeriod = last.slice(0, 7);
      let period = firstPeriod;
      let monthCount = 0;
      while (period <= lastPeriod) {
        if (++monthCount > 120) throw Object.assign(new Error("Leave spans an invalid date range."), { code: "failed-precondition" });
        const [year, month] = period.split("-").map(Number);
        period = new Date(Date.UTC(year, month, 1)).toISOString().slice(0, 7);
      }
      const [lockedRows] = await connection.execute(
        `SELECT document_json FROM fsm_documents
         WHERE collection_path='monthlyAttendance' AND is_deleted=0
           AND JSON_UNQUOTE(JSON_EXTRACT(document_json,'$.userId'))=?
           AND JSON_UNQUOTE(JSON_EXTRACT(document_json,'$.period')) BETWEEN ? AND ?
         FOR UPDATE`,
        [current.userId, firstPeriod, lastPeriod],
      );
      const locked = lockedRows.some((row) => {
        const value = typeof row.document_json === "string" ? JSON.parse(row.document_json) : row.document_json;
        return value?.locked === true;
      });
      if (locked) throw Object.assign(new Error("This leave affects locked attendance. Reopen the affected month before changing it; finalized payroll requires a later adjustment."), { code: "failed-precondition" });

      const now = new Date().toISOString();
      const reviewer = actorUsername || actorProfile.username || actorProfile.fullName || actorUid;
      const note = String(reason || `Leave ${status} by ${reviewer}`).slice(0, 2000);
      const next = {
        ...current,
        status,
        reviewedByUid: actorUid,
        reviewedByUsername: reviewer,
        reviewedAt: now,
        reviewerRemarks: note,
        updatedAt: now,
      };
      const saved = await putDocument(connection, requestPath, next, {
        expectedRevision: request.revision,
        ownerUid: request.ownerUid || current.userId,
      });
      const auditId = `leave_${sha256Hex(`${actorUid}:${requestId}:${saved.revision}:${Date.now()}`).slice(0, 40)}`;
      await connection.execute(
        "INSERT INTO fsm_audit_events(audit_id,actor_uid,action,target_path,before_json,after_json,reason,occurred_at) VALUES (?,?,?,?,?,?,?,CURRENT_TIMESTAMP(3))",
        [auditId, actorUid, `leave_${status}`, requestPath, jsonValue({ status: current.status }), jsonValue({ status }), note],
      );
      await connection.commit();
      return { saved: true, status, requestId };
    } catch (error) {
      await connection.rollback();
      throw error;
    } finally {
      connection.release();
    }
  }

  async function updateWorkOrder({ actorUid, workOrderId, updates, actorUsername = "" }) {
    if (typeof workOrderId !== "string" || !/^[A-Za-z0-9_-]{1,180}$/.test(workOrderId)) {
      throw Object.assign(new Error("Choose a valid work order."), { code: "invalid-argument" });
    }
    if (!updates || typeof updates !== "object" || Array.isArray(updates)) {
      throw Object.assign(new Error("The work update is invalid."), { code: "invalid-argument" });
    }
    const patch = {};
    if (updates.status !== undefined) {
      if (!["in_progress", "on_hold", "completed", "assigned", "closed"].includes(updates.status)) {
        throw Object.assign(new Error("Choose a valid work status."), { code: "invalid-argument" });
      }
      patch.status = updates.status;
    }
    if (updates.holdReason !== undefined) {
      patch.holdReason = String(updates.holdReason).trim().slice(0, 2000);
    }
    if (updates.engineerNotes !== undefined) {
      patch.engineerNotes = String(updates.engineerNotes).trim().slice(0, 4000);
    }
    if (updates.reportData !== undefined) {
      if (!updates.reportData || typeof updates.reportData !== "object" || Array.isArray(updates.reportData)) {
        throw Object.assign(new Error("The field report is invalid."), { code: "invalid-argument" });
      }
      patch.reportData = updates.reportData;
    }
    if (updates.reportPdfBase64 !== undefined) {
      const pdf = updates.reportPdfBase64;
      if (typeof pdf !== "string" || pdf.length > 900000 || !/^[A-Za-z0-9+/]+={0,2}$/.test(pdf)) {
        throw Object.assign(new Error("The report PDF is invalid or too large."), { code: "invalid-argument" });
      }
      patch.reportPdfBase64 = pdf;
    }
    const addEngineerUids = updates.addEngineerUids === undefined ? [] : updates.addEngineerUids;
    if (!Array.isArray(addEngineerUids) || addEngineerUids.length > 40 || addEngineerUids.some((uid) => typeof uid !== "string" || !/^[A-Za-z0-9_-]{1,160}$/.test(uid))) {
      throw Object.assign(new Error("The engineer assignment is invalid."), { code: "invalid-argument" });
    }
    if (updates.tatHours !== undefined) {
      const hours = Number(updates.tatHours);
      if (!Number.isInteger(hours) || hours < 1 || hours > 720) throw Object.assign(new Error("Enter a valid turnaround time."), { code: "invalid-argument" });
      patch.tatHours = hours;
    }
    if (updates.distanceFromJaipurKm !== undefined) {
      const distance = Number(updates.distanceFromJaipurKm);
      if (!Number.isFinite(distance) || distance < 0 || distance > 100000) throw Object.assign(new Error("Enter a valid distance."), { code: "invalid-argument" });
      patch.distanceFromJaipurKm = distance;
    }
    const assignmentSource = updates.assignmentSource === "auto_assignment" ? "auto_assignment" : "admin_assignment";
    if (Object.keys(patch).length === 0) {
      if (addEngineerUids.length === 0) throw Object.assign(new Error("There are no work-order changes to save."), { code: "invalid-argument" });
    }

    const connection = await pool.getConnection();
    try {
      await connection.beginTransaction();
      const actorProfile = await profile(actorUid, connection);
      if (!actorProfile || actorProfile.accountStatus !== "active" || actorProfile.isDeleted === true) {
        throw Object.assign(new Error("This account is unavailable."), { code: "permission-denied" });
      }
      const isAdmin = isAdminRole(actorProfile.role);
      if (!isAdmin && actorProfile.role !== "employee") {
        throw Object.assign(new Error("FSM access is required."), { code: "permission-denied" });
      }
      const workPath = `serviceCalls/${workOrderId}`;
      const work = await getDocument(workPath, connection);
      if (!work || work.data.isDeleted === true) {
        throw Object.assign(new Error("This work order is no longer available."), { code: "not-found" });
      }
      const current = work.data;
      const assigned = new Set([
        ...(Array.isArray(current.assignedEngineerUids) ? current.assignedEngineerUids : []),
        ...(typeof current.assignedToUid === "string" ? [current.assignedToUid] : []),
      ]);
      if (!isAdmin && !assigned.has(actorUid)) {
        throw Object.assign(new Error("This work order is not assigned to your account."), { code: "permission-denied" });
      }
      if (!isAdmin && (addEngineerUids.length > 0 || patch.tatHours !== undefined || patch.distanceFromJaipurKm !== undefined || ["assigned", "closed"].includes(patch.status))) {
        throw Object.assign(new Error("Administrator access is required for assignment, turnaround, or closure changes."), { code: "permission-denied" });
      }
      if (["closed", "cancelled", "resolved"].includes(String(current.status || "").toLowerCase())) {
        throw Object.assign(new Error("This work order has already been closed."), { code: "failed-precondition" });
      }
      const newEngineers = [...new Set(addEngineerUids)].filter((uid) => !assigned.has(uid));
      for (const uid of newEngineers) {
        const engineer = await profile(uid, connection);
        if (!engineer || engineer.role !== "employee" || engineer.accountStatus !== "active" || engineer.isDeleted === true) {
          throw Object.assign(new Error("One or more selected engineers are no longer active."), { code: "failed-precondition" });
        }
      }
      if (newEngineers.length) {
        const combined = [...assigned, ...newEngineers];
        patch.assignedEngineerUids = combined;
        patch.assignedToUid = combined[0] || "";
        patch.assignedByUid = actorUid;
        patch.assignedAt = new Date().toISOString();
        const record = {
          engineerUids: newEngineers,
          assignedByUid: actorUid,
          assignedAt: patch.assignedAt,
          source: assignmentSource,
        };
        patch.assignmentHistory = [...(Array.isArray(current.assignmentHistory) ? current.assignmentHistory : []), record];
        if (!current.status || current.status === "unassigned") patch.status = "assigned";
      }
      if (updates.requireUnassigned === true && (assigned.size > 0 || !["", "unassigned"].includes(String(current.status || "")))) {
        throw Object.assign(new Error("This work order has already been assigned."), { code: "failed-precondition" });
      }
      if (patch.tatHours !== undefined || patch.distanceFromJaipurKm !== undefined) {
        const hours = patch.tatHours ?? Number(current.tatHours);
        if (!Number.isInteger(hours) || hours < 1 || hours > 720) throw Object.assign(new Error("Set the turnaround time before saving the due date."), { code: "failed-precondition" });
        const rawCreated = current.createdAt?.value || current.createdAt;
        const created = rawCreated ? new Date(rawCreated) : new Date();
        const base = Number.isFinite(created.getTime()) ? created.getTime() : Date.now();
        patch.dueAt = new Date(base + hours * 3600000).toISOString();
        patch.tatSetByUid = actorUid;
        patch.tatSetAt = new Date().toISOString();
      }
      if (patch.status === "on_hold" && patch.holdReason && patch.holdReason.length < 3) {
        throw Object.assign(new Error("Add a short remark before placing the work on hold."), { code: "invalid-argument" });
      }
      if (patch.status === "completed") {
        if (!patch.reportData || !patch.reportPdfBase64) {
          throw Object.assign(new Error("Submit the completed report and PDF before closing this visit."), { code: "failed-precondition" });
        }
        const report = patch.reportData;
        if (!report.customerName && !current.customerName) {
          throw Object.assign(new Error("A customer name is required in the completed report."), { code: "failed-precondition" });
        }
      }
      if (patch.status === "closed" && (!current.reportPdfBase64 || !current.reportData)) {
        throw Object.assign(new Error("This work order cannot be closed until its engineer submits the report PDF."), { code: "failed-precondition" });
      }
      const now = new Date().toISOString();
      const username = actorUsername || actorProfile.username || actorProfile.fullName || actorUid;
      const next = {
        ...current,
        ...patch,
        updatedAt: now,
        statusUpdatedAt: now,
        statusUpdatedByUid: actorUid,
        updatedByUid: actorUid,
        ...(patch.status === "in_progress" && !current.startedAt ? { startedAt: now } : {}),
        ...(patch.status === "completed" ? {
          completedAt: now,
          reportSubmittedAt: now,
          reportSubmittedByUid: actorUid,
          engineerName: actorProfile.fullName || username,
          engineerUsername: actorProfile.username || username,
        } : {}),
      };
      const machineId = typeof current.machineId === "string" ? current.machineId : "";
      if (newEngineers.length && machineId) {
        const machinePath = `machines/${machineId}`;
        const machine = await getDocument(machinePath, connection);
        if (machine && machine.data.isDeleted !== true) {
          const readers = [...new Set([
            ...(Array.isArray(machine.data.historyReaderUids) ? machine.data.historyReaderUids : []),
            ...newEngineers,
          ])];
          await putDocument(connection, machinePath, { ...machine.data, historyReaderUids: readers, updatedAt: now }, {
            expectedRevision: machine.revision,
            ownerUid: machine.ownerUid,
          });
        }
      }
      if (patch.status === "completed" && machineId) {
        const machinePath = `machines/${machineId}`;
        const machine = await getDocument(machinePath, connection);
        if (machine && machine.data.isDeleted !== true) {
          const report = patch.reportData;
          const values = report.templateValues && typeof report.templateValues === "object" ? report.templateValues : {};
          const replacementParts = [];
          for (let index = 1; index <= 11; index++) {
            const prefix = `SparePart${index}`;
            const description = values[`${prefix}Description`];
            const quantity = Number(values[`${prefix}QuantityUsed`]);
            if (description && quantity > 0) {
              replacementParts.push({
                description: String(description).slice(0, 240),
                partNumber: String(values[`${prefix}PartNumber`] || "").slice(0, 120),
                serialNumber: String(values[`${prefix}SerialNumber`] || "").slice(0, 120),
                quantityUsed: quantity,
              });
            }
          }
          const meterReadings = Object.fromEntries(
            Object.entries(values).filter(([key]) => key.startsWith("Meter")),
          );
          const history = {
            workOrderId,
            serviceCallNumber: current.serviceCallNumber || current.callNumber || "",
            type: current.workType || "service",
            workType: current.workType || "service",
            status: "completed",
            reportData: report,
            engineerUid: actorUid,
            engineerName: actorProfile.fullName || username,
            engineerUsername: actorProfile.username || username,
            replacementParts,
            parts: Array.isArray(report.parts) ? report.parts : replacementParts,
            meterReadings,
            remarks: report.workPerformed || report.engineerRemarks || current.scope || "",
            performedAt: now,
            completedAt: now,
            createdAt: now,
          };
          const readers = [...new Set([
            ...(Array.isArray(machine.data.historyReaderUids) ? machine.data.historyReaderUids : []),
            ...assigned,
          ])];
          await putDocument(connection, `${machinePath}/serviceHistory/${workOrderId}`, history, { ownerUid: actorUid });
          const timelineId = `work_${workOrderId}_${sha256Hex(stableJson(report)).slice(0, 12)}`;
          await putDocument(connection, `${machinePath}/timeline/${timelineId}`, {
            ...history,
            type: current.workType === "installation" ? "installation_completed" : "service_completed",
            source: "serviceCalls",
            actorUid,
            actorUsername: username,
          }, { ownerUid: actorUid });
          await putDocument(connection, machinePath, {
            ...machine.data,
            historyReaderUids: readers,
            lastServiceAt: now,
            updatedAt: now,
          }, { expectedRevision: machine.revision, ownerUid: machine.ownerUid });
          next.machineHistoryIndexed = true;
        }
      }
      const saved = await putDocument(connection, workPath, next, {
        expectedRevision: work.revision,
        ownerUid: work.ownerUid || ownerOf(workPath, next),
      });
      const auditId = `work_${sha256Hex(`${actorUid}:${workOrderId}:${saved.revision}:${Date.now()}`).slice(0, 40)}`;
      await connection.execute(
        "INSERT INTO fsm_audit_events(audit_id,actor_uid,action,target_path,before_json,after_json,reason,occurred_at) VALUES (?,?,?,?,?,?,?,CURRENT_TIMESTAMP(3))",
        [auditId, actorUid, `work_order_${patch.status || "updated"}`, workPath, jsonValue({ status: current.status }), jsonValue({ status: next.status }), null],
      );
      await connection.commit();
      return { saved: true, workOrderId, status: next.status, workOrder: next, addedCount: newEngineers.length };
    } catch (error) {
      await connection.rollback();
      throw error;
    } finally {
      connection.release();
    }
  }

  async function importSnapshotDocument(documentPath, data, sourceHash, isDeleted = false) {
    const pathInfo = validateDocumentPath(documentPath);
    if (!data || typeof data !== "object" || Array.isArray(data)) throw new TypeError("Snapshot document data must be an object.");
    const payload = jsonValue(data);
    const digest = sha256Hex(payload);
    if (sourceHash && sourceHash !== digest) throw new Error(`Snapshot hash does not match ${documentPath}.`);
    const connection = await pool.getConnection();
    try {
      await connection.beginTransaction();
      const [rows] = await connection.execute(
        "SELECT payload_sha256,is_deleted FROM fsm_documents WHERE path_hash=? FOR UPDATE",
        [pathInfo.pathHash],
      );
      if (rows.length && (rows[0].payload_sha256 !== digest || Boolean(rows[0].is_deleted) !== Boolean(isDeleted))) {
        await connection.execute(
          `INSERT INTO fsm_migration_conflicts(path_hash,document_path,source_sha256,existing_sha256)
           VALUES (?,?,?,?) ON DUPLICATE KEY UPDATE source_sha256=VALUES(source_sha256),existing_sha256=VALUES(existing_sha256),detected_at=CURRENT_TIMESTAMP(3),resolved_at=NULL`,
          [pathInfo.pathHash, documentPath, digest, rows[0].payload_sha256],
        );
        await connection.commit();
        return { imported: false, conflict: true };
      }
      if (rows.length) {
        await connection.commit();
        return { imported: false, conflict: false };
      }
      await putDocument(connection, documentPath, data, { ownerUid: ownerOf(documentPath, data), isDeleted });
      await connection.commit();
      return { imported: !rows.length, conflict: false };
    } catch (error) {
      await connection.rollback();
      throw error;
    } finally {
      connection.release();
    }
  }

  async function appendSyncEvent({ eventId, actorUid, eventType, occurredAt, payload }) {
    if (!/^[A-Za-z0-9_-]{8,180}$/.test(eventId || "")) throw new TypeError("Invalid event identifier.");
    const connection = await pool.getConnection();
    try {
      await connection.beginTransaction();
      const actorProfile = await profile(actorUid, connection);
      if (!actorProfile || actorProfile.accountStatus !== "active" || actorProfile.isDeleted === true) {
        throw Object.assign(new Error("This account is unavailable."), { code: "permission-denied" });
      }
      const employee = actorProfile.role === "employee";
      const administrator = isAdminRole(actorProfile.role);
      if (!employee && !administrator) throw Object.assign(new Error("FSM access is required."), { code: "permission-denied" });
      const allowed = new Set(["location_capture", "attendance_check_in", "attendance_check_out", "leave_request"]);
      if (!allowed.has(eventType)) throw Object.assign(new Error("Unsupported offline event."), { code: "invalid-argument" });
      if (employee && eventType.startsWith("attendance_") && payload?.userId && payload.userId !== actorUid) {
        throw Object.assign(new Error("You may only submit your own attendance."), { code: "permission-denied" });
      }
      const eventPayload = { ...(payload || {}), userId: actorUid, clientEventId: eventId, clientCreatedAt: occurredAt || null };
      const [insert] = await connection.execute(
        "INSERT IGNORE INTO fsm_sync_events(event_id,actor_uid,event_type,client_created_at,payload_json) VALUES (?,?,?,?,?)",
        [eventId, actorUid, eventType, mysqlDate(occurredAt), jsonValue(eventPayload)],
      );
      if (insert.affectedRows === 0) {
        const [priorRows] = await connection.execute(
          "SELECT actor_uid,event_type,payload_json FROM fsm_sync_events WHERE event_id=? FOR UPDATE",
          [eventId],
        );
        const prior = priorRows[0];
        let priorPayload = prior?.payload_json;
        if (typeof priorPayload === "string") {
          try { priorPayload = JSON.parse(priorPayload); } catch { priorPayload = null; }
        }
        if (!prior || prior.actor_uid !== actorUid) {
          throw Object.assign(new Error("This event identifier belongs to another account."), { code: "permission-denied" });
        }
        if (prior.event_type !== eventType || stableJson(priorPayload) !== stableJson(eventPayload)) {
          throw Object.assign(new Error("This event identifier was already used for a different change."), { code: "already-exists" });
        }
        await connection.commit();
        return { accepted: true, duplicate: true, eventId };
      }
      const receivedAt = new Date().toISOString();
      let documentPath;
      if (eventType === "location_capture") {
        const coords = locationColumns(eventPayload);
        if (!coords) throw Object.assign(new Error("Location coordinates are invalid."), { code: "invalid-argument" });
        const workDate = /^\d{4}-\d{2}-\d{2}$/.test(eventPayload.workDate || "") ? eventPayload.workDate : null;
        documentPath = `locations/${eventId}`;
        const record = { ...eventPayload, eventId, source: eventPayload.source || "automatic", fetchStatus: "success", receivedAt, serverSyncedAt: receivedAt, syncStatus: "synced" };
        await putDocument(connection, documentPath, record, { ownerUid: actorUid });
        const currentPath = `currentLocations/${actorUid}`;
        const current = await getDocument(currentPath, connection);
        const nextCapture = timestampMillis(record.capturedAt || occurredAt);
        const currentCapture = timestampMillis(current?.data?.capturedAt);
        if (!current || (nextCapture !== null && (currentCapture === null || nextCapture >= currentCapture))) {
          await putDocument(connection, currentPath, {
            ...record,
            createdAt: current?.data?.createdAt || receivedAt,
            updatedAt: receivedAt,
          }, { ownerUid: actorUid });
        }
      } else if (eventType.startsWith("attendance_")) {
        const workDate = eventPayload.workDate;
        if (!/^\d{4}-\d{2}-\d{2}$/.test(workDate || "")) throw Object.assign(new Error("Attendance date is invalid."), { code: "invalid-argument" });
        const direction = eventType.endsWith("check_in") ? "in" : "out";
        documentPath = `attendance/${actorUid}_${workDate}_${direction}`;
        const existing = await getDocument(documentPath, connection);
        if (existing && existing.data.clientEventId !== eventId && existing.data.voided !== true) {
          throw Object.assign(new Error("Attendance already exists for this date; request an admin correction."), { code: "already-exists" });
        }
        if (existing?.data?.voided === true) {
          const archivePath = `attendanceArchives/${actorUid}_${workDate}_${direction}`;
          const archive = await getDocument(archivePath, connection);
          const prior = existing.data;
          const latestArchive = {
            punch: prior,
            archivedAt: receivedAt,
            archivedByUid: actorUid,
            clearRequestId: prior.voidRequestId || "legacy_clear",
          };
          await putDocument(connection, archivePath, {
            userId: actorUid,
            workDate,
            eventType: prior.eventType || (direction === "in" ? "checkIn" : "checkOut"),
            latest: latestArchive,
            history: [
              ...(Array.isArray(archive?.data?.history) ? archive.data.history : []),
              ...(archive?.data?.latest ? [archive.data.latest] : []),
            ],
          }, { ownerUid: actorUid });
        }
        const record = {
          ...eventPayload,
          userId: actorUid,
          workDate,
          eventType: direction === "in" ? "checkIn" : "checkOut",
          networkStatus: eventPayload.networkStatus || "online",
          eventAt: eventPayload.networkStatus === "offline"
            ? (eventPayload.capturedAt || occurredAt || receivedAt)
            : receivedAt,
          capturedAt: eventPayload.capturedAt || occurredAt || receivedAt,
          createdAt: receivedAt,
          serverReceivedAt: receivedAt,
          clientEventId: eventId,
        };
        await putDocument(connection, documentPath, record, { ownerUid: actorUid });
      } else {
        if (employee && eventPayload.userId !== actorUid) throw Object.assign(new Error("You may only request your own leave."), { code: "permission-denied" });
        const startDate = eventPayload.startDate;
        const endDate = eventPayload.endDate;
        if (!/^\d{4}-\d{2}-\d{2}$/.test(startDate || "") || !/^\d{4}-\d{2}-\d{2}$/.test(endDate || "") || endDate < startDate) {
          throw Object.assign(new Error("Choose a valid leave date range."), { code: "invalid-argument" });
        }
        if (!eventPayload.leaveType || String(eventPayload.leaveType).length > 100 || !["full", "first_half", "second_half"].includes(eventPayload.leavePortion || "full")) {
          throw Object.assign(new Error("Choose a valid leave type and duration."), { code: "invalid-argument" });
        }
        if (String(eventPayload.reason || "").length > 2000) {
          throw Object.assign(new Error("Leave reason is too long."), { code: "invalid-argument" });
        }
        documentPath = `leaveRequests/${eventId}`;
        const record = {
          ...eventPayload,
          userId: actorUid,
          employeeName: actorProfile.fullName || actorProfile.username || "",
          employeeId: actorProfile.employeeId || "",
          status: "pending",
          createdAt: receivedAt,
          updatedAt: receivedAt,
        };
        await putDocument(connection, documentPath, record, { ownerUid: actorUid });
      }
      await connection.execute("UPDATE fsm_sync_events SET result_path=? WHERE event_id=?", [documentPath, eventId]);
      await connection.commit();
      return { accepted: true, duplicate: false, eventId, path: documentPath, serverReceivedAt: receivedAt };
    } catch (error) {
      await connection.rollback();
      throw error;
    } finally {
      connection.release();
    }
  }

  async function status() {
    if (!initialized) return { configured: true, ready: false, lastError: "not-initialized" };
    try {
      await pool.execute("SELECT 1");
      return { configured: true, ready: true };
    } catch {
      return { configured: true, ready: false, lastError: "database-unavailable" };
    }
  }

  return {
    initialize, profile, getDocument, putDocument, mirrorFirestoreDocument, listDocuments, hasReader,
    listSnapshotBatch, listLedgerSnapshotBatch, importSnapshotDocument, importLedgerSnapshotRecord,
    importAuthCredentials, authCredentialByUsername, authCredentialCount, recordAuthFailure, recordAuthSuccess,
    createAuthSession, authSessionByTokenHash, revokeAuthSession, revokeAuthSessionsForUser, invalidateAuthCredential,
    commitDocuments, reviewLeaveRequest, updateWorkOrder, appendSyncEvent, status, close: () => pool.end(),
  };
}

module.exports = { createMysqlStore, validateDocumentPath, validateFieldPath, ownerOf, readerUids, sha256Hex };
