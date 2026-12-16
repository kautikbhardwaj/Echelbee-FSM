"use strict";

function encodeFirestoreValue(value) {
  if (value instanceof Date) {
    return { __fsmFirestoreType: "timestamp", value: value.toISOString() };
  }
  if (value && typeof value.toDate === "function" && Number.isInteger(value.seconds) && Number.isInteger(value.nanoseconds)) {
    return { __fsmFirestoreType: "timestamp", value: value.toDate().toISOString() };
  }
  if (value && value.constructor?.name === "GeoPoint" && Number.isFinite(value.latitude) && Number.isFinite(value.longitude)) {
    return { __fsmFirestoreType: "geoPoint", latitude: value.latitude, longitude: value.longitude };
  }
  if (value && typeof value.path === "string" && value.firestore) {
    return { __fsmFirestoreType: "reference", path: value.path };
  }
  if (Buffer.isBuffer(value) || value instanceof Uint8Array) {
    return { __fsmFirestoreType: "bytes", base64: Buffer.from(value).toString("base64") };
  }
  if (Array.isArray(value)) return value.map(encodeFirestoreValue);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, encodeFirestoreValue(item)]));
  }
  return value === undefined ? null : value;
}

module.exports = { encodeFirestoreValue };
