"use strict";
const {test,before}=require('node:test');
const assert=require('node:assert/strict');
if(!process.env.FIRESTORE_EMULATOR_HOST || process.env.GCLOUD_PROJECT!=='demo-echelbee-location-rules') throw Error('Demo emulator required');
const {initializeApp}=require('firebase-admin/app');initializeApp();
const {getFirestore,Timestamp}=require('firebase-admin/firestore');const db=getFirestore();
const {createWorkflowContext}=require('./workflow-common');const {createAttendanceWorkflows}=require('./attendance-workflows');const {createMachineWorkflows}=require('./machine-workflows');
const c=createWorkflowContext({db,authApi:{createCustomToken:async()=> 'synthetic-token'}}),attendance=createAttendanceWorkflows(c),machine=createMachineWorkflows(c);
const prefix='wf_'+Date.now(),admin=prefix+'_admin',a=prefix+'_a',b=prefix+'_b';
const auth=uid=>({uid,token:{fsmSession:'synthetic-session',firebase:{sign_in_provider:'password'}}});
before(async()=>{
  await db.doc('users/'+admin).set({username:'test_admin',fullName:'Synthetic Administrator',accountStatus:'active',role:'admin'});
  await db.doc('appSettings/organization').set({workStartMinute:570,workEndMinute:1065,saturdayEndMinute:870,lateArrivalGraceMinutes:0,monthlyLeaveAccrual:{'Casual Leave':13/12,'Sick Leave':7/12}});
  for(const uid of [a,b]){
    await db.doc('users/'+uid).set({username:uid===a?'test_a':'test_b',fullName:uid===a?'Synthetic A':'Synthetic B',employeeId:uid===a?'TEST-A':'TEST-B',accountStatus:'active',role:'employee',dateOfJoining:'2026-01-01',isDeleted:false});
    await db.doc('activeEmployeeSessions/'+uid).set({sessionId:'synthetic-session',status:'active'});
    await db.collection('salaryRecords').add({userId:uid,baseMonthlySalary:27000,effectiveFrom:'2026-01-01',salarySlabs:[]});
    for(const day of c.monthDays('2026-10')){
      if(new Date(day+'T12:00:00Z').getUTCDay()===0)continue;
      if(uid===b&&['01','02','03','05','06','07','08','09'].includes(day.slice(8))){await db.collection('leaveRequests').add({userId:uid,status:'approved',leaveType:Number(day.slice(8))<=5?'Casual Leave':'Unpaid Leave',startDate:day,endDate:day});continue;}
      for(const [type,time]of [['checkIn','09:30:00'],['checkOut',new Date(day+'T12:00:00Z').getUTCDay()===6?'14:30:00':'17:45:00']])await db.doc(`attendance/${uid}_${day}_${type==='checkIn'?'in':'out'}`).set({userId:uid,workDate:day,eventType:type,eventAt:Timestamp.fromDate(new Date(day+'T'+time+'+05:30')),createdAt:Timestamp.now()});
    }
  }
});
test('unapproved payroll is blocked per employee; approved attendance finalizes once and preserves net salary',async()=>{
  await assert.rejects(attendance.actions.finalizeApprovedPayroll({auth:auth(admin),data:{userId:a,period:'2026-10'}}),/approval is pending/);
  for(const uid of [a,b]){
    const month=await attendance.monthly(uid,'2026-10');assert.equal(month.pendingMandatoryReviews,0);
    await attendance.actions.approveAttendanceMonth({auth:auth(admin),data:{userId:uid,period:'2026-10',inputHash:month.inputHash}});
    const preview=await attendance.actions.previewApprovedPayroll({auth:auth(admin),data:{userId:uid,period:'2026-10'}});
    const result=await attendance.actions.finalizeApprovedPayroll({auth:auth(admin),data:{userId:uid,period:'2026-10',calculationHash:preview.calculation.calculationHash}});
    assert.equal(result.payroll.netPay,uid===a?27000:23000);
    assert.equal(result.payroll.unpaidLeaveDays,uid===a?0:4);
    await assert.rejects(attendance.actions.finalizeApprovedPayroll({auth:auth(admin),data:{userId:uid,period:'2026-10'}}),/already finalized/);
    await assert.rejects(attendance.actions.reopenAttendanceMonth({auth:auth(admin),data:{userId:uid,period:'2026-10',reason:'Test reopen attempt'}}),/cannot be reopened/);
  }
  await assert.rejects(attendance.actions.employeeDeductions({auth:auth(a),data:{userId:b}}),/own records/);
  const own=await attendance.actions.employeeDeductions({auth:auth(a),data:{}});assert.equal(own.entries.length,1);
});
test('web access defaults off and enabling it never changes the native session',async()=>{
  const data={deviceId:'a'.repeat(64),proof:'b'.repeat(64)};
  await assert.rejects(attendance.actions.claimEmployeeWeb({auth:auth(a),data}),/not enabled web access/);
  await attendance.actions.setEmployeeWebAccess({auth:auth(admin),data:{userId:a,enabled:true}});
  const web=await attendance.actions.claimEmployeeWeb({auth:auth(a),data});assert.ok(web.sessionId);
  await attendance.actions.setEmployeeWebAccess({auth:auth(admin),data:{userId:a,enabled:false}});
  assert.equal((await db.doc('activeEmployeeSessions/'+a).get()).get('sessionId'),'synthetic-session');
  assert.equal((await db.doc('employeeWebSessions/'+a).get()).exists,false);
});
test('provisional machines, counter retries, duplicate identities and immutable reset history work together',async()=>{
  const created=await machine.actions.machineUpsert({auth:auth(a),data:{machine:{brand:'UNIDENTIFIED',serialNumber:prefix+'-001',customerName:''}}});
  const submitted=await machine.actions.counterSubmit({auth:auth(a),data:{idempotencyKey:'counter_one',machine:{id:created.machineId},counters:{total:100},originalText:'Total: 100'}});
  const duplicate=await machine.actions.counterSubmit({auth:auth(a),data:{idempotencyKey:'counter_one',machine:{id:created.machineId},counters:{total:999}}});assert.equal(duplicate.submissionId,submitted.submissionId);
  await machine.actions.counterReview({auth:auth(admin),data:{machineId:created.machineId,counterId:submitted.submissionId,decision:'verified',reason:'Photo reading confirmed',acknowledgeAnomalies:true}});
  const lower=await machine.actions.counterSubmit({auth:auth(a),data:{idempotencyKey:'counter_two',machine:{id:created.machineId},counters:{total:20}}});
  await assert.rejects(machine.actions.counterReview({auth:auth(admin),data:{machineId:created.machineId,counterId:lower.submissionId,decision:'verified',reason:'Lower reading',acknowledgeAnomalies:true}}),/new counter epoch/);
  await machine.actions.counterReview({auth:auth(admin),data:{machineId:created.machineId,counterId:lower.submissionId,decision:'verified',reason:'Documented replacement board',acknowledgeAnomalies:true,newEpoch:true}});
  const details=await machine.actions.machineDetails({auth:auth(a),data:{machineId:created.machineId}});assert.equal(details.counters.length,2);assert.equal(details.machine.counterEpoch,1);assert.equal(details.machine.lifetimeCounters.total,120);
  await assert.rejects(machine.actions.machineDetails({auth:auth(b),data:{machineId:created.machineId}}),/not assigned/);
  const same=await machine.actions.machineUpsert({auth:auth(admin),data:{machine:{brand:'UNIDENTIFIED',serialNumber:prefix+'-001'}}});assert.equal(same.machineId,created.machineId);
});

