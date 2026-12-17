"use strict";

const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const { createRequire } = require("node:module");

const root = path.resolve(process.env.FSM_APP_ROOT || path.resolve(__dirname, ".."));
const sdk = createRequire(path.join(root, "milesweb-backend", "package.json"));
const { initializeApp, cert } = sdk("firebase-admin/app");
const { getFirestore, FieldPath, Timestamp, GeoPoint } = sdk("firebase-admin/firestore");

function digest(value) {
  return crypto.createHash("sha256").update(value).digest("hex");
}

async function mapWithConcurrency(items, limit, mapper) {
  const results = new Array(items.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (next < items.length) {
      const index = next++;
      results[index] = await mapper(items[index], index);
    }
  }));
  return results;
}

function encode(value) {
  if (value instanceof Timestamp || (value && typeof value.toDate === "function" && Number.isInteger(value.seconds))) {
    return { __fsmFirestoreType: "timestamp", value: value.toDate().toISOString() };
  }
  if (value instanceof GeoPoint) return { __fsmFirestoreType: "geoPoint", latitude: value.latitude, longitude: value.longitude };
  if (value?.path && value?.firestore) return { __fsmFirestoreType: "reference", path: value.path };
  if (Buffer.isBuffer(value)) return { __fsmFirestoreType: "bytes", base64: value.toString("base64") };
  if (Array.isArray(value)) return value.map(encode);
  if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, encode(item)]));
  return value === undefined ? null : value;
}

function requiredPath(value, label) {
  if (!value || !path.isAbsolute(value)) throw new Error(`${label} must be an absolute path.`);
  return path.resolve(value);
}

function inside(parent, target) {
  const relative = path.relative(parent, target);
  return relative === "" || (!relative.startsWith("..") && !path.isAbsolute(relative));
}

function isPublicTree(target) {
  return [path.join(root, "public_html"), path.join(root, "website", "site")].some((directory) => inside(directory, target));
}

