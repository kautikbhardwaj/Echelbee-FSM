"use strict";
const { randomBytes } = require('node:crypto');
const { Timestamp } = require('firebase-admin/firestore');
function createAttendanceWorkflows(c) {
  const { db, stamp, fail, actor, id, reason, audit, digest, millis, monthDays, monthKey, dayKey, classifyPunches, policyForDate, attendancePolicy, getByUser, notification, wire } = c;
  const actions = {};
  async function target(auth, userId, administrator = true) {
    const who = await actor(auth, { administrator });
    const uid = id(userId || who.uid);
    c.own(who, uid);
    const doc = await db.doc('users/' + uid).get();
    if (!doc.exists || doc.get('role') !== 'employee' || doc.get('isDeleted')) fail('not-found', 'Employee not available.');
    return { who, employee: { ...doc.data(), uid, username:doc.get('username')||'', fullName:doc.get('fullName')||doc.get('username')||'Employee' } };
  }
  async function policies(reader = null) {
    const read = ref => reader ? reader.get(ref) : ref.get();
    const [base, history] = await Promise.all([read(db.doc('appSettings/organization')), read(db.collection('attendancePolicyVersions'))]);
    return { base: base.data() || {}, versions: history.docs.map(doc => ({ id: doc.id, ...doc.data() })) };
  }
  async function monthly(uid, period, reader = null) {
    const read = ref => reader ? reader.get(ref) : ref.get();
    const userRows = async name => (await read(db.collection(name).where('userId', '==', uid))).docs.map(doc => ({ id: doc.id, ...doc.data() }));
    const days = monthDays(period);
    const [person, policy, punches, holidays, leaves, decisions, allPenalties, regularizations, reversals, priorProposals, settlements] = await Promise.all([
      read(db.doc('users/' + uid)), policies(reader), userRows('attendance'), read(db.collection('holidays').where('isDeleted', '==', false)), userRows('leaveRequests'), userRows('attendanceViolationReviews'), userRows('lateArrivalPenaltyLedger'), userRows('attendanceChangeRequests'), userRows('latePenaltyReversals'), userRows('lateArrivalPenaltyRequests'), userRows('leaveAdjustmentLedger'),
    ]);
    const penalties = allPenalties.filter(p => !reversals.some(r => r.ledgerId === p.id));
    const employee = { ...person.data(), uid };
    if (!person.exists) fail('not-found', 'Employee record not found.');
    const holidaySet = new Set(holidays.docs.map(d => d.get('date')));
    const joining = employee.dateOfJoining || employee.employmentStartDate || days[0];
    const exit = typeof employee.exitDate === 'string' ? employee.exitDate : employee.exitDateAt ? dayKey(employee.exitDateAt) : null;
    const recordByDay = {};
    for (const punch of punches.filter(p => p.workDate?.startsWith(period) && !p.voided)) (recordByDay[punch.workDate] ||= {})[punch.eventType === 'checkIn' ? 'checkIn' : 'checkOut'] = punch;
    const reviewByDate = Object.fromEntries(decisions.filter(d => d.period === period).map(d => [d.date, d]));
    const rows = days.map(date => {
      const p = policyForDate(date, policy.base, policy.versions, employee);
      const dayLeaves = leaves.filter(l => l.status === 'approved' && l.startDate <= date && l.endDate >= date);
      const leave = dayLeaves[0];
      const pair = recordByDay[date] || {};
      const row = classifyPunches(date, pair.checkIn, pair.checkOut, p, { holiday: holidaySet.has(date), paidLeave: !!leave });
      row.active = date >= joining && (!exit || date <= exit);
      row.future = date > dayKey(Date.now());
      row.policy = p;
      if (leave && row.code !== 'WO' && row.code !== 'H') {
        const halves = new Map();
        for(const item of dayLeaves){const paid=item.isPaid!==false&&!['Unpaid Leave','Leave Without Pay'].includes(item.leaveType);const portions=['first_half','second_half'].includes(item.leavePortion)?[item.leavePortion]:item.leavePortion==='half'||item.dayPortion===0.5||item.halfDay===true?['first_half']:['first_half','second_half'];for(const half of portions){if(halves.has(half)){row.leaveConflict='Overlapping approved leave requests. Cancel or correct the conflicting request before approval.';}else halves.set(half,paid);}}
        const portion=halves.size/2, paidPortion=[...halves.values()].filter(Boolean).length/2;
        const workedPortion=portion<1&&pair.checkIn&&pair.checkOut?0.5:0;
        const paid=paidPortion===portion;
        row.leave = { id:leave.id, ids:dayLeaves.map(l=>l.id),type:dayLeaves.map(l=>l.leaveType||'Leave').join(' / '),paid,portion,paidPortion };
        row.code=portion===0.5?'HD':paid?/sick/i.test(leave.leaveType)?'SL':'CL':paidPortion>0?'HD':'LOP';
        row.portion=Math.min(1,paidPortion+workedPortion);
        row.needsReview = !!row.leaveConflict;
      }
      const review = reviewByDate[date];
      if (review) {
        row.review = review;
        if (['waive', 'regularize', 'approve_present', 'approve_half_day', 'approve_lop', 'reject_violation'].includes(review.decision)) {
          row.late = review.decision === 'approve_lop' ? row.late : false;
          row.early = review.decision === 'approve_lop' ? row.early : false;
          row.needsReview = false;
          if (['regularize', 'approve_present'].includes(review.decision)) { row.code = 'REG'; row.portion = 1; }
          if (review.decision === 'approve_half_day') { row.code = 'HD'; row.portion = 0.5; }
          if (review.decision === 'approve_lop') { row.code = 'LOP'; row.portion = Number(review.paidPortion || 0); }
        }
        if (review.decision === 'request_clarification') row.needsReview = true;
      }
      if(row.leaveConflict)row.needsReview=true;
      return row;
    });
    const active = rows.filter(r => r.active && !r.future);
    const working = rows.filter(r => r.code !== 'WO');
    const activeWorking = active.filter(r => r.code !== 'WO');
    const unpaidBreakdown = [];
    for (const row of activeWorking) {
      const days = Math.max(0, 1 - row.portion);
      if (days) unpaidBreakdown.push({ category: row.leave?.paid === false ? 'unpaid_leave' : row.code === 'HD' ? 'half_day' : 'absence', description: row.code === 'HD' ? 'Approved half-day shortfall' : row.leave?.paid === false ? 'Approved unpaid leave' : 'Absence or incomplete attendance', days, dates: [row.date] });
    }
    const lateRows = active.filter(r => r.late && !['waive', 'reject_violation'].includes(r.review?.decision));
    const pending = active.filter(r => !!r.leaveConflict || r.review?.decision === 'request_clarification' || ((r.late || r.early || r.needsReview || ['A', 'MC', 'MO'].includes(r.code)) && !r.review));
    const pendingRequests = regularizations.filter(r => r.status === 'pending' && r.workDate?.startsWith(period));
    const approvedPenalties = penalties.filter(p => p.period === period);
    const leaveBalanceSnapshot = c.leaveBalances({ joining, through: exit && exit < days.at(-1) ? exit : days.at(-1), period, leaves, penalties, holidays: holidaySet, settings: policy.base, credits:settlements.filter(s=>s.period<period) });
    const countingPolicy=policyForDate(days.at(-1),policy.base,policy.versions,employee);
    const coveredLateDates=new Set([...penalties.flatMap(p=>p.lateDates||[]),...priorProposals.filter(p=>['rejected','waived'].includes(p.status)||(p.status==='pending'&&p.period<period)).flatMap(p=>p.lateDates||[])]);
    const lateCandidates=lateRows.filter(r=>!coveredLateDates.has(r.date)).map(r=>({date:r.date,policy:r.policy,policyRevision:r.policyRevision}));
    if(countingPolicy.countingMode==='carry_forward'){
      const dates=[...new Set(punches.filter(p=>p.eventType==='checkIn'&&!p.voided&&p.workDate<days[0]&&p.workDate>=joining).map(p=>p.workDate))].sort();
      for(const date of dates){
        if(coveredLateDates.has(date))continue;
        const p=policyForDate(date,policy.base,policy.versions,employee);if(p.countingMode!=='carry_forward')continue;
        const review=decisions.find(d=>d.date===date);if(['waive','reject_violation','regularize','approve_present'].includes(review?.decision))continue;
        const pair=punches.filter(r=>r.workDate===date&&!r.voided),leave=leaves.find(l=>l.status==='approved'&&l.startDate<=date&&l.endDate>=date);
        const row=classifyPunches(date,pair.find(r=>r.eventType==='checkIn'),pair.find(r=>r.eventType==='checkOut'),p,{holiday:holidaySet.has(date),paidLeave:!!leave});
        if(row.late)lateCandidates.push({date,policy:p,policyRevision:row.policyRevision});
      }
    }
    lateCandidates.sort((a,b)=>a.date.localeCompare(b.date));
    const summary = { id: uid + '_' + period, userId: uid, username: employee.username, employeeName: employee.fullName, employeeId: employee.employeeId || '', department: employee.department || '', designation: employee.designation || '', period, calendarDays: days.length, activeCalendarDays: active.length, workingDays: working.length, activeWorkingDays: activeWorking.length, weeklyOffs: rows.filter(r => r.code === 'WO').length, holidays: active.filter(r => r.code === 'H').length, presentDays: active.filter(r => ['P', 'REG'].includes(r.code) && r.portion === 1).length, absentDays: active.filter(r => r.code === 'A').length, halfDays: active.filter(r => r.code === 'HD').length, approvedPaidLeaveDays: active.reduce((s, r) => s + (r.leave?.paidPortion || 0), 0), unpaidDays: unpaidBreakdown.reduce((sum, r) => sum + r.days, 0), lateArrivals: lateRows.length, earlyDepartures: active.filter(r => r.early).length, missingCheckIns: active.filter(r => r.code === 'MC').length, missingCheckouts: active.filter(r => r.code === 'MO').length, pendingRegularizations: pendingRequests.length, pendingMandatoryReviews: pending.length, proposedLeaveDays: Math.floor(lateCandidates.length / countingPolicy.latePenaltyEvery), lateThresholdEvery:countingPolicy.latePenaltyEvery, lateCarryForwardCount:lateCandidates.filter(r=>r.date<days[0]).length, remainingBeforeLateProposal:countingPolicy.latePenaltyEvery-(lateCandidates.length%countingPolicy.latePenaltyEvery), qualifyingLateCandidates:lateCandidates, approvedLeaveDeductionDays: approvedPenalties.reduce((s, p) => s + Number(p.penaltyDays || 0), 0), negativeLeaveBalance: c.round(leaveBalanceSnapshot.reduce((sum,l)=>sum+Math.min(0,l.closing),0)), payableDays: activeWorking.reduce((s, r) => s + r.portion, 0), unpaidBreakdown, leaveBalanceSnapshot, policy: countingPolicy, days: rows };
    summary.inputHash = digest(wire({ calculationVersion:'attendance-61.1', leaveSettings:{monthlyLeaveAccrual:policy.base.monthlyLeaveAccrual||null,annualLeaveEntitlements:policy.base.annualLeaveEntitlements||null,leaveCarryForwardCaps:policy.base.leaveCarryForwardCaps||null}, qualifyingLateCandidates:lateCandidates, leaveSettlements:settlements.filter(s=>s.period<period), punches: punches.filter(p => p.workDate?.startsWith(period)), holidays: [...holidaySet].sort(), leaves: leaves.filter(l => l.startDate <= days.at(-1) && l.endDate >= days[0]), decisions: decisions.filter(d => d.period === period), penalties: penalties.filter(p => p.period <= period), policy: { versions: policy.versions.filter(p => p.effectiveDate <= days.at(-1)), base: policy.versions.some(p => p.effectiveDate <= days[0]) ? null : policy.base }, employee: { joining, exit, exemption: employee.attendanceExemption || null } }));
    return summary;
  }
  async function resolveNotification(recipientUid, category, eventId, why) {
    const ref = db.doc('notifications/' + digest([recipientUid, category, eventId]));
    const prior = await ref.get();
    if (!prior.exists || prior.get('status') === 'resolved') return;
    const update = {
      read: true,
      readAt: stamp(),
      status: 'resolved',
      resolvedAt: stamp(),
      resolution: why,
      updatedAt: stamp(),
    };
    if (prior.get('deliveryStatus') !== 'sent' && !prior.get('emailSentAt')) {
      update.deliveryStatus = 'suppressed';
      update.emailTo = null;
    }
    await ref.set(update, { merge: true });
  }
  async function resolveLateAttendanceNotification(employee, date) {
    const punchRef = db.doc('attendance/' + employee.uid + '_' + date + '_in');
    const punch = await punchRef.get();
    if (punch.exists) {
      const eventId = digest([
        punchRef.id,
        punch.get('createdAt')?.toMillis?.(),
        'late',
      ]);
      const admins = await db.collection('users').where('role', '==', 'admin')
        .where('accountStatus', '==', 'active').get();
      const recipients = [employee.uid, ...admins.docs
        .filter(doc => !doc.get('isDeleted')).map(doc => doc.id)];
      for (const recipientUid of new Set(recipients)) {
        await resolveNotification(
          recipientUid,
          'attendance_late',
          eventId,
          'Attendance was regularized by an administrator.',
        );
      }
    }
    const violationRef = db.doc('attendanceViolations/' + employee.uid + '_' + date + '_late');
    const violation = await violationRef.get();
    if (violation.exists && violation.get('active') !== false) {
      await violationRef.set({
        active: false,
        status: 'resolved',
        resolvedAt: stamp(),
        resolution: 'Attendance regularized by an administrator.',
        updatedAt: stamp(),
      }, { merge: true });
    }
  }
  actions.reviewLeaveRequest = async ({auth,data}) => {
    const who=await actor(auth), ref=db.doc('leaveRequests/'+id(data.id));
    if(!['approved','rejected','held','cancelled'].includes(data.status))fail('invalid-argument','Choose a valid leave status.');
    await db.runTransaction(async tx=>{
      const row=await tx.get(ref);if(!row.exists)fail('not-found','Leave request not found.');
      if(who.role!=='admin'&&(row.get('userId')!==who.uid||data.status!=='cancelled'||!['pending','approved'].includes(row.get('status'))))fail('permission-denied','You may only cancel your own pending or approved leave.');
      const first=row.get('startDate'),last=row.get('endDate');if(!/^\d{4}-\d{2}-\d{2}$/.test(first||'')||!/^\d{4}-\d{2}-\d{2}$/.test(last||'')||last<first)fail('failed-precondition','Correct the leave dates before review.');
      const periods=[];let cursor=first.slice(0,7);while(cursor<=last.slice(0,7)){periods.push(cursor);if(periods.length>120)fail('failed-precondition','Leave spans an invalid date range.');const parts=cursor.split('-').map(Number);cursor=new Date(Date.UTC(parts[0],parts[1],1)).toISOString().slice(0,7);}
      const months=await tx.getAll(...periods.map(period=>db.doc('monthlyAttendance/'+row.get('userId')+'_'+period)));
      if(months.some(m=>m.get('locked')))fail('failed-precondition','This leave affects locked attendance. Reopen the affected month before changing it; finalized payroll requires a later adjustment.');
      const why=c.text(data.reason)||'Leave '+data.status+' by '+who.username;
      tx.update(ref,{status:data.status,reviewedByUid:who.uid,reviewedByUsername:who.username,reviewedAt:stamp(),reviewerRemarks:why,updatedAt:stamp()});
      audit(tx,who,'leave_'+data.status,ref.path,{status:row.get('status')},{status:data.status},why);
    });return {saved:true};
  };
  actions.setEmployeeWebAccess = async ({ auth, data }) => {
    const { who, employee } = await target(auth, data.userId);
    if (typeof data.enabled !== 'boolean') fail('invalid-argument', 'Choose enabled or disabled.');
    await db.runTransaction(async tx => {
      const ref = db.doc('users/' + employee.uid), existing = await tx.get(ref);
      const revision = Number(existing.get('webAccessRevision') || 0) + 1;
      tx.update(ref, { webAccessEnabled: data.enabled, webAccessRevision: revision, webAccessChangedAt: stamp(), webAccessChangedByUsername: who.username });
      tx.delete(db.doc('employeeWebSessions/' + employee.uid));
      audit(tx, who, 'employee_web_access_changed', 'users/' + employee.uid, { enabled: existing.get('webAccessEnabled') === true }, { enabled: data.enabled, username: employee.username }, 'Administrator access change');
    });
    return { enabled: data.enabled };
  };
  actions.setEmployeeAttendanceExemption = async ({auth,data})=>{
    const {who,employee}=await target(auth,data.userId),why=reason(data.reason);
    if(typeof data.enabled!=='boolean'||!/^\d{4}-\d{2}-\d{2}$/.test(data.startDate||'')||!/^\d{4}-\d{2}-\d{2}$/.test(data.endDate||'')||data.endDate<data.startDate)fail('invalid-argument','Choose a valid exemption date range.');
    const ref=db.doc('users/'+employee.uid);
    await db.runTransaction(async tx=>{const prior=await tx.get(ref);const locks=await tx.get(db.collection('monthlyAttendance').where('userId','==',employee.uid));if(locks.docs.some(d=>d.get('locked')&&d.get('period')>=data.startDate.slice(0,7)&&d.get('period')<=data.endDate.slice(0,7)))fail('failed-precondition','This exemption affects locked attendance. Reopen the month first.');
      const next={enabled:data.enabled,startDate:data.startDate,endDate:data.endDate,reason:why,changedByUsername:who.username,changedAt:stamp()};tx.update(ref,{attendanceExemption:next,updatedAt:stamp()});audit(tx,who,'attendance_exemption_changed',ref.path,prior.get('attendanceExemption')||null,next,why);
    });return {saved:true};
  };
  actions.claimEmployeeWeb = async ({ auth, data }) => {
    if (!auth?.uid) fail('unauthenticated', 'Sign in again.');
    if (![data.deviceId, data.proof].every(value => /^[a-f0-9]{64}$/.test(value || ''))) fail('invalid-argument', 'Invalid browser registration.');
    const uid = auth.uid, ref = db.doc('employeeWebSessions/' + uid), privateRef = db.doc('privateEmployeeWebSessions/' + uid);
    const sessionId = await db.runTransaction(async tx => {
      const [profile, session, binding] = await tx.getAll(db.doc('users/' + uid), ref, privateRef);
      if (profile.get('role') !== 'employee' || profile.get('accountStatus') !== 'active' || profile.get('isDeleted') || profile.get('webAccessEnabled') !== true) fail('permission-denied', 'Your administrator has not enabled web access.');
      const provider = auth.token.firebase?.sign_in_provider;
      const bound = binding.get('proofHash') === digest(data.proof);
      if (provider !== 'password' && !(bound && session.get('sessionId') === auth.token.fsmWebSession)) fail('unauthenticated', 'Sign in with your password.');
      const next = bound && session.exists ? session.get('sessionId') : randomBytes(32).toString('hex');
      tx.set(privateRef, { proofHash: digest(data.proof) });
      tx.set(ref, { uid, deviceId: data.deviceId, sessionId: next, status: 'active', platform: 'web', webAccessRevision: profile.get('webAccessRevision') || 0, createdAt: session.get('createdAt') || stamp(), updatedAt: stamp(), lastActivityAt: stamp() });
      return next;
    });
    return { sessionId, token: auth.token.fsmWebSession === sessionId ? null : await c.authApi.createCustomToken(uid, { fsmWebSession: sessionId }) };
  };
  actions.saveAttendancePolicy = async ({ auth, data }) => {
    const who = await actor(auth, { administrator: true });
    const input = data.policy || {}, why = reason(data.reason);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(input.effectiveDate || '')) fail('invalid-argument', 'Choose an effective date.');
    for (const [key, max] of Object.entries({workStartMinute:1439,workEndMinute:1439,saturdayEndMinute:1439,lateArrivalGraceMinutes:180,earlyDepartureGraceMinutes:180,latePenaltyEvery:30})) { if (input[key] !== undefined && (!Number.isInteger(input[key]) || input[key] < (key === 'latePenaltyEvery' ? 1 : 0) || input[key] > max)) fail('invalid-argument', 'Invalid attendance setting: ' + key); }
    const policy = attendancePolicy(input);
    if (policy.workStartMinute >= policy.workEndMinute || policy.workStartMinute >= policy.saturdayEndMinute) fail('invalid-argument', 'Closing times must follow reporting time.');
    const ref = db.collection('attendancePolicyVersions').doc();
    await db.runTransaction(async tx => {
      const [settings, baseline] = await tx.getAll(db.doc('appSettings/organization'), db.doc('attendancePolicyVersions/legacy_baseline'));
      if (!baseline.exists) tx.create(baseline.ref, { ...attendancePolicy(settings.data() || {}), id:'legacy_baseline', effectiveDate:'1900-01-01', revision:0, createdAt:stamp(), changedByUsername:who.username });
      const revision = Number(settings.get('attendancePolicyRevision') || 0) + 1;
      tx.create(ref, { ...policy, id: ref.id, revision, changedByUsername: who.username, reason: why, createdAt: stamp() });
      if (policy.effectiveDate <= dayKey(Date.now())) tx.set(settings.ref, { ...policy, attendancePolicyRevision: revision, updatedAt: stamp() }, { merge: true });
      audit(tx, who, 'attendance_policy_changed', ref.path, settings.data() || null, { ...policy, revision }, why);
    });
    const employees = await db.collection('users').where('role', '==', 'employee').where('accountStatus', '==', 'active').get();
    for (const doc of employees.docs) await notification({ recipientUid: doc.id, employee: doc.data(), category: 'attendance_policy', title: 'Attendance policy updated', message: `A new attendance policy applies from ${input.effectiveDate}. Every ${policy.latePenaltyEvery} qualifying late arrivals proposes one leave deduction, subject to approval.`, eventId: ref.id, action: { kind: 'attendance' } });
    return { id: ref.id };
  };
  actions.attendanceMonth = async ({ auth, data }) => {
    const { who, employee } = await target(auth, data.userId, false);
    const summary = await monthly(employee.uid, data.period);
    await reconcileLateProposals(employee,summary);
    const [approval, payroll] = await Promise.all([db.doc('monthlyAttendance/' + summary.id).get(), db.doc('payrollEntries/' + summary.id).get()]);
    return wire({ ...(approval.get('locked')&&approval.get('snapshot')?approval.get('snapshot'):summary), sourceInputsChanged:approval.get('locked')&&approval.get('inputHash')!==summary.inputHash, approval: approval.data() || { status: 'open' }, payrollStatus: payroll.get('status') || 'not_processed' });
  };
  actions.attendanceDashboard = async ({ auth, data }) => {
    await actor(auth, { administrator: true }); monthDays(data.period);
    const employees = await db.collection('users').where('role', '==', 'employee').get();
    const rows = [];
    for (const employee of employees.docs.filter(d => !d.get('isDeleted') && (!data.department || d.get('department') === data.department))) {
      const summary = await monthly(employee.id, data.period);
      await reconcileLateProposals({uid:employee.id,...employee.data()},summary);
      const approval = await db.doc('monthlyAttendance/' + summary.id).get();
      const { days, ...totals } = summary;
      rows.push({ ...totals, status: approval.get('status') || 'open', revision: approval.get('revision') || 0 });
    }
    return wire({ rows });
  };
  actions.reviewAttendanceViolation = async ({ auth, data }) => {
    const { who, employee } = await target(auth, data.userId);
    const allowed = ['approve_violation', 'reject_violation', 'waive', 'regularize', 'approve_present', 'approve_half_day', 'approve_lop', 'request_clarification'];
    if (!allowed.includes(data.decision) || !/^\d{4}-\d{2}-\d{2}$/.test(data.date || '')) fail('invalid-argument', 'Choose an attendance date and decision.');
    const dateMillis = Date.parse(data.date + 'T00:00:00Z');
    if (!Number.isFinite(dateMillis) || dayKey(dateMillis) !== data.date) fail('invalid-argument', 'Choose a valid calendar date.');
    if (data.date > dayKey(Date.now())) fail('invalid-argument', 'Future attendance cannot be reviewed as completed work.');
    const joiningValue = employee.dateOfJoining || employee.employmentStartDate || employee.createdAt;
    const joining = typeof joiningValue === 'string' ? joiningValue.slice(0, 10) : joiningValue ? dayKey(joiningValue) : null;
    const exitValue = employee.exitDate || employee.employmentEndDate || employee.exitDateAt;
    const exit = typeof exitValue === 'string' ? exitValue.slice(0, 10) : exitValue ? dayKey(exitValue) : null;
    if ((joining && data.date < joining) || (exit && data.date > exit)) fail('failed-precondition', 'Attendance can only be regularized within the employee’s employment dates.');
    const why = reason(data.reason), period = data.date.slice(0, 7), key = employee.uid + '_' + period;
    const affectedLedgers = ['waive', 'reject_violation', 'regularize', 'approve_present'].includes(data.decision) ? (await getByUser('lateArrivalPenaltyLedger', employee.uid)).filter(p => p.lateDates?.includes(data.date)) : [];
    await db.runTransaction(async tx => {
      const [month, payroll, prior] = await tx.getAll(db.doc('monthlyAttendance/' + key), db.doc('payrollEntries/' + key), db.doc('attendanceViolationReviews/' + employee.uid + '_' + data.date));
      const reverseDocs = affectedLedgers.length ? await tx.getAll(...affectedLedgers.map(p => db.doc('latePenaltyReversals/' + p.id))) : [];
      const affectedPeriods=[...new Set(affectedLedgers.map(p=>p.period))];const dependentMonths=affectedPeriods.length?await tx.getAll(...affectedPeriods.flatMap(p=>[db.doc('monthlyAttendance/'+employee.uid+'_'+p),db.doc('payrollEntries/'+employee.uid+'_'+p)])):[];
      if(dependentMonths.some(m=>m.get('locked')||['processed','paid'].includes(m.get('status'))))fail('failed-precondition','This date belongs to a deduction in locked attendance or finalized payroll. Reopen the affected month or record a future correction.');
      if (month.get('locked') || ['processed', 'paid'].includes(payroll.get('status'))) fail('failed-precondition', 'Reopen approved attendance first. Finalized payroll requires a separate adjustment.');
      const row = { userId: employee.uid, username: employee.username, date: data.date, period, decision: data.decision, reason: why, reviewedByUsername: who.username, reviewedByUid: who.uid, reviewedAt: stamp() };
      tx.set(prior.ref, row);
      for (const [index, ledger] of affectedLedgers.entries()) if (!reverseDocs[index].exists) tx.create(reverseDocs[index].ref, { userId: employee.uid, username: employee.username, ledgerId: ledger.id, period:ledger.period, reason: why, attendanceDate: data.date, reversedByUsername: who.username, createdAt: stamp() });
      audit(tx, who, 'attendance_violation_reviewed', prior.ref.path, prior.data() || null, { decision: data.decision, employeeUsername: employee.username }, why, period);
    });
    if (['regularize', 'approve_present'].includes(data.decision)) {
      const summary = await monthly(employee.uid, period);
      await reconcileLateProposals(employee, summary);
      await resolveLateAttendanceNotification(employee, data.date);
    }
    await notification({ recipientUid: employee.uid, employee, category: 'attendance_review', title: 'Attendance decision recorded', message: `${data.date}: ${data.decision.replaceAll('_', ' ')}. ${why}`, eventId: digest(data), action: { kind: 'attendance', period } });
    return { saved: true };
  };
  actions.approveAttendanceMonth = async ({ auth, data }) => {
    const { who, employee } = await target(auth, data.userId);
    if(!/^\d{4}-\d{2}-\d{2}$/.test(employee.dateOfJoining||employee.employmentStartDate||''))fail('failed-precondition','Add the employee joining date before approving attendance.');
    const summary = await monthly(employee.uid, data.period);
    if (data.inputHash !== summary.inputHash) fail('failed-precondition', 'Attendance changed. Refresh and review the current records.');
    if (summary.pendingMandatoryReviews || summary.pendingRegularizations) fail('failed-precondition', 'Resolve attendance discrepancies and regularization requests before approval.');
    const penalties = await getByUser('lateArrivalPenaltyRequests', employee.uid);
    if (penalties.some(p => p.period === data.period && p.status === 'pending')) fail('failed-precondition', 'Review pending leave-deduction proposals before approving attendance.');
    if (summary.negativeLeaveBalance < 0) {
      const decisions = await getByUser('payrollDeductionApprovals', employee.uid);
      const accounted = decisions.filter(d => d.period === data.period && d.status === 'approved' && !['approve_credit','approve_debit'].includes(d.decision)).reduce((sum, d) => sum + Number(d.days || 0), 0);
      if (accounted + 0.01 < -summary.negativeLeaveBalance) fail('failed-precondition', 'Record a decision for every negative leave day: carry, waive, offset or approve loss of pay.');
    }
    const nowPeriod = monthKey(Date.now());
    if (data.period >= nowPeriod && !(employee.exitDateAt && millis(employee.exitDateAt) <= Date.now() && dayKey(employee.exitDateAt).startsWith(data.period))) fail('failed-precondition', 'Approve completed months, or the final month of an exited employee.');
    const ref = db.doc('monthlyAttendance/' + summary.id);
    await db.runTransaction(async tx => {
      const [prior, payroll] = await tx.getAll(ref, db.doc('payrollEntries/' + summary.id));
      const fresh = await monthly(employee.uid, data.period, tx);
      const proposals = await tx.get(db.collection('lateArrivalPenaltyRequests').where('userId', '==', employee.uid));
      const approvals = await tx.get(db.collection('payrollDeductionApprovals').where('userId', '==', employee.uid));
      if (fresh.inputHash !== summary.inputHash || fresh.pendingMandatoryReviews || fresh.pendingRegularizations) fail('aborted', 'Attendance changed during approval. Refresh and review it again.');
      if (proposals.docs.some(d => d.get('period') === data.period && d.get('status') === 'pending')) fail('failed-precondition', 'Review all pending deduction proposals first.');
      const accounted = approvals.docs.filter(d => d.get('period') === data.period && d.get('status') === 'approved' && !['approve_credit','approve_debit'].includes(d.get('decision'))).reduce((sum,d) => sum + Number(d.get('days') || 0), 0);
      if (fresh.negativeLeaveBalance < 0 && accounted + 0.01 < -fresh.negativeLeaveBalance) fail('failed-precondition', 'Review every negative leave day before approval.');
      if (['processed', 'paid'].includes(payroll.get('status'))) fail('failed-precondition', 'Payroll has already been finalized.');
      if (prior.get('locked')) fail('already-exists', 'Attendance is already approved and locked.');
      const revision = Number(prior.get('revision') || 0) + 1;
      tx.set(ref, { userId: employee.uid, username: employee.username, period: data.period, status: 'attendance_locked', locked: true, revision, inputHash: summary.inputHash, snapshot: summary, approvedByUsername: who.username, approvedByUid: who.uid, approvedAt: stamp(), updatedAt: stamp() });
      tx.create(ref.collection('history').doc(String(revision)), { snapshot: summary, revision, action: 'approved_and_locked', approvedByUsername: who.username, createdAt: stamp() });
      audit(tx, who, 'monthly_attendance_approved', ref.path, { revision: prior.get('revision') || 0 }, { revision, employeeUsername: employee.username, payableDays: summary.payableDays }, c.text(data.reason) || 'Monthly attendance reviewed and locked', data.period);
    });
    return { approved: true, id: ref.id };
  };
  actions.reopenAttendanceMonth = async ({ auth, data }) => {
    const { who, employee } = await target(auth, data.userId);
    monthDays(data.period);
    const key = employee.uid + '_' + data.period, why = reason(data.reason);
    await db.runTransaction(async tx => {
      const [month, payroll] = await tx.getAll(db.doc('monthlyAttendance/' + key), db.doc('payrollEntries/' + key));
      if (!month.exists || !month.get('locked')) fail('failed-precondition', 'This month is not locked.');
      if (['processed', 'paid'].includes(payroll.get('status'))) fail('failed-precondition', 'Finalized payroll cannot be reopened. Create a documented subsequent adjustment.');
      tx.update(month.ref, { locked: false, status: 'under_review', reopenedByUsername: who.username, reopenedAt: stamp(), reopenReason: why, updatedAt: stamp() });
      if (payroll.exists) tx.update(payroll.ref, { status: 'invalidated', invalidationReason: why, updatedAt: stamp() });
      audit(tx, who, 'monthly_attendance_reopened', month.ref.path, { locked: true }, { locked: false, employeeUsername: employee.username }, why, data.period);
    });
    return { reopened: true };
  };
  actions.bulkApproveAttendanceMonths = async ({auth,data}) => {
    await actor(auth,{administrator:true});monthDays(data.period);
    if(!Array.isArray(data.employees)||!data.employees.length||data.employees.length>50||new Set(data.employees.map(r=>r.userId)).size!==data.employees.length)fail('invalid-argument','Select between one and 50 distinct reviewed employee months.');
    const why=reason(data.reason),results=[];
    // Each employee retains the same independent transaction, stale-input
    // check and mandatory-review gate as an individual approval.
    for(const row of data.employees){try{await actions.approveAttendanceMonth({auth,data:{userId:row.userId,period:data.period,inputHash:row.inputHash,reason:why}});results.push({userId:row.userId,approved:true});}catch(error){results.push({userId:row.userId,approved:false,code:error.code,message:error.message});}}
    return {results};
  };
  actions.decidePayrollDeduction = async ({ auth, data }) => {
    const { who, employee } = await target(auth, data.userId); monthDays(data.period);
    if (!['approve_lop', 'reject', 'waive', 'carry_forward', 'future_leave', 'approve_credit', 'approve_debit'].includes(data.decision)) fail('invalid-argument', 'Choose an authorized adjustment decision.');
    const why = reason(data.reason), key = digest([employee.uid, data.period, data.category || 'negative_leave_adjustment', data.reference || 'monthly_decision']);
    const days = Number(data.days || 0), amount = Number(data.amount || 0);
    if (!Number.isFinite(days) || days < 0 || days > 31 || !Number.isFinite(amount) || amount < 0 || amount > 10000000) fail('invalid-argument', 'Invalid adjustment units.');
    monthDays(data.period);
    const ref = db.doc('payrollDeductionApprovals/' + key);
    await db.runTransaction(async tx => {
      const [prior, month, payroll] = await tx.getAll(ref, db.doc('monthlyAttendance/' + employee.uid + '_' + data.period), db.doc('payrollEntries/' + employee.uid + '_' + data.period));
      if (month.get('locked') || ['processed', 'paid'].includes(payroll.get('status'))) fail('failed-precondition', 'Reopen attendance before changing adjustments; finalized payroll requires a future-period adjustment.');
      if(prior.exists)tx.create(ref.collection('history').doc(),{...prior.data(),supersededAt:stamp(),supersededByUsername:who.username});
      tx.set(ref, { userId: employee.uid, username: employee.username, period: data.period, decision: data.decision, status: 'approved', category: c.text(data.category) || 'negative_leave_adjustment', days, amount, reason: why, employeeRemarks: c.text(data.employeeRemarks), reference: c.text(data.reference), dates: Array.isArray(data.dates) ? data.dates.filter(d => /^\d{4}-\d{2}-\d{2}$/.test(d)) : [], approvedByUsername: who.username, approvedAt: stamp(), createdAt: prior.get('createdAt') || stamp(), revision:Number(prior.get('revision')||0)+1 });
      if(data.category==='manual_salary_adjustment')tx.set(db.doc('payrollAdjustments/'+employee.uid+'_'+data.period),{userId:employee.uid,period:data.period,amount:data.decision==='approve_debit'?-amount:amount,remarks:why,updatedByUid:who.uid,updatedAt:stamp()},{merge:true});
      audit(tx, who, 'payroll_adjustment_decided', ref.path, prior.exists?{decision:prior.get('decision'),days:prior.get('days'),amount:prior.get('amount')}:null, { decision: data.decision, days, amount, employeeUsername: employee.username }, why, data.period);
    });
    return { id: ref.id };
  };
  actions.finalizeApprovedPayroll = async ({ auth, data }) => {
    const { who, employee } = await target(auth, data.userId);
    const key = employee.uid + '_' + data.period, monthRef = db.doc('monthlyAttendance/' + key), payRef = db.doc('payrollEntries/' + key);
    let calculation, current;
    await db.runTransaction(async tx => {
      const [month, prior] = await tx.getAll(monthRef, payRef);
      if (!month.get('locked')) fail('failed-precondition', 'Monthly attendance approval is pending. Approve and lock attendance before payroll calculation.');
      if (['processed', 'paid'].includes(prior.get('status'))) fail('already-exists', 'This payroll is already finalized.');
      current = await monthly(employee.uid, data.period, tx);
      if (current.inputHash !== month.get('inputHash')) fail('failed-precondition', 'Attendance inputs changed after approval. Reopen and approve the month again.');
      const salaryDocs = await tx.get(db.collection('salaryRecords').where('userId','==',employee.uid));
      const salaries = salaryDocs.docs.map(d=>({id:d.id,...d.data()})).filter(s=>s.effectiveFrom<=monthDays(data.period).at(-1)).sort((a,b)=>b.effectiveFrom.localeCompare(a.effectiveFrom));
      if (!salaries.length) fail('failed-precondition', 'Configure an effective employee salary first.');
      const decisionDocs = await tx.get(db.collection('payrollDeductionApprovals').where('userId','==',employee.uid));
      const adjustments = decisionDocs.docs.map(d=>({id:d.id,...d.data()})).filter(a=>a.period===data.period&&a.status==='approved');
      calculation = c.payrollCalculation({ salary: salaries[0], snapshot: month.get('snapshot'), adjustments });
      calculation.calculationHash=digest(calculation);
      if(data.calculationHash!==calculation.calculationHash)fail('failed-precondition','The salary preview changed. Refresh and review the current payroll totals before finalizing.');
      const negativeBalances=(month.get('snapshot.leaveBalanceSnapshot')||[]).filter(l=>l.closing<0).map(l=>({name:l.name,available:-l.closing}));
      const settlements=[];
      for(const adjustment of adjustments.filter(a=>a.category==='negative_leave_adjustment'&&['approve_lop','waive'].includes(a.decision)&&a.days>0)){
        let remaining=adjustment.days;
        for(const leave of negativeBalances){const days=Math.min(remaining,leave.available);if(days<=0)continue;remaining=c.round(remaining-days);leave.available=c.round(leave.available-days);settlements.push({id:c.digest([key,adjustment.id,leave.name]),userId:employee.uid,username:employee.username,period:data.period,leaveType:leave.name,days,action:adjustment.decision==='approve_lop'?'converted_to_unpaid':'waived_negative_leave',approvalReference:adjustment.id,payrollId:key,reason:adjustment.reason,approvedByUsername:who.username,createdAt:stamp()});}
        if(remaining>0.01)fail('failed-precondition','Negative leave resolutions exceed the outstanding balance. Review overlapping decisions.');
      }
      for(const settlement of settlements){const {id:ledgerId,...entry}=settlement;tx.create(db.doc('leaveAdjustmentLedger/'+ledgerId),entry);}

      tx.set(payRef, { ...calculation, userId: employee.uid, username: employee.username, employeeName: employee.fullName, employeeId: employee.employeeId || '', designation: employee.designation || '', dateOfJoining: employee.dateOfJoining || '', exitDate: employee.exitDate || '', period: data.period, status: 'processed', finalized: true, finalizedAt: stamp(), processedAt: stamp(), processedByUid: who.uid, finalizedByUsername: who.username, attendanceApprovalId: monthRef.id, attendanceRevision: month.get('revision'), inputHash: month.get('inputHash'), payrollReference: 'EEB_PAY_' + data.period.replace('-', '') + '_' + (employee.employeeId || employee.username), payrollRemarks: c.text(data.reason), approvedLatePenaltyDays: current.approvedLeaveDeductionDays, updatedAt: stamp() });
      tx.update(monthRef, { status: 'payroll_finalized', payrollReference: payRef.id, updatedAt: stamp() });
      audit(tx, who, 'payroll_finalized', payRef.path, null, { employeeUsername: employee.username, netPay: calculation.netPay, attendanceRevision: month.get('revision') }, c.text(data.reason) || 'Approved attendance payroll finalized', data.period);
    });
    await notification({ recipientUid: employee.uid, employee, category: 'payroll_finalized', title: 'Payslip and deduction statement ready', message: `${data.period} payroll has been finalized. Review your payslip and approved deductions. Salary payment is recorded separately.`, eventId: key, action: { kind: 'deductions', period: data.period } });
    return { finalized: true, payroll: wire((await payRef.get()).data()) };
  };
  actions.previewApprovedPayroll = async ({auth,data})=>{
    const {employee}=await target(auth,data.userId);monthDays(data.period);
    const approval=await db.doc('monthlyAttendance/'+employee.uid+'_'+data.period).get();
    if(!approval.get('locked'))fail('failed-precondition','Approve and lock monthly attendance before calculating salary.');
    const current=await monthly(employee.uid,data.period);
    if(current.inputHash!==approval.get('inputHash'))fail('failed-precondition','Attendance changed after approval. Reopen and review the month again.');
    const salaries=(await getByUser('salaryRecords',employee.uid)).filter(s=>s.effectiveFrom<=monthDays(data.period).at(-1)).sort((a,b)=>b.effectiveFrom.localeCompare(a.effectiveFrom));
    if(!salaries.length)fail('failed-precondition','Configure an effective salary first.');
    const adjustments=(await getByUser('payrollDeductionApprovals',employee.uid)).filter(a=>a.period===data.period&&a.status==='approved');
    const calculation=c.payrollCalculation({salary:salaries[0],snapshot:approval.get('snapshot'),adjustments});calculation.calculationHash=digest(calculation);
    return wire({calculation,attendanceRevision:approval.get('revision')});
  };
  actions.employeeDeductions = async ({ auth, data }) => {
    const who = await actor(auth, { allowExitGrace: true }); const uid = data.userId || who.uid; c.own(who, uid);
    const entries = (await getByUser('payrollEntries', uid)).filter(p => ['processed', 'paid'].includes(p.status));
    return wire({ entries: entries.sort((a, b) => b.period.localeCompare(a.period)) });
  };
  actions.raisePayrollQuery = async ({ auth, data }) => {
    const who = await actor(auth), ref = db.doc('payrollEntries/' + id(data.payrollId)), payroll = await ref.get();
    c.own(who, payroll.get('userId'));
    if (!['processed', 'paid'].includes(payroll.get('status'))) fail('permission-denied', 'Payroll is not finalized.');
    const why = reason(data.explanation), query = db.collection('payrollClarifications').doc();
    const index = data.deductionIndex;
    if(index !== undefined && index !== null && (!Number.isInteger(index) || index<0 || index >= (payroll.get('deductions')||[]).length))fail('invalid-argument','Choose a finalized deduction entry.');
    const attachments=Array.isArray(data.attachmentIds)?[...new Set(data.attachmentIds)].slice(0,5):[];
    for(const key of attachments){const item=await db.doc('machineAttachments/'+id(key)).get();if(!item.exists||(who.role!=='admin'&&item.get('ownerUid')!==who.uid))fail('permission-denied','Supporting attachment is unavailable.');}
    const employee=(await db.doc('users/'+payroll.get('userId')).get()).data()||{};
    await query.create({ userId: payroll.get('userId'), username: employee.username||'', payrollId: ref.id, period: payroll.get('period'), deductionIndex: Number.isInteger(data.deductionIndex) ? data.deductionIndex : null, explanation: why, attachmentIds: attachments, status: 'submitted', createdAt: stamp(), updatedAt: stamp() });
    const admins=await db.collection('users').where('role','==','admin').where('accountStatus','==','active').get();
    for(const [i,doc]of admins.docs.filter(d=>!d.get('isDeleted')).entries())await notification({recipientUid:doc.id,employee,category:'payroll_query',title:'Payroll clarification requested',message:payroll.get('period')+' '+why,eventId:query.id,emailTo:i===0?'support@echelbee.in':null,action:{kind:'payroll_queries',queryId:query.id}});
    return { id: query.id };
  };
  actions.reviewPayrollQuery = async ({ auth, data }) => {
    const who = await actor(auth, { administrator: true }), why = reason(data.response);
    if (!['under_review', 'clarification_required', 'approved_for_correction', 'rejected', 'resolved'].includes(data.status)) fail('invalid-argument', 'Invalid query status.');
    const ref = db.doc('payrollClarifications/' + id(data.id));
    await db.runTransaction(async tx => { const prior = await tx.get(ref); if (!prior.exists) fail('not-found', 'Query not found.'); tx.update(ref, { status: data.status, response: why, reviewedByUsername: who.username, updatedAt: stamp() }); audit(tx, who, 'payroll_query_reviewed', ref.path, { status: prior.get('status') }, { status: data.status }, why, prior.get('period')); });
    const updated=await ref.get(), employee=(await db.doc('users/'+updated.get('userId')).get()).data()||{};
    await notification({recipientUid:updated.get('userId'),employee,category:'payroll_query_response',title:'Payroll clarification response',message:why,eventId:c.digest([ref.id,data.status,why]),emailTo:employee.email||null,action:{kind:'payroll_queries',queryId:ref.id}});
    return { saved: true };
  };
  async function reconcileLateProposals(employee, summary) {
    const rows = summary.qualifyingLateCandidates || summary.days.filter(d=>d.active&&!d.future&&d.late);
    const every = attendancePolicy(summary.policy).latePenaltyEvery;
    const activeRequests=new Set();
    for (let offset = 0; offset + every <= rows.length; offset += every) {
      const group = offset / every + 1, dates = rows.slice(offset, offset + every).map(r => r.date);
      const ref = db.doc('lateArrivalPenaltyRequests/' + employee.uid + '_' + summary.period + '_late_' + group + '_' + digest(dates).slice(0,12));
      activeRequests.add(ref.id);
      const created = await db.runTransaction(async tx => {
        const prior = await tx.get(ref); if (prior.exists) return false;
        tx.create(ref, { userId: employee.uid, username: employee.username, employeeName: employee.fullName, employeeId: employee.employeeId || '', period: summary.period, groupNumber: group, penaltyDays: 1, leaveType: 'Casual Leave', lateDates: dates, lateAttendanceIds: dates.map(date => employee.uid + '_' + date + '_in'), graceMinutes: rows[offset].policy.lateArrivalGraceMinutes, startMinute: rows[offset].policy.workStartMinute, policyRevision: rows[offset].policyRevision, every, status: 'pending', createdAt: stamp(), updatedAt: stamp() });
        return true;
      });
      if(created)await c.employeeAndAdminNotification(employee,'late_leave_proposal','Leave deduction requires approval',`${every} qualifying late arrivals (${dates.join(', ')}) propose one leave deduction for ${summary.period}. No salary deduction is applied without approval.`,ref.id,{period:summary.period,proposalId:ref.id},true);
    }
    const existing=await getByUser('lateArrivalPenaltyRequests',employee.uid);
    for(const request of existing.filter(r=>r.period===summary.period&&r.status==='pending'&&!activeRequests.has(r.id))){
      await db.doc('lateArrivalPenaltyRequests/'+request.id).update({status:'superseded',supersededReason:'Qualifying attendance or exemption changed',updatedAt:stamp()});
      await resolveNotification(employee.uid,'late_leave_proposal',request.id,'Late-arrival proposal was superseded after attendance changed.');
      const admins=await db.collection('users').where('role','==','admin').where('accountStatus','==','active').get();
      for(const admin of admins.docs.filter(doc=>!doc.get('isDeleted'))){
        await resolveNotification(admin.id,'late_leave_proposal',request.id,'Late-arrival proposal was superseded after attendance changed.');
      }
    }
  }
  actions.reviewLateDeduction = async ({ auth, data }) => {
    const who = await actor(auth, { administrator: true });
    if (!['approved', 'rejected', 'waived'].includes(data.decision)) fail('invalid-argument', 'Choose an approval decision.');
    const ref = db.doc('lateArrivalPenaltyRequests/' + id(data.id)), request = await ref.get();
    if (!request.exists) fail('not-found', 'Deduction proposal not found.');
    const uid = request.get('userId'), period = request.get('period'), summary = await monthly(uid, period);
    const dates = request.get('lateDates') || [];
    const linkedDays=[...summary.days];for(const oldPeriod of [...new Set(dates.filter(d=>!d.startsWith(period)).map(d=>d.slice(0,7)))])linkedDays.push(...(await monthly(uid,oldPeriod)).days);
    if (data.decision === 'approved' && (dates.length !== (request.get('every') || 3) || new Set(dates).size !== dates.length || dates.some(date => !linkedDays.some(day => day.date === date && day.late && !day.needsReview)))) fail('failed-precondition', 'A linked punch or exemption changed. Review the qualifying attendance before approving.');
    const why = reason(data.reason || 'Administrator reviewed late-arrival proposal');
    await db.runTransaction(async tx => {
      const [current, ledger, month, payroll] = await tx.getAll(ref, db.doc('lateArrivalPenaltyLedger/' + ref.id), db.doc('monthlyAttendance/' + uid + '_' + period), db.doc('payrollEntries/' + uid + '_' + period));
      const competing=await tx.get(db.collection('lateArrivalPenaltyLedger').where('userId','==',uid));const reversed=await tx.get(db.collection('latePenaltyReversals').where('userId','==',uid));
      if(data.decision==='approved'&&competing.docs.some(d=>!reversed.docs.some(r=>r.get('ledgerId')===d.id)&&(d.get('lateDates')||[]).some(date=>dates.includes(date))))fail('already-exists','A qualifying date already belongs to an approved deduction group.');
      if (current.get('status') !== 'pending' || ledger.exists) fail('already-exists', 'This proposal was already reviewed.');
      if (month.get('locked') || ['processed', 'paid'].includes(payroll.get('status'))) fail('failed-precondition', 'Attendance is locked. Reopen it before reviewing deductions.');
      tx.update(ref, { status: data.decision, reviewerRemarks: why, reviewedByUid: who.uid, reviewedByUsername: who.username, reviewedAt: stamp(), updatedAt: stamp() });
      if (data.decision === 'approved') tx.create(ledger.ref, { userId: uid, username: request.get('username') || '', employeeName: request.get('employeeName'), employeeId: request.get('employeeId') || '', period, groupNumber: request.get('groupNumber'), penaltyDays: 1, leaveType: 'Casual Leave', lateDates: dates, approvalRequestId: ref.id, approvedByUid: who.uid, approvedByUsername: who.username, approvedAt: stamp(), createdAt: stamp() });
      audit(tx, who, 'late_deduction_' + data.decision, ref.path, { status: 'pending' }, { status: data.decision, lateDates: dates, employeeUsername: request.get('username') || '' }, why, period);
    });
    await notification({ recipientUid: uid, employee: { fullName: request.get('employeeName'), username: request.get('username') || '', employeeId: request.get('employeeId') || '' }, category: 'late_leave_decision', title: 'Late-arrival leave decision', message: `${period}: proposal ${data.decision}. ${why} Salary impact, if any, requires a separate payroll decision.`, eventId: ref.id + '_' + data.decision, action: { kind: 'attendance', period } });
    return { saved: true };
  };
  actions.bulkAttendanceReview = async ({ auth, data }) => {
    await actor(auth, { administrator: true });
    if (!Array.isArray(data.dates) || !data.dates.length || data.dates.length > 31 || new Set(data.dates).size !== data.dates.length) fail('invalid-argument', 'Select between one and 31 distinct attendance dates.');
    const results = [];
    for (const date of data.dates) {
      try { await actions.reviewAttendanceViolation({ auth, data: { ...data, date } }); results.push({ date, saved: true }); }
      catch (error) { results.push({ date, saved: false, message: error.message, code: error.code }); }
    }
    return { results };
  };
  async function recordAttendanceEvent(event) {
    const punch = event.data.after.data();
    if (!punch?.userId || punch.voided) return;
    const employeeDoc = await db.doc('users/' + punch.userId).get();
    if (!employeeDoc.exists || employeeDoc.get('role') !== 'employee') return;
    const employee = { uid: employeeDoc.id, ...employeeDoc.data() }, summary = await monthly(employee.uid, punch.workDate.slice(0, 7));
    const day = summary.days.find(d => d.date === punch.workDate);
    if (!day) return;
    await reconcileLateProposals(employee, summary);
    for (const category of ['late', 'early']) {
      const ref = db.doc('attendanceViolations/' + employee.uid + '_' + punch.workDate + '_' + category);
      if (!day[category]) { if ((await ref.get()).exists) await ref.set({ active: false, updatedAt: stamp() }, { merge: true }); continue; }
      const eventId = digest([event.params.id, punch.createdAt?.toMillis?.(), category]);
      await db.runTransaction(async tx => { const prior = await tx.get(ref); tx.set(ref, { userId: employee.uid, username: employee.username, employeeName: employee.fullName, employeeId: employee.employeeId || '', date: punch.workDate, period: summary.period, category, active: true, minutes: category === 'late' ? day.minutesLate : day.minutesEarly, beyondGrace: category === 'late' ? day.minutesBeyondGrace : day.minutesEarlyBeyondGrace, policyId: day.policyId, policyRevision: day.policyRevision, status: prior.get('status') || 'pending_review', createdAt: prior.get('createdAt') || stamp(), updatedAt: stamp() }); });
      await c.employeeAndAdminNotification(employee,'attendance_'+category,category === 'late' ? 'Late arrival recorded' : 'Early departure recorded',`${punch.workDate}: ${category === 'late' ? day.minutesLate : day.minutesEarly} minutes from official timing; ${category === 'late' ? day.minutesBeyondGrace : day.minutesEarlyBeyondGrace} minutes beyond grace. Monthly count: ${category === 'late' ? summary.lateArrivals : summary.earlyDepartures}. This is not a finalized salary deduction.`,eventId,{period:summary.period,employeeUid:employee.uid,attendanceDate:punch.workDate,attendanceId:event.params.id},true);
    }
  }
  return { actions, monthly, policies, recordAttendanceEvent, reconcileLateProposals };
}
module.exports = { createAttendanceWorkflows };