test('locked attendance prevents leave mutation and rejects changed payroll inputs',async()=>{
  const person=prefix+'_locked';await db.doc('users/'+person).set({username:'locked_synthetic',fullName:'Synthetic locked',role:'employee',accountStatus:'active',dateOfJoining:'2026-10-31'});
  const day='2026-10-31';for(const[type,time]of [['checkIn','09:30:00'],['checkOut','14:30:00']])await db.doc(`attendance/${person}_${day}_${type==='checkIn'?'in':'out'}`).set({userId:person,workDate:day,eventType:type,eventAt:Timestamp.fromDate(new Date(day+'T'+time+'+05:30'))});
  await db.collection('salaryRecords').add({userId:person,baseMonthlySalary:27000,effectiveFrom:'2026-01-01'});
  const summary=await attendance.monthly(person,'2026-10');await attendance.actions.approveAttendanceMonth({auth:auth(admin),data:{userId:person,period:'2026-10',inputHash:summary.inputHash}});
  const leave=await db.collection('leaveRequests').add({userId:person,startDate:day,endDate:day,status:'pending',leaveType:'Casual Leave'});
  await assert.rejects(attendance.actions.reviewLeaveRequest({auth:auth(admin),data:{id:leave.id,status:'approved',reason:'Synthetic change'}}),/locked attendance/);
  await db.doc(`attendance/${person}_${day}_out`).update({eventAt:Timestamp.fromDate(new Date(day+'T15:00:00+05:30'))});
  await assert.rejects(attendance.actions.finalizeApprovedPayroll({auth:auth(admin),data:{userId:person,period:'2026-10'}}),/changed after approval/);
});
test('machine merge rejects cross-brand histories and repeated merges do not duplicate audit events',async()=>{
 const ricoh=await machine.actions.machineUpsert({auth:auth(admin),data:{machine:{brand:'RICOH',serialNumber:prefix+'-RIC',model:'IM C3010'}}});
 const sharp=await machine.actions.machineUpsert({auth:auth(admin),data:{machine:{brand:'SHARP',serialNumber:prefix+'-SHA',model:'BP-20M31'}}});
 await assert.rejects(machine.actions.machineMerge({auth:auth(admin),data:{sourceId:ricoh.machineId,targetId:sharp.machineId,reason:'Synthetic conflict test'}}),/cannot be merged/);
 const unknown=await machine.actions.machineUpsert({auth:auth(admin),data:{machine:{brand:'UNIDENTIFIED',serialNumber:prefix+'-TMP'}}});
 const input={sourceId:unknown.machineId,targetId:ricoh.machineId,reason:'Verified provisional identity belongs to registered machine'};
 await machine.actions.machineMerge({auth:auth(admin),data:input});const first=(await db.collection('machines/'+ricoh.machineId+'/timeline').get()).size;
 await machine.actions.machineMerge({auth:auth(admin),data:input});assert.equal((await db.collection('machines/'+ricoh.machineId+'/timeline').get()).size,first);
});

