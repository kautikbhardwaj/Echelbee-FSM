"use strict";
const { createHmac } = require('node:crypto');
const { getMessaging } = require('firebase-admin/messaging');
function createWorkflowNotifications(c) {
  const actions = {};
  actions.registerNotificationDevice = async ({ auth, data }) => {
    const who = await c.actor(auth);
    if (typeof data.token !== 'string' || data.token.length < 50 || data.token.length > 4096) c.fail('invalid-argument', 'Invalid notification registration.');
    await c.db.doc('notificationDevices/' + c.digest([who.uid, data.token])).set({ userId: who.uid, token: data.token, platform: data.platform === 'web' ? 'web' : 'android', updatedAt: c.stamp(), active: true }, { merge: true });
    return { registered: true };
  };
  actions.acknowledgeNotification = async ({ auth, data }) => {
    const who = await c.actor(auth), ref = c.db.doc('notifications/' + c.id(data.id));
    await c.db.runTransaction(async tx => {
      const row = await tx.get(ref); if (!row.exists || (row.get('userId') !== who.uid && who.role !== 'admin')) c.fail('permission-denied', 'Notification unavailable.');
      tx.update(ref, { acknowledgedAt: c.stamp(), acknowledgedByUsername: who.username, read: true, readAt: c.stamp(), status: data.resolved === true && who.role === 'admin' ? 'resolved' : 'acknowledged', ...(data.resolved === true && who.role === 'admin' ? { resolvedAt: c.stamp(), resolution: c.reason(data.reason) } : {}) });
    });
    return { saved: true };
  };
  actions.retryWorkflowNotification = async ({auth,data})=>{
    const who=await c.actor(auth,{administrator:true}),why=c.reason(data.reason),id=c.id(data.id),ref=c.db.doc('notifications/'+id);
    const job=c.db.doc('backendTasks/'+c.digest('deliverWorkflowNotification'+JSON.stringify({id})));
    await c.db.runTransaction(async tx=>{const row=await tx.get(ref);if(!row.exists)c.fail('not-found','Notification not found.');if(row.get('deliveryStatus')==='sent')c.fail('failed-precondition','This notification was already accepted.');tx.set(job,{handler:'deliverWorkflowNotification',data:{id},state:'pending',notBefore:c.stamp(),attempts:0,createdAt:c.stamp()},{merge:true});tx.update(ref,{deliveryStatus:'pending',retryRequestedAt:c.stamp(),retryRequestedByUsername:who.username});c.audit(tx,who,'notification_retry_requested',ref.path,{deliveryStatus:row.get('deliveryStatus')},{deliveryStatus:'pending'},why);});return {queued:true};
  };
  async function deliver({ data: { id } }) {
    const ref = c.db.doc('notifications/' + id), doc = await ref.get(), row = doc.data();
    if (!row || row.deliveryStatus === 'sent' || row.deliveryStatus === 'suppressed' || row.status === 'resolved') return;
    if (row.emailTo && !row.emailSentAt) {
      const payload = JSON.stringify({ notificationId: id, to: row.emailTo,machineSerialNumber:row.payload?.machineSerialNumber||null, title: row.title, message: row.message, employeeName: row.employeeName, username: row.employeeUsername, employeeId: row.employeeId, department: row.department, designation: row.designation, severity: row.severity, category: row.category, occurredAt: new Date(c.millis(row.createdAt)).toISOString(), link: 'https://echelbee.in/fsm-portal/?notification=' + encodeURIComponent(id) });
      const when = String(Math.floor(Date.now() / 1000)), signature = createHmac('sha256', c.config.mailSecret).update(when + '.' + payload).digest('hex');
      const response = await fetch(c.config.mailEndpoint.replace(/support-alert\.php$/, 'notification-mail.php'), { method: 'POST', redirect: 'error', headers: { 'Content-Type': 'application/json', 'X-FSM-Time': when, 'X-FSM-Signature': signature }, body: payload, signal: AbortSignal.timeout(25000) });
      if (!response.ok || (await response.json()).sent !== true) throw Error('Notification mail was not accepted');
      await ref.update({ emailSentAt: c.stamp(), emailStatus: 'sent' });
    }
    if (!row.pushSentAt) {
      const devices = await c.db.collection('notificationDevices').where('userId', '==', row.userId).get();
      const tokens = devices.docs.filter(d => d.get('active')).map(d => d.get('token'));
      const isolated = c.config.testMode === true && process.env.FIRESTORE_EMULATOR_HOST === '127.0.0.1:8080';
      if (tokens.length && !isolated) {
        const results = await getMessaging().sendEachForMulticast({ tokens: tokens.slice(0, 500), notification: { title: row.title, body: row.message.slice(0, 1000) }, data: { notificationId: id, category: row.category, action: JSON.stringify(row.action || {}) }, android: { priority: 'high', notification: { channelId: 'fsm_work_updates', tag: id } } });
        for (const [i, response] of results.responses.entries()) {
          if (['messaging/registration-token-not-registered', 'messaging/invalid-registration-token'].includes(response.error?.code)) await devices.docs.find(d => d.get('token') === tokens[i])?.ref.update({ active: false });
          else if (response.error) throw response.error;
        }
      }
      await ref.update({ pushSentAt: c.stamp(), pushStatus: isolated ? 'disabled_in_isolated_test' : tokens.length ? 'sent' : 'no_registered_device' });
    }
    await ref.update({ deliveryStatus: 'sent', deliveredAt: c.stamp() });
  }
  return { actions, deliver };
}
module.exports = { createWorkflowNotifications };
