"use strict";
const { createHash } = require('node:crypto');
const IST = 19800000;
const text = value => typeof value === 'string' ? value.trim() : '';
const millis = value => value?.toMillis?.() ?? (typeof value === 'string' ? Date.parse(value) : typeof value === 'number' ? value : NaN);
const dayKey = value => new Date(millis(value) + IST).toISOString().slice(0, 10);
const monthKey = value => dayKey(value).slice(0, 7);
const digest = value => createHash('sha256').update(typeof value === 'string' || Buffer.isBuffer(value) ? value : JSON.stringify(value)).digest('hex');
const round = value => Math.round((Number(value) + Number.EPSILON) * 100) / 100;
const serialKey = value => text(value).toUpperCase().replace(/[\s\u200b]/g, '');
function brandKey(value) {
  const upper = text(value).toUpperCase();
  return /\bRICOH\b/.test(upper) ? 'RICOH' : /\bSHARP\b/.test(upper) ? 'SHARP' : /\bKONICA[\s_-]*MINOLTA\b|\bMINOLTA\b|\bKONICA\b/.test(upper) ? 'KONICA_MINOLTA' : 'UNIDENTIFIED';
}
function attendancePolicy(raw = {}) {
  const n = (key, fallback, max = 180) => Number.isFinite(Number(raw[key])) ? Math.max(0, Math.min(max, Number(raw[key]))) : fallback;
  return {
    ...raw,
    workStartMinute: n('workStartMinute', 570, 1439),
    workEndMinute: n('workEndMinute', 1065, 1439),
    saturdayEndMinute: n('saturdayEndMinute', 870, 1439),
    lateArrivalGraceMinutes: n('lateArrivalGraceMinutes', 0),
    earlyDepartureGraceMinutes: raw.independentDepartureGrace === true ? n('earlyDepartureGraceMinutes', 0) : n('lateArrivalGraceMinutes', 0),
    latePenaltyEvery: Math.max(1, n('latePenaltyEvery', 3, 30)),
    countingMode: raw.countingMode === 'carry_forward' ? 'carry_forward' : 'monthly',
    minimumFullDayMinutes: n('minimumFullDayMinutes', 0, 1440),
    minimumHalfDayMinutes: n('minimumHalfDayMinutes', 0, 1440),
    salaryBasis: ['working_days', 'calendar_days', 'fixed_days'].includes(raw.salaryBasis) ? raw.salaryBasis : 'working_days',
    fixedSalaryDays: Math.max(1, n('fixedSalaryDays', 30, 31)),
    weeklyOffDays: Array.isArray(raw.weeklyOffDays) ? [...new Set(raw.weeklyOffDays.filter(d=>Number.isInteger(d)&&d>=0&&d<=6))] : [0],
  };
}
function policyForDate(date, base, versions = [], employee = {}) {
  const eligible = versions.filter(p => p.effectiveDate <= date).sort((a, b) => a.effectiveDate.localeCompare(b.effectiveDate) || (a.revision || 0) - (b.revision || 0));
  const selected = eligible.at(-1) || base;
  const exemption = employee.attendanceExemption || {};
  const applies = (!exemption.startDate || exemption.startDate <= date) && (!exemption.endDate || exemption.endDate >= date);
  return attendancePolicy({ ...selected, ...(applies ? exemption.policyOverrides || {} : {}), exempt: applies && exemption.enabled === true });
}
function classifyPunches(date, checkIn, checkOut, policy, { holiday = false, paidLeave = false } = {}) {
  policy = attendancePolicy(policy);
  const weekday = new Date(date + 'T12:00:00Z').getUTCDay();
  const weeklyOff = policy.weeklyOffDays.includes(weekday);
  const start = policy.workStartMinute;
  const end = weekday === 6 ? policy.saturdayEndMinute : policy.workEndMinute;
  const timeMinute = punch => { const at = millis(punch?.eventAt); if (!Number.isFinite(at)) return null; const d = new Date(at + IST); return d.getUTCHours() * 60 + d.getUTCMinutes() + d.getUTCSeconds() / 60; };
  const inAt = timeMinute(checkIn), outAt = timeMinute(checkOut);
  const exempt = weeklyOff || holiday || paidLeave || policy.exempt === true || checkIn?.latePenaltyExempt || checkIn?.attendanceRegularized || checkIn?.officialDutyExempt;
  const late = !exempt && inAt !== null && inAt > start + policy.lateArrivalGraceMinutes;
  const early = !exempt && outAt !== null && outAt < end - policy.earlyDepartureGraceMinutes;
  const minutesWorked = inAt !== null && outAt !== null ? Math.max(0, (millis(checkOut.eventAt) - millis(checkIn.eventAt)) / 60000) : 0;
  const outsideDate = [checkIn, checkOut].some(p => p && Number.isFinite(millis(p.eventAt)) && dayKey(p.eventAt) !== date);
  let code = weeklyOff ? 'WO' : holiday ? 'H' : !checkIn && !checkOut ? 'A' : !checkIn ? 'MC' : !checkOut ? 'MO' : 'P';
  let portion = code === 'P' || code === 'H' ? 1 : 0;
  if (code === 'P' && weekday === 6 && outAt < end - policy.earlyDepartureGraceMinutes) { code = 'HD'; portion = 0.5; }
  if (code === 'P' && policy.minimumFullDayMinutes > 0 && minutesWorked < Math.max(0, policy.minimumFullDayMinutes - policy.lateArrivalGraceMinutes - policy.earlyDepartureGraceMinutes)) {
    code = 'HD'; portion = minutesWorked >= policy.minimumHalfDayMinutes ? 0.5 : 0;
  }
  if (outsideDate || (checkIn && checkOut && millis(checkOut.eventAt) < millis(checkIn.eventAt))) { code = 'REG'; portion = 0; }
  return { date, code, portion, late: !!late, early: !!early, minutesLate: inAt === null ? 0 : Math.max(0, Math.ceil(inAt - start)), minutesBeyondGrace: late ? Math.ceil(inAt - start - policy.lateArrivalGraceMinutes) : 0, minutesEarly: outAt === null ? 0 : Math.max(0, Math.ceil(end - outAt)), minutesEarlyBeyondGrace: early ? Math.ceil(end - policy.earlyDepartureGraceMinutes - outAt) : 0, minutesWorked: Math.floor(minutesWorked), officialStartMinute: start, officialEndMinute: end, permittedStartMinute: start + policy.lateArrivalGraceMinutes, permittedEndMinute: end - policy.earlyDepartureGraceMinutes, policyId: policy.id || 'legacy-default', policyRevision: policy.revision || 0, exempt: !!exempt, needsReview: ['MC', 'MO', 'REG'].includes(code) || !![checkIn, checkOut].find(p => p?.networkStatus === 'offline' && !p.clockApprovedBy), originalCheckIn: checkIn || null, originalCheckOut: checkOut || null };
}
function monthDays(period) {
  if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(period)) throw Error('Invalid payroll month');
  const count = new Date(Date.UTC(Number(period.slice(0, 4)), Number(period.slice(5)), 0)).getUTCDate();
  return Array.from({ length: count }, (_, i) => period + '-' + String(i + 1).padStart(2, '0'));
}
function leaveBalances({ joining, through, period, leaves, penalties, holidays, settings, credits = [] }) {
  const joined = new Date(joining + 'T00:00:00Z'), end = new Date(through + 'T00:00:00Z');
  const start = new Date(period + '-01T00:00:00Z'), previous = new Date(start.getTime() - 86400000);
  const key = d => d.toISOString().slice(0, 10);
  const completed = d => Math.max(0, Math.min(1200, (d.getUTCFullYear() - joined.getUTCFullYear()) * 12 + d.getUTCMonth() - joined.getUTCMonth() - (d.getUTCDate() < Math.min(joined.getUTCDate(),new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+1,0)).getUTCDate()) ? 1 : 0)));
  function taken(type, first, last) {
    const portions = new Map();
    for (const leave of leaves.filter(l => l.status === 'approved' && l.leaveType === type)) {
      const from = new Date(Math.max(first.getTime(), Date.parse(leave.startDate + 'T00:00:00Z'))), until = Math.min(last.getTime(), Date.parse(leave.endDate + 'T00:00:00Z'));
      for (let at = from.getTime(); at <= until; at += 86400000) {
        const date = new Date(at), day = key(date); if ((settings.weeklyOffDays||[0]).includes(date.getUTCDay()) || holidays.has(day)) continue;
        const set = portions.get(day) || new Set();
        const half = ['first_half', 'second_half'].includes(leave.leavePortion) ? [leave.leavePortion] : leave.leavePortion === 'half' || leave.halfDay === true ? ['first_half'] : ['first_half', 'second_half'];
        half.forEach(p => set.add(p)); portions.set(day, set);
      }
    }
    return [...portions.values()].reduce((s, set) => s + set.size / 2, 0);
  }
  return ['Casual Leave', 'Sick Leave'].map(name => {
    const monthly = Number(settings.monthlyLeaveAccrual?.[name] ?? (name === 'Casual Leave' ? 13 / 12 : 7 / 12));
    const annual = Number(settings.annualLeaveEntitlements?.[name] || 0);
    const rate = annual > 0 ? annual / 12 : monthly;
    const relevantPenalties = penalties.filter(p => (p.leaveType || 'Casual Leave') === name);
    function balanceThrough(date) {
      if (date < joined) return 0;
      let balance = 0;
      for (let year = joined.getUTCFullYear(); year <= date.getUTCFullYear(); year++) {
        const cap = settings.leaveCarryForwardCaps?.[name]; if (year > joined.getUTCFullYear() && Number.isFinite(cap)) balance = Math.min(balance, cap);
        const from = new Date(Math.max(joined.getTime(), Date.UTC(year, 0, 1))), last = new Date(Math.min(date.getTime(), Date.UTC(year, 11, 31)));
        balance += rate * Math.max(0, completed(last) - completed(new Date(from.getTime() - 86400000)));
        balance -= taken(name, from, last);
        balance -= relevantPenalties.filter(p => p.period?.startsWith(year + '-') && p.period <= key(last).slice(0, 7)).reduce((s, p) => s + Number(p.penaltyDays || 0), 0);
        balance += credits.filter(p=>p.leaveType===name&&p.period?.startsWith(year+'-')&&p.period<=key(last).slice(0,7)).reduce((sum,p)=>sum+Number(p.days||0),0);
      }
      return balance;
    }
    const opening = balanceThrough(previous), due = Math.max(0, completed(end) - completed(previous)) * rate, used = taken(name, start, end), latePenaltyDays = relevantPenalties.filter(p => p.period === period).reduce((s, p) => s + Number(p.penaltyDays || 0), 0), closing = balanceThrough(end);
    return { name, opening: round(opening), due: round(due), taken: used + latePenaltyDays, adjustment: round(closing - (opening + due - used - latePenaltyDays)), latePenaltyDays, latePenaltyUnpaidDays: Math.max(0, latePenaltyDays - Math.max(0, opening + due - used)), unpaid: 0, closing: round(closing) };
  });
}
function payrollCalculation({ salary, snapshot, adjustments = [] }) {
  const policy = attendancePolicy(snapshot.policy || {});
  const slabs = Array.isArray(salary.salarySlabs) ? salary.salarySlabs : [];
  const base = Number(salary.baseMonthlySalary || 0);
  const earnings = [{ label: 'Basic', amount: base, kind: 'earning' }, ...slabs.filter(s => s.kind !== 'deduction').map(s => ({ ...s, amount: Number(s.amount) }))];
  if (!slabs.length && salary.fixedAllowance) earnings.push({ label: 'Fixed allowance', amount: Number(salary.fixedAllowance), kind: 'earning' });
  const grossMonthly = earnings.reduce((s, x) => s + x.amount, 0);
  const divisor = policy.salaryBasis === 'calendar_days' ? snapshot.calendarDays : policy.salaryBasis === 'fixed_days' ? policy.fixedSalaryDays : snapshot.workingDays;
  if (!Number.isFinite(divisor) || divisor <= 0 || !Number.isFinite(grossMonthly) || grossMonthly < 0) throw Error('Salary configuration is invalid');
  const activeBasisDays = policy.salaryBasis === 'calendar_days' ? snapshot.activeCalendarDays : policy.salaryBasis === 'fixed_days' ? Math.min(divisor, snapshot.activeCalendarDays) : snapshot.activeWorkingDays;
  const additionalLop = adjustments.filter(a => a.decision === 'approve_lop').reduce((s, a) => s + Number(a.days || 0), 0);
  const unpaid = Math.max(0, snapshot.unpaidDays + additionalLop);
  if (unpaid > activeBasisDays + 0.001) throw Error('Approved loss-of-pay days exceed the available payable days. Review overlapping deductions.');
  if ([base, ...slabs.map(s=>Number(s.amount)), ...adjustments.map(a=>Number(a.amount||0)), ...adjustments.map(a=>Number(a.days||0))].some(n=>!Number.isFinite(n)||n<0)) throw Error('Salary amounts and adjustment units must be non-negative finite values.');
  const grossPay = round(grossMonthly * activeBasisDays / divisor);
  const rate = grossMonthly / divisor;
  const deductions = [];
  for (const row of snapshot.unpaidBreakdown || []) if (row.days > 0) deductions.push({ category: row.category, description: row.description, dates: row.dates || [], days: row.days, calculationMethod: policy.salaryBasis, rate: round(rate), amount: round(row.days * rate), approvalReference: snapshot.id });
  for (const item of adjustments.filter(a => a.decision === 'approve_lop')) deductions.push({ category: item.category || 'negative_leave_adjustment', description: item.reason, dates: item.dates || [], days: item.days, rate: round(rate), amount: round(item.days * rate), approvalReference: item.id, remarks: item.employeeRemarks || '' });
  const statutory = slabs.filter(s => s.kind === 'deduction');
  if (!slabs.length && salary.monthlyDeduction) statutory.push({ label: 'Other deductions', amount: Number(salary.monthlyDeduction), kind: 'deduction' });
  for (const item of statutory) deductions.push({ category: /provident|\bpf\b/i.test(item.label || '') ? 'provident_fund' : /\besi\b/i.test(item.label || '') ? 'esi' : /tds/i.test(item.label || '') ? 'tds' : 'other_authorized', description: item.label, days: 0, rate: item.amount, calculationMethod: 'configured_salary_component', amount: round(Number(item.amount) * activeBasisDays / divisor) });
  for(const item of adjustments.filter(a=>a.decision==='approve_debit'))deductions.push({category:'authorized_adjustment',description:item.reason,dates:item.dates||[],days:0,rate:0,calculationMethod:'authorized_amount',amount:round(item.amount),approvalReference:item.id,remarks:item.employeeRemarks||''});
  // Round once after adding components; never apply the same leave as both paid leave and LOP.
  const attendanceDeduction = round(unpaid * rate);
  const attendanceLines=deductions.filter(d=>!['configured_salary_component','authorized_amount'].includes(d.calculationMethod));
  if(attendanceLines.length){const correction=round(attendanceDeduction-attendanceLines.reduce((sum,line)=>sum+line.amount,0));attendanceLines.at(-1).amount=round(attendanceLines.at(-1).amount+correction);}
  const otherDeduction = deductions.filter(d => ['configured_salary_component','authorized_amount'].includes(d.calculationMethod)).reduce((s, d) => s + d.amount, 0);
  const reimbursements = adjustments.filter(a => a.decision === 'approve_credit').reduce((s, a) => s + Number(a.amount || 0), 0);
  return { baseMonthlySalary: base, monthlyGross: grossMonthly, monthlyGrossEarnings: grossMonthly, grossPay, monthBasisDays: divisor, activeDays: activeBasisDays, paidBasisDays: Math.max(0, activeBasisDays - unpaid), unpaidLeaveDays: unpaid, presentDays: snapshot.presentDays, salaryBasis: policy.salaryBasis, perDaySalary: round(rate), attendanceDeduction, deductionPay: round(attendanceDeduction + otherDeduction), monthlyDeductions: statutory.reduce((s, x) => s + Number(x.amount), 0), deductions, earningsBreakdown: earnings.map(e => ({ ...e, amount: round(e.amount * activeBasisDays / divisor) })), deductionsBreakdown: deductions.map(d => ({ label: d.description, amount: d.amount, kind: 'deduction' })), reimbursements: round(reimbursements), payrollAdjustment: round(reimbursements), netPay: Math.max(0, round(grossPay - attendanceDeduction - otherDeduction + reimbursements)), salarySlabs: slabs, leaveBalanceSnapshot: snapshot.leaveBalanceSnapshot || [] };
}