test('machine directory consolidates legacy duplicate serials and preserves their service history',async()=>{
 const serial=prefix+'-LEGACY-DUP',complete=prefix+'_legacy_complete',duplicate=prefix+'_legacy_duplicate';
 await db.doc('machines/'+complete).set({brand:'SHARP',machineMake:'SHARP',model:'BP-20M31',serialNumber:serial,customerName:'Synthetic Machine Organization',organizationName:'Synthetic Machine Organization',siteAddress:'Jaipur',verificationStatus:'verified',isDeleted:false,createdAt:Timestamp.fromDate(new Date('2025-01-01T00:00:00Z'))});
 await db.doc('machines/'+duplicate).set({brand:'SHARP',machineMake:'SHARP',model:'BP-20M31',serialNumber:serial,customerName:'Synthetic Machine Organization',organizationName:'Synthetic Machine Organization',isDeleted:false,createdAt:Timestamp.fromDate(new Date('2025-02-01T00:00:00Z'))});
 await db.doc(`machines/${duplicate}/serviceHistory/legacy_service`).set({type:'service_call',performedAt:'2026-01-01'});
 const directory=await machine.actions.machineDirectory({auth:auth(admin),data:{pageSize:500}});
 assert.equal(directory.rows.filter(row=>row.serialNumber===serial).length,1);
 assert.equal((await db.doc('machines/'+duplicate).get()).get('mergedInto'),complete);
 const history=await db.collection('machines/'+complete+'/serviceHistory').get();
 assert.ok(history.docs.some(row=>row.get('mergedFromMachineId')===duplicate));
});

