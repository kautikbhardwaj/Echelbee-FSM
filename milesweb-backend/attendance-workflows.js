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
  async function policies() {
    const [base, history] = await Promise.all([db.doc('appSettings/organization').get(), db.collection('attendancePolicyVersions').get()]);
    return { base: base.data() || {}, versions: history.docs.map(doc => ({ id: doc.id, ...doc.data() })) };
  }
  async function monthly(uid, period) {
    const days = monthDays(period);
    const [person, policy, punches, holidays, leaves, decisions, allPenalties, regularizations, reversals] = await Promise.all([
      db.doc('users/' + uid).get(), policies(), getByUser('attendance', uid), db.collection('holidays').where('isDeleted', '==', false).get(), getByUser('leaveRequests', uid), getByUser('attendanceViolationReviews', uid), getByUser('lateArrivalPenaltyLedger', uid), getByUser('attendanceChangeRequests', uid), getByUser('latePenaltyReversals', uid),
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
      const leave = leaves.find(l => l.status === 'approved' && l.startDate <= date && l.endDate >= date);
      const pair = recordByDay[date] || {};
      const row = classifyPunches(date, pair.checkIn, pair.checkOut, p, { holiday: holidaySet.has(date), paidLeave: !!leave });
      row.active = date >= joining && (!exit || date <= exit);
      row.future = date > dayKey(Date.now());
      row.policy = p;
      if (leave && row.code !== 'WO' && row.code !== 'H') {
        const portion = ['half', 'first_half', 'second_half'].includes(leave.leavePortion) || leave.dayPortion === 0.5 || leave.halfDay === true ? 0.5 : 1;
        const paid = leave.isPaid !== false && leave.leaveType !== 'Unpaid Leave' && leave.leaveType !== 'Leave Without Pay';
        row.leave = { id: leave.id, type: leave.leaveType || 'Leave', paid, portion };
        row.code = portion === 0.5 ? 'HD' : paid ? /sick/i.test(leave.leaveType) ? 'SL' : 'CL' : 'LOP';
        row.portion = paid ? Math.min(1, portion + (portion === 0.5 && pair.checkIn && pair.checkOut ? 0.5 : 0)) : (portion === 0.5 && pair.checkIn && pair.checkOut ? 0.5 : 0);
        row.needsReview = false;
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
    const pending = active.filter(r => r.review?.decision === 'request_clarification' || ((r.late || r.early || r.needsReview || ['A', 'MC', 'MO'].includes(r.code)) && !r.review));
    const pendingRequests = regularizations.filter(r => r.status === 'pending' && r.workDate?.startsWith(period));
    const approvedPenalties = penalties.filter(p => p.period === period);
    const leaveBalanceSnapshot = c.leaveBalances({ joining, through: exit && exit < days.at(-1) ? exit : days.at(-1), period, leaves, penalties, holidays: holidaySet, settings: policy.base });
    const summary = { id: uid + '_' + period, userId: uid, username: employee.username, employeeName: employee.fullName, employeeId: employee.employeeId || '', department: employee.department || '', designation: employee.designation || '', period, calendarDays: days.length, activeCalendarDays: active.length, workingDays: working.length, activeWorkingDays: activeWorking.length, weeklyOffs: rows.filter(r => r.code === 'WO').length, holidays: active.filter(r => r.code === 'H').length, presentDays: active.filter(r => ['P', 'REG'].includes(r.code) && r.portion === 1).length, absentDays: active.filter(r => r.code === 'A').length, halfDays: active.filter(r => r.code === 'HD').length, approvedPaidLeaveDays: active.reduce((s, r) => s + (r.leave?.paid ? r.leave.portion : 0), 0), unpaidDays: unpaidBreakdown.reduce((sum, r) => sum + r.days, 0), lateArrivals: lateRows.length, earlyDepartures: active.filter(r => r.early).length, missingCheckIns: active.filter(r => r.code === 'MC').length, missingCheckouts: active.filter(r => r.code === 'MO').length, pendingRegularizations: pendingRequests.length, pendingMandatoryReviews: pending.length, proposedLeaveDays: Math.floor(lateRows.length / attendancePolicy(policy.base).latePenaltyEvery), approvedLeaveDeductionDays: approvedPenalties.reduce((s, p) => s + Number(p.penaltyDays || 0), 0), negativeLeaveBalance: c.round(leaveBalanceSnapshot.reduce((sum,l)=>sum+Math.min(0,l.closing),0)), payableDays: activeWorking.reduce((s, r) => s + r.portion, 0), unpaidBreakdown, leaveBalanceSnapshot, policy: attendancePolicy(policy.base), days: rows };
    summary.inputHash = digest(wire({ punches: punches.filter(p => p.workDate?.startsWith(period)), holidays: [...holidaySet].sort(), leaves: leaves.filter(l => l.startDate <= days.at(-1) && l.endDate >= days[0]), decisions: decisions.filter(d => d.period === period), penalties: penalties.filter(p => p.period <= period), policy: { versions: policy.versions.filter(p => p.effectiveDate <= days.at(-1)), base: policy.versions.some(p => p.effectiveDate <= days[0]) ? null : policy.base }, employee: { joining, exit, exemption: employee.attendanceExemption || null } }));
    return summary;
  }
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
    const [approval, payroll] = await Promise.all([db.doc('monthlyAttendance/' + summary.id).get(), db.doc('payrollEntries/' + summary.id).get()]);
    return wire({ ...(approval.get('locked')&&approval.get('snapshot')?approval.get('snapshot'):summary), sourceInputsChanged:approval.get('locked')&&approval.get('inputHash')!==summary.inputHash, approval: approval.data() || { status: 'open' }, payrollStatus: payroll.get('status') || 'not_processed' });
  };
  actions.attendanceDashboard = async ({ auth, data }) => {
    await actor(auth, { administrator: true }); monthDays(data.period);
    const employees = await db.collection('users').where('role', '==', 'employee').get();
    const rows = [];
    for (const employee of employees.docs.filter(d => !d.get('isDeleted') && (!data.department || d.get('department') === data.department))) {
      const summary = await monthly(employee.id, data.period);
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
    const why = reason(data.reason), period = data.date.slice(0, 7), key = employee.uid + '_' + period;
    const affectedLedgers = ['waive', 'reject_violation', 'regularize', 'approve_present'].includes(data.decision) ? (await getByUser('lateArrivalPenaltyLedger', employee.uid)).filter(p => p.period === period && p.lateDates?.includes(data.date)) : [];
    await db.runTransaction(async tx => {
      const [month, payroll, prior] = await tx.getAll(db.doc('monthlyAttendance/' + key), db.doc('payrollEntries/' + key), db.doc('attendanceViolationReviews/' + employee.uid + '_' + data.date));
      const reverseDocs = affectedLedgers.length ? await tx.getAll(...affectedLedgers.map(p => db.doc('latePenaltyReversals/' + p.id))) : [];
      if (month.get('locked') || ['processed', 'paid'].includes(payroll.get('status'))) fail('failed-precondition', 'Reopen approved attendance first. Finalized payroll requires a separate adjustment.');
      const row = { userId: employee.uid, username: employee.username, date: data.date, period, decision: data.decision, reason: why, reviewedByUsername: who.username, reviewedByUid: who.uid, reviewedAt: stamp() };
      tx.set(prior.ref, row);
      for (const [index, ledger] of affectedLedgers.entries()) if (!reverseDocs[index].exists) tx.create(reverseDocs[index].ref, { userId: employee.uid, username: employee.username, ledgerId: ledger.id, period, reason: why, attendanceDate: data.date, reversedByUsername: who.username, createdAt: stamp() });
      audit(tx, who, 'attendance_violation_reviewed', prior.ref.path, prior.data() || null, { decision: data.decision, employeeUsername: employee.username }, why, period);
    });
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
      const accounted = decisions.filter(d => d.period === data.period && d.status === 'approved' && d.decision !== 'approve_credit').reduce((sum, d) => sum + Number(d.days || 0), 0);
      if (accounted + 0.01 < -summary.negativeLeaveBalance) fail('failed-precondition', 'Record a decision for every negative leave day: carry, waive, offset or approve loss of pay.');
    }
    const nowPeriod = monthKey(Date.now());
    if (data.period >= nowPeriod && !(employee.exitDateAt && millis(employee.exitDateAt) <= Date.now() && dayKey(employee.exitDateAt).startsWith(data.period))) fail('failed-precondition', 'Approve completed months, or the final month of an exited employee.');
    const ref = db.doc('monthlyAttendance/' + summary.id);
    await db.runTransaction(async tx => {
      const [prior, payroll] = await tx.getAll(ref, db.doc('payrollEntries/' + summary.id));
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
    const approval = await monthRef.get();
    if (!approval.get('locked')) fail('failed-precondition', 'Monthly attendance approval is pending. Approve and lock attendance before payroll calculation.');
    const current = await monthly(employee.uid, data.period);
    if (current.inputHash !== approval.get('inputHash')) fail('failed-precondition', 'Attendance inputs changed after approval. Reopen and approve the month again.');
    const salaries = (await getByUser('salaryRecords', employee.uid)).filter(s => s.effectiveFrom <= monthDays(data.period).at(-1)).sort((a, b) => b.effectiveFrom.localeCompare(a.effectiveFrom));
    if (!salaries.length) fail('failed-precondition', 'Configure an effective employee salary first.');
    const adjustments = (await getByUser('payrollDeductionApprovals', employee.uid)).filter(a => a.period === data.period && a.status === 'approved');
    const calculation = c.payrollCalculation({ salary: salaries[0], snapshot: approval.get('snapshot'), adjustments });
    await db.runTransaction(async tx => {
      const [month, prior] = await tx.getAll(monthRef, payRef);
      if (!month.get('locked') || month.get('revision') !== approval.get('revision')) fail('failed-precondition', 'Attendance approval changed. Review it again.');
      if (['processed', 'paid'].includes(prior.get('status'))) fail('already-exists', 'This payroll is already finalized.');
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
    return wire({calculation:c.payrollCalculation({salary:salaries[0],snapshot:approval.get('snapshot'),adjustments}),attendanceRevision:approval.get('revision')});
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
    await query.create({ userId: payroll.get('userId'), username: who.username, payrollId: ref.id, period: payroll.get('period'), deductionIndex: Number.isInteger(data.deductionIndex) ? data.deductionIndex : null, explanation: why, attachmentIds: Array.isArray(data.attachmentIds) ? data.attachmentIds.slice(0, 5) : [], status: 'submitted', createdAt: stamp(), updatedAt: stamp() });
    return { id: query.id };
  };
  actions.reviewPayrollQuery = async ({ auth, data }) => {
    const who = await actor(auth, { administrator: true }), why = reason(data.response);
    if (!['under_review', 'clarification_required', 'approved_for_correction', 'rejected', 'resolved'].includes(data.status)) fail('invalid-argument', 'Invalid query status.');
    const ref = db.doc('payrollClarifications/' + id(data.id));
    await db.runTransaction(async tx => { const prior = await tx.get(ref); if (!prior.exists) fail('not-found', 'Query not found.'); tx.update(ref, { status: data.status, response: why, reviewedByUsername: who.username, updatedAt: stamp() }); audit(tx, who, 'payroll_query_reviewed', ref.path, { status: prior.get('status') }, { status: data.status }, why, prior.get('period')); });
    return { saved: true };
  };
  async function reconcileLateProposals(employee, summary) {
    const [ledgers, reversals] = await Promise.all([getByUser('lateArrivalPenaltyLedger', employee.uid), getByUser('latePenaltyReversals', employee.uid)]);
    const covered = new Set(ledgers.filter(l => l.period === summary.period && !reversals.some(r => r.ledgerId === l.id)).flatMap(l => l.lateDates || []));
    const rows = summary.days.filter(d => d.active && !d.future && d.late && !covered.has(d.date) && !['waive', 'reject_violation'].includes(d.review?.decision));
    const every = attendancePolicy(summary.policy).latePenaltyEvery;
    for (let offset = 0; offset + every <= rows.length; offset += every) {
      const group = offset / every + 1, dates = rows.slice(offset, offset + every).map(r => r.date);
      const ref = db.doc('lateArrivalPenaltyRequests/' + employee.uid + '_' + summary.period + '_late_' + group + '_' + digest(dates).slice(0,12));
      await db.runTransaction(async tx => {
        const prior = await tx.get(ref); if (prior.exists) return;
        tx.create(ref, { userId: employee.uid, username: employee.username, employeeName: employee.fullName, employeeId: employee.employeeId || '', period: summary.period, groupNumber: group, penaltyDays: 1, leaveType: 'Casual Leave', lateDates: dates, lateAttendanceIds: dates.map(date => employee.uid + '_' + date + '_in'), graceMinutes: rows[offset].policy.lateArrivalGraceMinutes, startMinute: rows[offset].policy.workStartMinute, policyRevision: rows[offset].policyRevision, every, status: 'pending', createdAt: stamp(), updatedAt: stamp() });
      });
    }
  }
  actions.reviewLateDeduction = async ({ auth, data }) => {
    const who = await actor(auth, { administrator: true });
    if (!['approved', 'rejected', 'waived'].includes(data.decision)) fail('invalid-argument', 'Choose an approval decision.');
    const ref = db.doc('lateArrivalPenaltyRequests/' + id(data.id)), request = await ref.get();
    if (!request.exists) fail('not-found', 'Deduction proposal not found.');
    const uid = request.get('userId'), period = request.get('period'), summary = await monthly(uid, period);
    const dates = request.get('lateDates') || [];
    if (data.decision === 'approved' && (dates.length !== (request.get('every') || 3) || new Set(dates).size !== dates.length || dates.some(date => !summary.days.some(day => day.date === date && day.late && !day.needsReview)))) fail('failed-precondition', 'A linked punch or exemption changed. Review the qualifying attendance before approving.');
    const why = reason(data.reason || 'Administrator reviewed late-arrival proposal');
    await db.runTransaction(async tx => {
      const [current, ledger, month, payroll] = await tx.getAll(ref, db.doc('lateArrivalPenaltyLedger/' + ref.id), db.doc('monthlyAttendance/' + uid + '_' + period), db.doc('payrollEntries/' + uid + '_' + period));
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
      await notification({ recipientUid: employee.uid, employee, category: 'attendance_' + category, title: category === 'late' ? 'Late arrival recorded' : 'Early departure recorded', message: `${punch.workDate}: ${category === 'late' ? day.minutesLate : day.minutesEarly} minutes from official timing; ${category === 'late' ? day.minutesBeyondGrace : day.minutesEarlyBeyondGrace} minutes beyond grace. Monthly count: ${category === 'late' ? summary.lateArrivals : summary.earlyDepartures}. This is not a finalized salary deduction.`, eventId, action: { kind: 'attendance', period: summary.period }, emailTo: employee.email || null });
    }
  }
  return { actions, monthly, policies, recordAttendanceEvent, reconcileLateProposals };
}
module.exports = { createAttendanceWorkflows };
