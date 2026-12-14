"use strict";
if(process.env.FSM_ISOLATED_TEST!=='1')throw Error('Explicit isolated-test mode required');
process.env.FIRESTORE_EMULATOR_HOST='127.0.0.1:8080';process.env.FIREBASE_AUTH_EMULATOR_HOST='127.0.0.1:9099';
const sdk=require('node:module').createRequire(require('node:path').resolve(__dirname,'../milesweb-backend/package.json'));
sdk('firebase-admin/app').initializeApp({projectId:'ech-el-bee-fsm'});const{getFirestore,Timestamp}=sdk('firebase-admin/firestore'),db=getFirestore();
const c=require('../milesweb-backend/workflow-common').createWorkflowContext({db,config:{testMode:true}}),attendance=require('../milesweb-backend/attendance-workflows').createAttendanceWorkflows(c),admin={uid:'qa61_admin',token:{}};
(async()=>{
 for(const uid of ['qa61_engineer','qa61_second']){
  const key=uid+'_2026-10',existing=await db.doc('payrollEntries/'+key).get();
  if(['processed','paid'].includes(existing.get('status'))){console.log(JSON.stringify({employee:uid,existing:true,netPay:existing.get('netPay')}));continue;}
  const batch=db.batch();
  for(const day of c.monthDays('2026-10')){
   const weekday=new Date(day+'T12:00:00Z').getUTCDay();if(weekday===0)continue;
   if(uid==='qa61_second'&&['01','02','03','05','06','07','08','09'].includes(day.slice(8))){batch.set(db.doc('leaveRequests/qa61_oct_'+day),{userId:uid,status:'approved',leaveType:Number(day.slice(8))<=5?'Casual Leave':'Unpaid Leave',startDate:day,endDate:day,createdAt:Timestamp.now(),updatedAt:Timestamp.now()});continue;}
   for(const[type,time]of [['checkIn','09:30:00'],['checkOut',weekday===6?'14:30:00':'17:45:00']])batch.set(db.doc('attendance/'+uid+'_'+day+'_'+(type==='checkIn'?'in':'out')),{userId:uid,eventType:type,workDate:day,eventAt:Timestamp.fromDate(new Date(day+'T'+time+'+05:30')),createdAt:Timestamp.now()});
  }
  await batch.commit();
  const month=await attendance.monthly(uid,'2026-10');if(month.pendingMandatoryReviews)throw Error('Synthetic attendance unexpectedly needs review');
  await attendance.actions.approveAttendanceMonth({auth:admin,data:{userId:uid,period:'2026-10',inputHash:month.inputHash}});
  const preview=await attendance.actions.previewApprovedPayroll({auth:admin,data:{userId:uid,period:'2026-10'}});
  const result=await attendance.actions.finalizeApprovedPayroll({auth:admin,data:{userId:uid,period:'2026-10',calculationHash:preview.calculation.calculationHash}});
  const expected=uid==='qa61_engineer'?27000:23000;if(result.payroll.netPay!==expected)throw Error('Synthetic acceptance payroll differs from expected result');
  console.log(JSON.stringify({employee:uid,netPay:result.payroll.netPay,unpaidDays:result.payroll.unpaidLeaveDays,isolated:true}));
 }
 await attendance.actions.setEmployeeWebAccess({auth:admin,data:{userId:'qa61_engineer',enabled:true}});
 await db.terminate();
})().catch(e=>{console.error(e.code||e.message);process.exitCode=1;});