test('carry-forward groups span months once and a waiver reverses the linked leave ledger',async()=>{
 const uid=prefix+'_carry';await db.doc('users/'+uid).set({username:'synthetic_carry',fullName:'Synthetic Carry',role:'employee',accountStatus:'active',dateOfJoining:'2026-01-01'});await db.doc('appSettings/organization').set({countingMode:'carry_forward'},{merge:true});
 for(const day of ['2026-09-28','2026-09-29','2026-10-01'])for(const[type,time]of [['checkIn','09:40:00'],['checkOut','17:45:00']])await db.doc(`attendance/${uid}_${day}_${type==='checkIn'?'in':'out'}`).set({userId:uid,workDate:day,eventType:type,eventAt:Timestamp.fromDate(new Date(day+'T'+time+'+05:30'))});
 const month=await attendance.monthly(uid,'2026-10');assert.equal(month.lateCarryForwardCount,2);assert.equal(month.proposedLeaveDays,1);await attendance.reconcileLateProposals({uid,username:'synthetic_carry',fullName:'Synthetic Carry'},month);
 const requests=await c.getByUser('lateArrivalPenaltyRequests',uid);assert.equal(requests.length,1);assert.equal(requests[0].lateDates.length,3);
 await attendance.actions.reviewLateDeduction({auth:auth(admin),data:{id:requests[0].id,decision:'approved',reason:'Synthetic policy approval'}});
 await attendance.reconcileLateProposals({uid,username:'synthetic_carry'},await attendance.monthly(uid,'2026-10'));assert.equal((await c.getByUser('lateArrivalPenaltyRequests',uid)).length,1);
 await attendance.actions.reviewAttendanceViolation({auth:auth(admin),data:{userId:uid,date:'2026-09-28',decision:'waive',reason:'Approved prior-month exemption'}});
 assert.equal((await c.getByUser('latePenaltyReversals',uid)).length,1);assert.equal((await attendance.monthly(uid,'2026-10')).approvedLeaveDeductionDays,0);
});


test('bulk approval preserves individual stale-record and mandatory-review gates',async()=>{
 const good=prefix+'_bulk_good',bad=prefix+'_bulk_bad';
 for(const uid of [good,bad]){await db.doc('users/'+uid).set({username:uid===good?'bulk_good':'bulk_bad',fullName:'Synthetic bulk employee',role:'employee',accountStatus:'active',dateOfJoining:'2026-10-31'});}
 for(const[type,time]of [['checkIn','09:30:00'],['checkOut','14:30:00']])await db.doc(`attendance/${good}_2026-10-31_${type==='checkIn'?'in':'out'}`).set({userId:good,workDate:'2026-10-31',eventType:type,eventAt:Timestamp.fromDate(new Date('2026-10-31T'+time+'+05:30'))});
 const months=await Promise.all([good,bad].map(uid=>attendance.monthly(uid,'2026-10')));
 const result=await attendance.actions.bulkApproveAttendanceMonths({auth:auth(admin),data:{period:'2026-10',employees:months.map(m=>({userId:m.userId,inputHash:m.inputHash})),reason:'Synthetic independent bulk approval'}});
 assert.equal(result.results.find(r=>r.userId===good).approved,true);assert.equal(result.results.find(r=>r.userId===bad).approved,false);
 assert.equal((await db.doc('monthlyAttendance/'+bad+'_2026-10').get()).exists,false);
 await assert.rejects(attendance.actions.bulkApproveAttendanceMonths({auth:auth(a),data:{period:'2026-10',employees:[],reason:'Unauthorized test'}}),/Administrator/);
});