async function main() {
  const privateDir = process.env.FSM_PRIVATE_DIR;
  const credentialPath = process.env.GOOGLE_APPLICATION_CREDENTIALS || (privateDir && path.join(privateDir, "service-account.json"));
  const encryptionKey = Buffer.from(process.env.FSM_MIGRATION_ENCRYPTION_KEY || "", "base64");
  const outputPath = requiredPath(process.env.FSM_MIGRATION_OUTPUT, "FSM_MIGRATION_OUTPUT");
  if (!privateDir || !path.isAbsolute(privateDir) || !credentialPath || encryptionKey.length !== 32) throw new Error("Set an absolute FSM_PRIVATE_DIR, the project service-account file, and a base64 32-byte FSM_MIGRATION_ENCRYPTION_KEY.");
  const resolvedPrivate = path.resolve(privateDir);
  const resolvedCredential = path.resolve(credentialPath);
  if (!inside(resolvedPrivate, outputPath) || !inside(resolvedPrivate, resolvedCredential) || isPublicTree(outputPath)) {
    throw new Error("The encrypted snapshot and service key must stay inside the private directory, outside the website root.");
  }
  const requestedRoots = process.env.FSM_MIGRATION_COLLECTIONS
    ? [...new Set(process.env.FSM_MIGRATION_COLLECTIONS.split(",").map((name) => name.trim()).filter(Boolean))]
    : null;
  const includeSubcollections = requestedRoots === null || process.env.FSM_MIGRATION_INCLUDE_SUBCOLLECTIONS === "1";
  if (requestedRoots && (!requestedRoots.length || requestedRoots.some((name) => !/^[A-Za-z0-9_-]{1,120}$/.test(name)))) {
    throw new Error("FSM_MIGRATION_COLLECTIONS must be a comma-separated list of valid top-level collection names.");
  }
  const credentials = JSON.parse(fs.readFileSync(credentialPath, "utf8"));
  if (credentials.project_id !== "ech-el-bee-fsm") throw new Error("Firebase project mismatch.");
  const partialPath = outputPath + ".partial";
  const manifestPath = outputPath + ".manifest.json";
  const manifestPartialPath = manifestPath + ".partial";
  if ([outputPath, partialPath, manifestPath, manifestPartialPath].some((file) => fs.existsSync(file))) {
    throw new Error("Snapshot output already exists. Choose a fresh private filename.");
  }
  initializeApp({ credential: cert(credentials), projectId: credentials.project_id });
  const db = getFirestore();
  const output = fs.createWriteStream(partialPath, { flags: "wx", mode: 0o600 });
  const wholeHash = crypto.createHash("sha256");
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", encryptionKey, iv);
  cipher.on("data", (chunk) => wholeHash.update(chunk));
  cipher.pipe(output);
  const outputFinished = new Promise((resolve, reject) => {
    output.once("finish", resolve);
    output.once("error", reject);
    cipher.once("error", reject);
  });
  let count = 0;
  let userProfileCount = 0;
  let redactedSensitiveFields = 0;
  let snapshotRenamed = false;
  const writeLine = async (line) => {
    const bytes = Buffer.from(line + "\n", "utf8");
    if (!cipher.write(bytes)) await new Promise((resolve, reject) => {
      cipher.once("drain", resolve);
      cipher.once("error", reject);
    });
    count += 1;
  };

  const sensitiveAccountFields = new Set([
    "password", "passwordhash", "pin", "pinhash", "temporarypassword",
    "credential", "credentials", "biometricsecret", "sessiontoken",
    "refreshtoken", "idtoken",
  ]);
  function sanitizeProfile(value) {
    if (Array.isArray(value)) return value.map(sanitizeProfile);
    if (!value || typeof value !== "object") return value;
    if (value instanceof Date || Buffer.isBuffer(value) || typeof value.toDate === "function" || (value.path && value.firestore) || (typeof value.latitude === "number" && typeof value.longitude === "number")) return value;
    const cleaned = {};
    for (const [key, item] of Object.entries(value)) {
      if (sensitiveAccountFields.has(key.toLowerCase().replace(/[^a-z0-9]/g, ""))) {
        redactedSensitiveFields += 1;
        continue;
      }
      cleaned[key] = sanitizeProfile(item);
    }
    return cleaned;
  }

  async function exportCollection(collection, { includeSubcollections = true } = {}) {
    let cursor = null;
    while (true) {
      let query = collection.orderBy(FieldPath.documentId()).limit(250);
      if (cursor) query = query.startAfter(cursor);
      const snapshot = await query.get();
      if (snapshot.empty) break;
      const nestedCollections = includeSubcollections
        ? await mapWithConcurrency(snapshot.docs, 16, (document) => document.ref.listCollections())
        : null;
      for (let documentIndex = 0; documentIndex < snapshot.docs.length; documentIndex += 1) {
        const document = snapshot.docs[documentIndex];
        if (collection.id === "users") userProfileCount += 1;
        const raw = document.data();
        const documentData = encode(collection.id === "users" ? sanitizeProfile(raw) : raw);
        const canonical = JSON.stringify(documentData);
        await writeLine(JSON.stringify({ path: document.ref.path, data: documentData, sha256: digest(canonical) }));
        if (includeSubcollections) {
          for (const child of nestedCollections[documentIndex]) await exportCollection(child);
        }
      }
      cursor = snapshot.docs.at(-1);
      if (snapshot.size < 250) break;
    }
  }

  try {
    const roots = await db.listCollections();
    const selectedRoots = requestedRoots
      ? requestedRoots.map((name) => db.collection(name))
      : roots;
    if (requestedRoots) {
      const found = new Set(roots.map((collection) => collection.id));
      // A requested but absent index collection is an empty collection; users is mandatory.
      if (requestedRoots.includes("users") && !found.has("users")) throw new Error("The required users collection is missing; refusing to create an empty account snapshot.");
    }
    for (const collection of selectedRoots) {
      await exportCollection(collection, { includeSubcollections });
    }
    if (requestedRoots?.includes("users") && userProfileCount === 0) throw new Error("No account profiles were exported; refusing to create an empty account snapshot.");
    cipher.end();
    await outputFinished;
    const snapshotSha256 = wholeHash.digest("hex");
    const authTag = cipher.getAuthTag().toString("hex");
    fs.renameSync(partialPath, outputPath);
    snapshotRenamed = true;
    fs.writeFileSync(manifestPartialPath, JSON.stringify({
      projectId: "ech-el-bee-fsm",
      createdAt: new Date().toISOString(),
      documentCount: count,
      userProfileCount,
      snapshotSha256,
      collections: selectedRoots.map((collection) => collection.id),
      includesSubcollections: includeSubcollections,
      redactedSensitiveFields,
      encryption: { algorithm: "aes-256-gcm", iv: iv.toString("hex"), authTag },
      complete: true,
      encoding: "Encrypted JSONL UTF-8; Firestore special values use explicit __fsmFirestoreType markers",
    }, null, 2) + "\n", { flag: "wx", mode: 0o600 });
    fs.renameSync(manifestPartialPath, manifestPath);
    console.log(JSON.stringify({ complete: true, documentCount: count, userProfileCount, collections: selectedRoots.map((collection) => collection.id), includesSubcollections: includeSubcollections, redactedSensitiveFields, snapshotSha256, outputPath }));
  } catch (error) {
    cipher.destroy();
    output.destroy();
    try { fs.unlinkSync(partialPath); } catch {}
    try { fs.unlinkSync(manifestPartialPath); } catch {}
    if (snapshotRenamed) try { fs.unlinkSync(outputPath); } catch {}
    throw error;
  } finally {
    await db.terminate();
  }
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
