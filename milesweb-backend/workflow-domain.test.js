"use strict";
const test = require('node:test');
const assert = require('node:assert/strict');
const d = require('./workflow-domain');
const punch = (date, time) => ({ eventAt: date + 'T' + time + '+05:30' });
test('grace is inclusive, departures are independent, Saturday retains its full-day cutoff', () => {
  const p = { lateArrivalGraceMinutes: 10, earlyDepartureGraceMinutes: 5, independentDepartureGrace: true };
  const on = d.classifyPunches('2026-10-05', punch('2026-10-05', '09:40:00'), punch('2026-10-05', '17:40:00'), p);
  assert.equal(on.late, false); assert.equal(on.early, false);
  const beyond = d.classifyPunches('2026-10-05', punch('2026-10-05', '09:40:01'), punch('2026-10-05', '17:39:59'), p);
  assert.equal(beyond.late, true); assert.equal(beyond.early, true);
  assert.equal(d.classifyPunches('2026-10-03', punch('2026-10-03','09:30:00'), punch('2026-10-03','14:30:00'), {}).portion, 1);
  assert.equal(d.classifyPunches('2026-10-03', punch('2026-10-03','09:30:00'), punch('2026-10-03','14:29:59'), {}).portion, 0.5);
});
test('missing punches, reversed events and approved exemptions need accurate outcomes', () => {
  assert.equal(d.classifyPunches('2026-10-05', punch('2026-10-05','10:00:00'), null, {}).code, 'MO');
  assert.equal(d.classifyPunches('2026-10-05', null, punch('2026-10-05','17:45:00'), {}).code, 'MC');
  assert.equal(d.classifyPunches('2026-10-05', punch('2026-10-05','18:00:00'), punch('2026-10-05','17:45:00'), {}).code, 'REG');
  assert.equal(d.classifyPunches('2026-10-05', punch('2026-10-05','10:00:00'), null, {}, { holiday:true }).late, false);
  assert.equal(d.classifyPunches('2026-10-05', punch('2026-10-05','10:00:00'), null, { exempt: true }).late, false);
});
test('policy versions apply by effective date without rewriting prior dates', () => {
  const versions = [{id:'v1',effectiveDate:'2026-10-01',lateArrivalGraceMinutes:5},{id:'v2',effectiveDate:'2026-10-16',lateArrivalGraceMinutes:15}];
  assert.equal(d.policyForDate('2026-10-15',{},versions).id,'v1');
  assert.equal(d.policyForDate('2026-10-16',{},versions).id,'v2');
});
test('counter extraction supports varied layouts, missing fields, zero and supplemental attributes', () => {
  const parsed = d.parseCounterText('SHARP\nBP-21M42\nS/N:TEST234567\nBlack & White: 123456\nTotal Memory: 1024MB\nLanguage: English');
  assert.equal(parsed.brand,'SHARP'); assert.equal(parsed.model,'BP-21M42'); assert.equal(parsed.serialNumber,'TEST234567');
  assert.equal(parsed.counters.bwTotal,123456); assert.equal(parsed.extendedAttributes['Total Memory'],'1024MB');
  const colour = d.parseCounterText('Serial No: TEST777888\nCopier:Color\n0\nCopier:B & W\n300\nPrinter:Color\n50\nPrinter:B & W\n700\nColor Total\n50\nB & W Total\n1000');
  assert.equal(colour.brand,'UNIDENTIFIED'); assert.equal(colour.counters.copierColor,0); assert.equal(colour.counters.printerBw,700); assert.equal(colour.derivedCounters.total,1050);
  assert.equal(colour.model,''); assert.equal(colour.counters.scanner,undefined);
  assert.ok(colour.warnings.includes('manufacturer_unidentified'));
});
test('uploaded service and machine sheets normalize total, BW, colour and scanner counters',()=>{
  assert.deepEqual(d.normalizeCounterReadings({'MeterTotal':'65003','Meter_MFPBW_CPR':'58248','Meter_MFPColor_CPR':'9215','Meter_MFPBW_Fax':'388','Meter_MFPColor_Fax':'120','Meter_MFPBW_PRP':'12'}),{total:65003,bwTotal:58248,colorTotal:9215,scannerBw:388,scannerColor:120,bwOther:12,scanner:508});
  assert.deepEqual(d.normalizeCounterReadings('Black & White: 65003; Color Total: 9215; Scans: 388'),{bwTotal:65003,colorTotal:9215,scanner:388});
  assert.deepEqual(d.normalizeCounterReadings({total:'',scanner:'-2',fax:'no data'}),{});
});
test('counter totals and reset anomalies never silently overwrite earlier readings', () => {
  const parsed = d.parseCounterText('RICOH\nSerial Number: TEST112233\nCopier:Color 10\nPrinter:Color 20\nColor Total 40');
  assert.ok(parsed.warnings.includes('colour_components_do_not_match_total'));
  assert.ok(d.counterAnomalies({total:500},{total:400}).includes('counter_decreased_total'));
  assert.deepEqual(d.counterAnomalies({total:500},{total:400},{newEpoch:true}),[]);
  assert.ok(d.counterAnomalies({total:500},{total:500}).includes('duplicate_reading'));
});
test('leave balances count cross-month half days, retain negatives and honor carry caps', () => {
  const base = {joining:'2025-01-01',through:'2026-02-28',period:'2026-02',leaves:[{status:'approved',leaveType:'Casual Leave',startDate:'2026-01-31',endDate:'2026-02-02',leavePortion:'first_half'}],penalties:[],holidays:new Set(),settings:{monthlyLeaveAccrual:{'Casual Leave':1,'Sick Leave':0.5},leaveCarryForwardCaps:{'Casual Leave':0,'Sick Leave':0}}};
  const cl = d.leaveBalances(base)[0]; assert.equal(cl.taken,0.5); assert.equal(cl.opening,0.5); assert.equal(cl.closing,1);
  const negative=d.leaveBalances({...base,leaves:[],penalties:[{period:'2026-02',penaltyDays:4}]})[0]; assert.equal(negative.closing,-2);
});
test('payroll uses approved days once, separates credits and configured deductions', () => {
  const snapshot={id:'test_2026-10',policy:{salaryBasis:'working_days'},calendarDays:31,activeCalendarDays:31,workingDays:27,activeWorkingDays:27,presentDays:19,unpaidDays:4,unpaidBreakdown:[{category:'unpaid_leave',description:'Approved unpaid leave',days:4,dates:[]}]};
  const calc=d.payrollCalculation({salary:{baseMonthlySalary:27000,salarySlabs:[]},snapshot,adjustments:[]});
  assert.equal(calc.netPay,23000); assert.equal(calc.paidBasisDays,23); assert.equal(calc.attendanceDeduction,4000);
  assert.equal(d.payrollCalculation({salary:{baseMonthlySalary:27000},snapshot,adjustments:[{decision:'carry_forward',days:3}]}).netPay,23000);
  assert.equal(d.payrollCalculation({salary:{baseMonthlySalary:27000},snapshot,adjustments:[{decision:'approve_lop',days:1,reason:'Approved negative balance',id:'a'}]}).netPay,22000);
  assert.equal(d.payrollCalculation({salary:{baseMonthlySalary:27000},snapshot,adjustments:[{decision:'approve_credit',amount:500}]}).netPay,23500);
});
test('IST date boundaries and image fingerprints are stable',()=>{
  assert.equal(d.dayKey('2026-10-01T19:00:00Z'),'2026-10-02');
  assert.equal(d.serialKey(' ab 12-34 '),'AB12-34');
  assert.equal(d.digest(Buffer.from('abc')),'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
});

test('loss of pay cannot exceed the available payable days or produce negative deduction lines',()=>{
 const snapshot={id:'synthetic',policy:{salaryBasis:'working_days'},calendarDays:31,activeCalendarDays:31,workingDays:27,activeWorkingDays:27,unpaidDays:26,unpaidBreakdown:[{days:26,category:'absence',description:'Approved absence'}]};
 assert.throws(()=>d.payrollCalculation({salary:{baseMonthlySalary:27000},snapshot,adjustments:[{decision:'approve_lop',days:2}]}),/exceed/);
});

test('OCR geometry links separated serial labels and counters without taking values from unrelated rows',()=>{
 const lines=[{text:'Serial No.:',bounds:{left:10,top:100,width:110,height:20,slope:0}},{text:'TEST-61-001',bounds:{left:250,top:100,width:120,height:20}},{text:'Printer:Color',bounds:{left:10,top:200,width:110,height:20,slope:0}},{text:'1234',bounds:{left:250,top:200,width:70,height:20}},{text:'Fax',bounds:{left:10,top:500,width:30,height:20}}];
 const result=d.parseCounterText(lines.map(l=>l.text).join('\n'),{lines});assert.equal(result.serialNumber,'TEST-61-001');assert.equal(result.counters.printerColor,1234);assert.equal(result.counters.fax,undefined);
});

test('all configured grace boundaries are inclusive to the second and departure uses its own grace',()=>{
 const clock=n=>String(Math.floor(n/60)).padStart(2,'0')+':'+String(n%60).padStart(2,'0');
 for(const grace of [0,5,15,30]){const policy={lateArrivalGraceMinutes:grace,earlyDepartureGraceMinutes:grace,independentDepartureGrace:true};const boundary=d.classifyPunches('2026-10-05',punch('2026-10-05',clock(570+grace)+':00'),punch('2026-10-05',clock(1065-grace)+':00'),policy);assert.equal(boundary.late,false);assert.equal(boundary.early,false);const beyond=d.classifyPunches('2026-10-05',punch('2026-10-05',clock(570+grace)+':01'),punch('2026-10-05',clock(1064-grace)+':59'),policy);assert.equal(beyond.late,true);assert.equal(beyond.early,true);}
});


test('month-end joining anniversaries credit leave on the last day of shorter months',()=>{
 const result=d.leaveBalances({joining:'2026-01-31',through:'2026-02-28',period:'2026-02',leaves:[],penalties:[],holidays:new Set(),settings:{monthlyLeaveAccrual:{'Casual Leave':1,'Sick Leave':0}}});
 assert.equal(result.find(r=>r.name==='Casual Leave').due,1);
});