test('two approved leave halves combine without introducing false absence',async()=>{
 const uid=prefix+'_halves';await db.doc('users/'+uid).set({username:'two_halves',fullName:'Synthetic Half Days',role:'employee',accountStatus:'active',dateOfJoining:'2026-10-31'});
 for(const portion of ['first_half','second_half'])await db.collection('leaveRequests').add({userId:uid,startDate:'2026-10-31',endDate:'2026-10-31',leaveType:'Casual Leave',leavePortion:portion,status:'approved'});
 const month=await attendance.monthly(uid,'2026-10');assert.equal(month.unpaidDays,0);assert.equal(month.approvedPaidLeaveDays,1);assert.equal(month.days.at(-1).portion,1);
});


test('overdue work and held-leave notices are durable and duplicate-safe',async()=>{
 const events=require('./workflow-events').createWorkflowEvents(c,{attendance,machines:machine});
 const ref=db.doc('serviceCalls/'+prefix+'_overdue');await ref.set({status:'assigned',workType:'service',serviceCallNumber:'SYNTHETIC-SC',customerName:'Synthetic Customer',dueAt:Timestamp.fromMillis(Date.now()-3600000),updatedAt:Timestamp.now()});
 await events.tick();await events.tick();
 const notices=(await db.collection('notifications').where('category','==','work_escalation').get()).docs.filter(d=>d.get('payload.workOrderId')===ref.id);assert.equal(notices.length,1);assert.equal(notices[0].get('emailTo'),'support@echelbee.in');
 const held={userId:a,status:'held',leaveType:'Casual Leave',startDate:'2026-12-20',endDate:'2026-12-20',updatedAt:Timestamp.now()};
 const event={params:{id:prefix+'_held'},data:{after:{data:()=>held}}};await events.leave(event);await events.leave(event);
 assert.equal((await db.collection('notifications').where('userId','==',a).where('category','==','leave_held').get()).size,1);
});


test('waived or paid negative leave is settled once and cannot be deducted again next month',async()=>{
 await db.doc('appSettings/organization').set({monthlyLeaveAccrual:{'Casual Leave':0,'Sick Leave':0}},{merge:true});
 for(const decision of ['waive','approve_lop']){
  const uid=prefix+'_negative_'+decision;
  await db.doc('users/'+uid).set({username:'negative_'+decision,fullName:'Synthetic Negative Leave',employeeId:'NEG-'+decision,role:'employee',accountStatus:'active',dateOfJoining:'2026-10-31'});
  await db.collection('salaryRecords').add({userId:uid,baseMonthlySalary:27000,effectiveFrom:'2026-01-01'});
  await db.collection('leaveRequests').add({userId:uid,startDate:'2026-10-31',endDate:'2026-10-31',leaveType:'Casual Leave',status:'approved'});
  let month=await attendance.monthly(uid,'2026-10');assert.equal(month.negativeLeaveBalance,-1);
  await assert.rejects(attendance.actions.approveAttendanceMonth({auth:auth(admin),data:{userId:uid,period:'2026-10',inputHash:month.inputHash}}),/negative leave/);
  await attendance.actions.decidePayrollDeduction({auth:auth(admin),data:{userId:uid,period:'2026-10',decision,days:1,reason:'Synthetic authorized negative leave decision'}});
  month=await attendance.monthly(uid,'2026-10');await attendance.actions.approveAttendanceMonth({auth:auth(admin),data:{userId:uid,period:'2026-10',inputHash:month.inputHash}});
  const preview=await attendance.actions.previewApprovedPayroll({auth:auth(admin),data:{userId:uid,period:'2026-10'}});
  const final=await attendance.actions.finalizeApprovedPayroll({auth:auth(admin),data:{userId:uid,period:'2026-10',calculationHash:preview.calculation.calculationHash}});
  assert.equal(final.payroll.netPay,decision==='waive'?1000:0);
  assert.equal((await c.getByUser('leaveAdjustmentLedger',uid)).length,1);
  assert.equal((await attendance.monthly(uid,'2026-11')).negativeLeaveBalance,0);
 }
});