const COUNTER_ALIASES = [
  ['copierColor', /\bcop(?:ier|y)\s*[: -]?\s*(?:colou?r|full\s*colou?r)/i],
  ['copierBw', /\bcop(?:ier|y)\s*[: -]?\s*(?:b\s*&\s*w|black\s*(?:&|and)\s*white|mono)/i],
  ['printerColor', /\bprint(?:er)?\s*[: -]?\s*(?:colou?r|full\s*colou?r)/i],
  ['printerBw', /\bprint(?:er)?\s*[: -]?\s*(?:b\s*&\s*w|black\s*(?:&|and)\s*white|mono)/i],
  ['colorTotal', /\b(?:colou?r\s*total|total\s*colou?r|full\s*colou?r)\b/i],
  ['bwTotal', /\b(?:b\s*&\s*w\s*total|total\s*b\s*&\s*w|black\s*(?:&|and)\s*white|black\s*and\s*white|monochrome|mono\s*total)\b/i],
  ['duplex', /\b(?:duplex|double\s*sided)\b/i],
  ['scanner', /\bscan(?:ner|s)?\b/i],
  ['fax', /\bfax\b/i],
  ['a3', /\bA3(?:\s*(?:counter|total|pages))?\b/i],
  ['a4', /\bA4(?:\s*(?:counter|total|pages))?\b/i],
  ['total', /^\s*(?:[■□*]\s*)?(?:total(?:\s*(?:counter|count|pages|impressions))?|meter\s*(?:reading|total)|grand\s*total)\s*[: -]?/i],
];
function normalizeCounterReadings(raw) {
  const source = {};
  if (raw && typeof raw === 'object' && !Array.isArray(raw)) Object.assign(source, raw);
  else if (typeof raw === 'string') {
    for (const part of raw.split(/[;\n\r]+/)) {
      const match = part.match(/^\s*(.*?)\s*[:=]\s*([\d, ]+)\s*$/);
      if (match) source[match[1]] = match[2];
    }
    if (!Object.keys(source).length) {
      const parsed = parseCounterText(raw);
      Object.assign(source, parsed.counters || {});
    }
  }
  const counters = {};
  for (const [label, rawValue] of Object.entries(source)) {
    const value = typeof rawValue === 'number' ? rawValue : /^\s*[\d, ]+\s*$/.test(String(rawValue)) ? Number(String(rawValue).replace(/[ ,]/g, '')) : NaN;
    if (!Number.isSafeInteger(value) || value < 0) continue;
    const key = String(label).trim(), normalized = key.toLowerCase().replace(/[^a-z0-9]+/g, '');
    let field = '';
    if (/^(?:total|totalcounter|totalcount|totalpages|totalimpressions|metertotal|meterreading|grandtotal)$/.test(normalized)) field = 'total';
    else if (/mfpbw(fax|scan)|mfpcolor(fax|scan)|mfpcolour(fax|scan)/.test(normalized)) field = /bw/.test(normalized) ? 'scannerBw' : 'scannerColor';
    else if (/mfpbw/.test(normalized)) field = /prp|other/.test(normalized) ? 'bwOther' : 'bwTotal';
    else if (/mfpcolor|mfpcolour/.test(normalized)) field = /prp|other/.test(normalized) ? 'colorOther' : 'colorTotal';
    else if (/scan|scanner/.test(normalized)) field = 'scanner';
    else if (/fax/.test(normalized)) field = 'fax';
    else if (/duplex|doublesided/.test(normalized)) field = 'duplex';
    else if (/a3/.test(normalized)) field = 'a3';
    else if (/a4/.test(normalized)) field = 'a4';
    else if (/colou?r/.test(normalized)) field = /copier|copy/.test(normalized) ? 'copierColor' : /printer|print/.test(normalized) ? 'printerColor' : 'colorTotal';
    else if (/bw|blackandwhite|blackwhite|monochrome|monototal/.test(normalized)) field = /copier|copy/.test(normalized) ? 'copierBw' : /printer|print/.test(normalized) ? 'printerBw' : 'bwTotal';
    else if (/^(?:copier|copy)$/.test(normalized)) field = 'copierBw';
    else if (/^printer$/.test(normalized)) field = 'printerBw';
    else if (/^[a-z][a-z0-9_]{0,50}$/i.test(key)) field = key;
    if (field) counters[field] = value;
  }
  if (counters.scanner === undefined && (counters.scannerBw !== undefined || counters.scannerColor !== undefined)) counters.scanner = (counters.scannerBw || 0) + (counters.scannerColor || 0);
  return counters;
}
function parseCounterText(raw, { confidence = null, lines = [], templates = [] } = {}) {
  raw = text(raw).slice(0, 100000);
  const rows = raw.replace(/\r/g, '').split('\n').map(s => s.trim()).filter(Boolean);
  const counters = {}, extendedAttributes = {}, fieldConfidence = {}, warnings = [];
  const brand = brandKey(raw);
  const serialMatch = raw.match(/(?:Serial\s*(?:No\.?|Number)?|S\s*\/\s*N|\bS\.?N\.?)\s*[:#-]?\s*([A-Z0-9][A-Z0-9-]{4,31})/i);
  let serialNumber = serialMatch && /\d/.test(serialMatch[1]) ? serialKey(serialMatch[1]) : '';
  if(!serialNumber){
    const label=lines.find(line=>/^(?:Serial\s*(?:No\.?|Number)?|S\s*\/\s*N)\s*[:#.-]*$/i.test(text(line.text))&&line.bounds);
    if(label){const b=label.bounds,cx=b.left+b.width/2,cy=b.top+b.height/2;const candidates=lines.filter(line=>line.bounds&&/^[A-Z0-9][A-Z0-9-]{4,31}$/i.test(text(line.text))&&/\d/.test(line.text)&&line.bounds.left>b.left&&Math.abs(line.bounds.top+line.bounds.height/2-cy-(b.slope||0)*(line.bounds.left+line.bounds.width/2-cx))<Math.max(b.height,line.bounds.height,20)).sort((a,b)=>a.bounds.left-b.bounds.left);if(candidates.length)serialNumber=serialKey(candidates[0].text);}
  }
  const model = rows.map(row => row.match(/(?:Model(?:\s*(?:No\.?|Number))?\s*[:#-]?\s*)([A-Z][A-Z0-9 -]{2,30})/i)?.[1]).find(Boolean)
    || rows.map(row => row.match(/\b(?:BP|MX|AR|IM|MP|SP|M|P)[ -]?(?:C|MC)?\d{2,5}(?:[A-Z]\d{1,4})?[A-Z0-9-]{0,8}\b/i)?.[0]).find(Boolean) || '';
  const number = value => /^\s*[\d, ]{1,18}\s*$/.test(value) ? Number(value.replace(/[, ]/g, '')) : null;
  function nearbyValue(index, row, match) {
    const tail = row.slice(match.index + match[0].length).replace(/^\s*[:=-]?\s*/, '');
    const numeric = tail.match(/(?:^|\s)(\d[\d, ]*)\s*$/)?.[1];
    if (numeric && number(numeric) !== null) return number(numeric);
    const bounds = lines.find(line => text(line.text) === row)?.bounds;
    if (bounds) {
      const alignment = line => Math.abs((line.bounds.top+(line.bounds.height||0)/2)-(bounds.top+(bounds.height||0)/2+(bounds.slope||0)*(line.bounds.left+(line.bounds.width||0)/2-bounds.left-(bounds.width||0)/2)));
      const candidate = lines.filter(line => number(text(line.text)) !== null && line.bounds && line.bounds.left>bounds.left && alignment(line)<Math.max(bounds.height||0,line.bounds.height||0,20)).sort((a,b)=>alignment(a)-alignment(b)||a.bounds.left-b.bounds.left)[0];
      if(candidate)return number(candidate.text);
      const next=lines.find(line=>text(line.text)===rows[index+1]);
      if(next?.bounds&&number(text(next.text))!==null&&next.bounds.top>=bounds.top&&next.bounds.top-bounds.top<Math.max(bounds.height||20,20)*2.5&&Math.abs(next.bounds.left-bounds.left)<Math.max(bounds.width||0,80))return number(next.text);
      return null;
    }
    return rows[index + 1] ? number(rows[index + 1]) : null;
  }
  for (const [i, row] of rows.entries()) {
    let matched = false;
    for (const [key, regex] of COUNTER_ALIASES) {
      const match = regex.exec(row); if (!match) continue;
      const value = nearbyValue(i, row, match);
      if (value !== null && Number.isSafeInteger(value) && value >= 0) {
        if (counters[key] !== undefined && counters[key] !== value) warnings.push('conflicting_' + key);
        else { counters[key] = value; fieldConfidence[key] = confidence === null ? null : Math.min(1, Math.max(0, Number(confidence) > 1 ? Number(confidence) / 100 : Number(confidence))); }
      }
      matched = value !== null; break;
    }
    const pair = row.match(/^([^:]{2,70})\s*:\s*(.{1,160})$/);
    if (pair && !matched) extendedAttributes[pair[1].trim()] = pair[2].trim();
  }
  for (const template of templates.filter(t => t.enabled === true && (t.brand === brand || t.brand === 'ANY') && (!t.model || text(model).toLowerCase().includes(t.model.toLowerCase())))) {
    for (const alias of (template.aliases || []).slice(0, 100)) {
      if (!/^[A-Za-z][A-Za-z0-9_]{0,50}$/.test(alias.key || '') || typeof alias.label !== 'string') continue;
      const label = alias.label.toLowerCase();
      const index = rows.findIndex(row => row.toLowerCase().startsWith(label));
      if (index >= 0) { const value = nearbyValue(index,rows[index],{index:0,0:alias.label}); if (value !== null) counters[alias.key] = value; }
    }
  }
  if (!serialNumber) warnings.push('missing_serial_number');
  if (brand === 'UNIDENTIFIED') warnings.push('manufacturer_unidentified');
  if (!Object.keys(counters).length) warnings.push('no_readable_counter');
  if (serialNumber && /[OIL]/.test(serialNumber)) warnings.push('verify_similar_serial_characters');
  if (confidence !== null && Number(confidence) < (Number(confidence) > 1 ? 85 : 0.85)) warnings.push('low_ocr_confidence');
  if (counters.colorTotal !== undefined && counters.copierColor !== undefined && counters.printerColor !== undefined && counters.colorTotal !== counters.copierColor + counters.printerColor) warnings.push('colour_components_do_not_match_total');
  if (counters.bwTotal !== undefined && counters.copierBw !== undefined && counters.printerBw !== undefined && counters.bwTotal !== counters.copierBw + counters.printerBw) warnings.push('monochrome_components_do_not_match_total');
  const printed=raw.match(/\b(\d{1,2})[ /.-]+([A-Za-z]{3,9}|\d{1,2})[ /.-]+(20\d{2})(?:[ /A-Za-z]*\s+(\d{1,2}):(\d{2}))?/);
  let reportGeneratedAtLocal=null;
  if(printed){const months=['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'];const month=/^\d+$/.test(printed[2])?Number(printed[2]):months.indexOf(printed[2].slice(0,3).toLowerCase())+1;const day=Number(printed[1]),year=Number(printed[3]);if(month>=1&&month<=12&&day>=1&&day<=new Date(Date.UTC(year,month,0)).getUTCDate())reportGeneratedAtLocal=`${year}-${String(month).padStart(2,'0')}-${String(day).padStart(2,'0')}${printed[4]?'T'+printed[4].padStart(2,'0')+':'+printed[5]:''}`;}
  return { reportGeneratedAtLocal, reportTimeZone:'unknown_machine_clock', brand, model: text(model), serialNumber, counters, extendedAttributes, fieldConfidence, ocrConfidence: confidence, originalText: raw, warnings: [...new Set(warnings)], verificationStatus: warnings.length ? 'pending_verification' : 'ready_for_review', derivedCounters: counters.colorTotal !== undefined && counters.bwTotal !== undefined ? { total: counters.colorTotal + counters.bwTotal } : {} };
}
function counterAnomalies(previous, next, { maximumIncrease = 100000, newEpoch = false } = {}) {
  const result = [];
  for (const [key, value] of Object.entries(next)) {
    if (!Number.isSafeInteger(value) || value < 0) { result.push('invalid_' + key); continue; }
    if (typeof previous[key] !== 'number' || newEpoch) continue;
    if (value < previous[key]) result.push('counter_decreased_' + key);
    if (value - previous[key] > maximumIncrease) result.push('unusually_high_' + key);
  }
  if (Object.keys(next).length && Object.entries(next).every(([key, value]) => previous[key] === value)) result.push('duplicate_reading');
  return result;
}
function counterUsage(readings,options={}){
  const ordered=[...readings].filter(r=>r.status==='verified'&&Number.isFinite(Date.parse(r.observedAt))).sort((a,b)=>String(a.machineId).localeCompare(String(b.machineId))||Date.parse(a.observedAt)-Date.parse(b.observedAt));
  const previous=new Map(),periods=new Map(),totals={};
  for(const row of ordered){
    const prior=previous.get(row.machineId);previous.set(row.machineId,row);if(!prior)continue;
    const date=dayKey(row.observedAt);if((options.from&&date<options.from)||(options.through&&date>options.through))continue;
    if(options.engineerUsername&&row.submittedByUsername!==options.engineerUsername)continue;
    let key=date.slice(0,7);
    if(options.groupBy==='day')key=date;
    if(options.groupBy==='year')key=date.slice(0,4);
    if(options.groupBy==='week'){const monday=new Date(date+'T00:00:00Z');monday.setUTCDate(monday.getUTCDate()-(monday.getUTCDay()+6)%7);key='Week of '+monday.toISOString().slice(0,10);}
    if(options.groupBy==='brand')key=brandKey(row.brand);
    if(options.groupBy==='model')key=row.model||'Model not recorded';
    if(options.groupBy==='customer')key=row.customerName||'Organization not recorded';
    if(options.groupBy==='engineer')key=row.submittedByUsername||'Username not recorded';
    const group=periods.get(key)||{period:key,counters:{},observations:0};group.observations++;
    for(const[field,value]of Object.entries(row.counters||{})){
      const old=prior.counters?.[field];if(typeof old!=='number')continue;
      const delta=(row.epoch||0)===(prior.epoch||0)?value-old:row.lifetimeCounters?.[field]!==undefined&&prior.lifetimeCounters?.[field]!==undefined?row.lifetimeCounters[field]-prior.lifetimeCounters[field]:null;
      if(delta!==null&&delta>=0){group.counters[field]=(group.counters[field]||0)+delta;totals[field]=(totals[field]||0)+delta;}
    }periods.set(key,group);
  }
  return {totals,periods:[...periods.values()],verifiedReadings:ordered.length,firstObservedAt:ordered[0]?.observedAt||null,lastObservedAt:ordered.at(-1)?.observedAt||null};
}
module.exports = { IST, text, millis, dayKey, monthKey, digest, serialKey, brandKey, round, attendancePolicy, policyForDate, classifyPunches, monthDays, leaveBalances, payrollCalculation, parseCounterText, normalizeCounterReadings, counterAnomalies, counterUsage };
