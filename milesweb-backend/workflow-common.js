"use strict";
const { FieldValue, Timestamp } = require('firebase-admin/firestore');
const { ApiError } = require('./sessions');
const domain = require('./workflow-domain');
function createWorkflowContext({ db, authApi, config = {} }) {
  const stamp = () => FieldValue.serverTimestamp();
  const fail = (code, message) => { throw new ApiError(code, message); };
  const id = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,180}$/.test(value) ? value : fail('invalid-argument', 'Invalid record reference.');
  const reason = value => domain.text(value).length >= 3 && domain.text(value).length <= 2000 ? domain.text(value) : fail('invalid-argument', 'Enter an explanation of at least three characters.');
  async function actor(auth, { administrator = false, allowExitGrace = false } = {}) {
    if (!auth?.uid) fail('unauthenticated', 'Sign in again.');
    const row = await db.doc('users/' + auth.uid).get();
    const data = row.data() || {};
    if (data.accountStatus !== 'active' || data.isDeleted) fail('permission-denied', 'This account is unavailable.');
    if (!['admin','employee'].includes(data.role)) fail('permission-denied', 'This account does not have FSM access.');
    if (administrator && data.role !== 'admin') fail('permission-denied', 'Administrator access is required.');
    if (data.role === 'employee') {
      const exit = domain.millis(data.exitDateAt), deadline = Math.min(domain.millis(data.exitAccessUntil) || 0, exit + 4 * 86400000);
      if (Number.isFinite(exit) && Date.now() >= exit && (!allowExitGrace || Date.now() >= deadline)) fail('permission-denied', 'Employee access has ended.');
      if (auth.milesIdentity) {
        if (auth.milesIdentity.platform !== 'android') fail('permission-denied', 'Employee access is available in the mobile app only.');
      } else {
        const isWeb = !!auth.token?.fsmWebSession;
        const session = await db.doc((isWeb ? 'employeeWebSessions/' : 'activeEmployeeSessions/') + auth.uid).get();
        if (session.get('status') !== 'active' || session.get('sessionId') !== (isWeb ? auth.token.fsmWebSession : auth.token?.fsmSession) || (isWeb && data.webAccessEnabled !== true)) fail('permission-denied', 'The device session is no longer active.');
      }
    }
    return { ...data, uid: auth.uid, username: data.username || '', ref: row.ref };
  }
  const own = (person, uid) => { if (person.role !== 'admin' && person.uid !== uid) fail('permission-denied', 'You may only access your own records.'); };
  function audit(tx, who, action, target, before = null, after = null, why = '', period = null) {
    const ref = db.collection('auditLogs').doc();
    tx.create(ref, { action, performedByUid: who.uid, administratorUsername: who.username, targetRecord: target, previousValue: before, updatedValue: after, reason: why, period, createdAt: stamp(), outcome: 'success' });
  }
  async function notification({ recipientUid, category, title, message, eventId, severity = 'information', employee, action = null, emailTo = null, payload = {} }, tx = null) {
    const key = domain.digest([recipientUid, category, eventId]);
    const ref = db.doc('notifications/' + key);
    const value = { userId: recipientUid, recipientUid, category, title: domain.text(title).slice(0, 160), message: domain.text(message).slice(0, 3000), severity, employeeUsername: employee?.username || '', employeeName: employee?.fullName || '', employeeId: employee?.employeeId || '', department: employee?.department || '', designation: employee?.designation || '', action, emailTo: emailTo?.endsWith('@users.echelbee.invalid') ? null : emailTo, payload, read: false, status: 'unread', deliveryStatus: 'pending', createdAt: stamp() };
    if (tx) tx.set(ref, value, { merge: true });
    else await db.runTransaction(async t => { if (!(await t.get(ref)).exists) t.create(ref, value); });
    return ref.id;
  }
  async function employeeAndAdminNotification(employee, category, title, message, eventId, payload = {}, critical = false) {
    await notification({ recipientUid: employee.uid, employee, category, title, message, eventId, payload, emailTo: employee.email || null, action: { kind: 'attendance', userId: employee.uid, period: payload.period || null } });
    if (critical) {
      const admins = await db.collection('users').where('role', '==', 'admin').where('accountStatus', '==', 'active').get();
      for (const [i,doc] of admins.docs.filter(d=>!d.get('isDeleted')).entries()) await notification({ recipientUid: doc.id, employee, category, title, message, eventId, severity: 'warning', emailTo: i===0?'support@echelbee.in':null, payload, action: { kind: 'attendance_approval', userId: employee.uid, period: payload.period || null } });
    }
  }
  async function getByUser(collection, uid) { const query = await db.collection(collection).where('userId', '==', uid).get(); return query.docs.map(doc => ({ id: doc.id, ...doc.data() })); }
  function wire(value) {
    if (value instanceof Timestamp) return value.toDate().toISOString();
    if (Array.isArray(value)) return value.map(wire);
    if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).filter(([, v]) => v !== undefined && typeof v !== 'function').map(([key, v]) => [key, wire(v)]));
    return value;
  }
  return { db, authApi, config, stamp, fail, id, reason, actor, own, audit, notification, employeeAndAdminNotification, getByUser, wire, ...domain };
}
module.exports = { createWorkflowContext };