test('machine bulk import preserves missing identities, raw fields and retries without duplicates',async()=>{
 const data={batchId:'a'.repeat(64),offset:0,rows:[{brand:'SHARP',serialNumber:'BULK-TEST-001',model:'BP-20M31',customerName:'Synthetic Import Organization',serviceMode:'AMC',importOriginalColumns:{'Unknown printed field':'Preserve this'}},{customerName:'Synthetic provisional import'}]};
 const first=await machine.actions.machineBulkImport({auth:auth(admin),data});assert.equal(first.results.filter(r=>r.saved).length,2);
 const retry=await machine.actions.machineBulkImport({auth:auth(admin),data});assert.deepEqual(retry.results.map(r=>r.machineId),first.results.map(r=>r.machineId));
 const record=await machine.actions.machineDetails({auth:auth(admin),data:{machineId:first.results[0].machineId}});assert.equal(record.machine.serviceMode,'amc');assert.equal(record.imports[0].originalInput.importOriginalColumns['Unknown printed field'],'Preserve this');
 await assert.rejects(machine.actions.machineBulkImport({auth:auth(a),data}),/Administrator/);
});

test('complete website service requests register one machine and retain additional contacts',async()=>{
 const serial=prefix+'-WEB-SERVICE-MACHINE';
 const makeWork=(contactPerson,customerPhone,machineBrand='SHARP',department='')=>({source:'website_service_form',workType:'service',status:'unassigned',customerName:'Synthetic Website Organization',organizationName:'Synthetic Website Organization',address:'12 Synthetic Road, Jaipur',location:'Jaipur',contactPerson,customerPhone,machineBrand,machineModel:'BP-20M31',machineSerialNumber:serial,department,customerEmail:'',updatedAt:Timestamp.now()});
 const firstRef=db.doc('serviceCalls/'+prefix+'_website_service_one'),first=makeWork('Synthetic Reporter One','+911234567890','SHARP','Facilities');
 await firstRef.set(first);await machine.indexWorkOrder({params:{id:firstRef.id},data:{after:{data:()=>first,ref:firstRef}}});
 const firstLinked=(await firstRef.get()).get('machineId');assert.ok(firstLinked);
 const secondRef=db.doc('serviceCalls/'+prefix+'_website_service_two'),second=makeWork('Synthetic Reporter Two','+919876543210');
 await secondRef.set(second);await machine.indexWorkOrder({params:{id:secondRef.id},data:{after:{data:()=>second,ref:secondRef}}});
 const secondLinked=(await secondRef.get()).get('machineId');assert.equal(secondLinked,firstLinked);
 const record=(await db.doc('machines/'+firstLinked).get()).data();
 assert.equal(record.serialNumber,serial);
 assert.equal(record.department,'Facilities');
 assert.deepEqual(record.contactPersons.map(person=>person.name).sort(),['Synthetic Reporter One','Synthetic Reporter Two']);
 assert.equal(record.contactPersons.length,2);
 const crossMakeDuplicate=await machine.actions.machineUpsert({auth:auth(admin),data:{machine:{brand:'RICOH',serialNumber:serial,customerName:'Synthetic Website Organization'}}});assert.equal(crossMakeDuplicate.machineId,firstLinked);
 const incomplete=makeWork('Synthetic Reporter Three','+911112223334');delete incomplete.location;
 const incompleteRef=db.doc('serviceCalls/'+prefix+'_website_service_incomplete');await incompleteRef.set(incomplete);
 await machine.indexWorkOrder({params:{id:incompleteRef.id},data:{after:{data:()=>incomplete,ref:incompleteRef}}});
 assert.equal((await incompleteRef.get()).get('machineId'),undefined);
});

test('website service call creates a machine with make alone when model and serial are omitted',async()=>{
 const work={source:'website_service_form',workType:'service',status:'unassigned',customerName:'Synthetic Make Only Organization',organizationName:'Synthetic Make Only Organization',address:'19 Synthetic Road, Jaipur',location:'Jaipur',contactPerson:'Synthetic Make Only Contact',customerPhone:'+919111222333',machineMake:'RICOH',machineModel:'',machineSerialNumber:'',description:'Synthetic intake without optional identity fields',updatedAt:Timestamp.now()};
 const ref=db.doc('serviceCalls/'+prefix+'_website_make_only');await ref.set(work);
 await machine.indexWorkOrder({params:{id:ref.id},data:{after:{data:()=>work,ref}}});
 const linked=(await ref.get()).get('machineId');assert.ok(linked);
 const record=(await db.doc('machines/'+linked).get()).data();
 assert.equal(record.machineMake,'RICOH');assert.equal(record.model,'');assert.equal(record.serialNumber,'');
 assert.equal(record.organizationName,'Synthetic Make Only Organization');
 assert.equal(record.contactPersons[0].name,'Synthetic Make Only Contact');
 const history=await db.doc('machines/'+linked).collection('timeline').get();assert.equal(history.size,2);assert.ok(history.docs.some(row=>row.get('workOrderId')===ref.id));
 const noMake={...work,customerName:'Synthetic Missing Make Organization',organizationName:'Synthetic Missing Make Organization',contactPerson:'Synthetic Missing Make Contact',customerPhone:'+919111222334',location:'Jaipur'};delete noMake.machineMake;
 const noMakeRef=db.doc('serviceCalls/'+prefix+'_website_missing_make');await noMakeRef.set(noMake);
 await machine.indexWorkOrder({params:{id:noMakeRef.id},data:{after:{data:()=>noMake,ref:noMakeRef}}});
 assert.equal((await noMakeRef.get()).get('machineId'),undefined);
});


test('overlapping approved leave remains visible for review and blocks month approval',async()=>{
 const uid=prefix+'_overlap';await db.doc('users/'+uid).set({username:'synthetic_overlap',fullName:'Synthetic Overlap',role:'employee',accountStatus:'active',dateOfJoining:'2026-10-31'});
 for(const type of ['Casual Leave','Unpaid Leave'])await db.collection('leaveRequests').add({userId:uid,startDate:'2026-10-31',endDate:'2026-10-31',leaveType:type,status:'approved'});
 const month=await attendance.monthly(uid,'2026-10');assert.ok(month.days.at(-1).leaveConflict);assert.equal(month.pendingMandatoryReviews,1);
 await assert.rejects(attendance.actions.approveAttendanceMonth({auth:auth(admin),data:{userId:uid,period:'2026-10',inputHash:month.inputHash}}),/discrepancies/);
});

test('counter verification completes its queue item and cannot be bypassed by queue status editing',async()=>{
 const created=await machine.actions.machineUpsert({auth:auth(admin),data:{machine:{brand:'RICOH',model:'IM C3010',serialNumber:prefix+'-QUEUE',customerName:'Synthetic Queue Customer',confirmVerifiedChange:true,reason:'Synthetic verified master'}}});
 const reading=await machine.actions.counterSubmit({auth:auth(admin),data:{idempotencyKey:'queue-reading',machine:{id:created.machineId},counters:{total:123},originalText:'RICOH Total 123'}});
 const ref=db.doc('machineReviewQueue/counter_'+reading.submissionId);assert.equal((await ref.get()).get('status'),'pending');
 await assert.rejects(machine.actions.reviewMachineConflict({auth:auth(admin),data:{id:ref.id,status:'completed',reason:'Attempt to bypass verification'}}),/verify or reject/);
 await machine.actions.counterReview({auth:auth(admin),data:{machineId:created.machineId,counterId:reading.submissionId,decision:'verified',reason:'Synthetic reading checked',acknowledgeAnomalies:true}});
 assert.equal((await ref.get()).get('status'),'completed');assert.equal((await db.doc('machines/'+created.machineId).get()).get('needsReview'),false);
});
