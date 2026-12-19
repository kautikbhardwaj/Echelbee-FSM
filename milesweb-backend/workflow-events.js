"use strict";
function createWorkflowEvents(c, { attendance, machines }) {
  let timer;
  async function administrators(category, title, message, eventId, employee = {}, payload = {}, email = false) {
    const admins = await c.db.collection('users').where('role','==','admin').where('accountStatus','==','active').get();
    let emailed = false;
    for (const doc of admins.docs.filter(d => !d.get('isDeleted'))) {
      await c.notification({ recipientUid: doc.id, employee, category, title, message, eventId, severity:title.toLowerCase().includes('resolved')?'resolved':'warning', payload, emailTo: email && !emailed ? 'support@echelbee.in' : null, action:{ kind:category.startsWith('machine')?'machines':category.startsWith('work')?'field_work':'attendance_approval',...payload } });
      if(email)emailed=true;
    }
  }
  async function workOrder(event) {
    const work=event.data.after.data();if(!work||work.isDeleted)return;
    try { await machines.indexWorkOrder(event); }
    catch(error) {
      if(!['invalid-argument','failed-precondition','not-found','already-exists','permission-denied'].includes(error.code))throw error;
      const issue=c.db.doc('systemIssues/'+c.digest(['work-order-machine',event.params.id,error.code]));
      await issue.set({type:'machine_link_review',workOrderId:event.params.id,status:'open',reason:error.message,updatedAt:c.stamp()},{merge:true});
      await administrators('machine_link_review','Work order machine needs review',error.message,event.params.id+'_'+error.code,{}, {workOrderId:event.params.id});
    }
    const assigned=[...new Set([...(work.assignedEngineerUids||[]),...(work.assignedToUid?[work.assignedToUid]:[])])];
    const eventId=c.digest([event.params.id,work.status,assigned,work.dueAt]);
    for(const uid of assigned){const person=(await c.db.doc('users/'+uid).get()).data();if(!person)continue;
      await c.notification({recipientUid:uid,employee:person,category:'work_allocation',title:work.workType==='installation'?'Installation update':'Service call update',message:`${work.serviceCallNumber||work.callNumber||'Work order'} · ${work.customerName||'Customer'} · ${work.status}. Due: ${work.dueAt?new Date(c.millis(work.dueAt)).toLocaleString('en-IN',{timeZone:'Asia/Kolkata'})+' IST':'Not set'}. ${work.holdReason||work.holdRemarks||''}`,eventId,emailTo:person.email||null,action:{kind:'field_work',workOrderId:event.params.id}});
    }
    if(['on_hold','completed'].includes(work.status))await administrators('work_'+work.status,'Field work '+work.status.replace('_',' '),`${work.customerName||'Customer'} · ${work.serviceCallNumber||work.callNumber||'Work order'} · ${work.holdReason||work.holdRemarks||''}`,eventId,{}, {workOrderId:event.params.id});
  }
  async function machineReview(event){
    const row=event.data.after.data();if(!row?.machineId||!['pending','under_review','in_progress','clarification_required','resolved','completed','rejected'].includes(row.status))return;
    const machine=(await c.db.doc('machines/'+row.machineId).get()).data()||{};
    const serial=machine.serialNumber||'Serial pending',warnings=row.warnings||[];
    const title=['resolved','completed'].includes(row.status)?'Machine review resolved':warnings.length?'Machine counter requires review':'Machine information requires review';
    await administrators('machine_review',title,`${machine.brand||'Unidentified'} · ${serial} · ${machine.customerName||'Organization pending'}. ${warnings.join(', ')} ${row.reviewReason||row.reason||''}`,event.params.id+'_'+row.status,{}, {machineId:row.machineId,machineSerialNumber:serial,counterId:row.counterId||null},row.status==='pending'&&!['bulk_import','legacy_migration'].includes(row.source));
  }
  async function leave(event){
    const row=event.data.after.data();if(!row||!row.userId||!['approved','rejected','held','on_hold','cancelled'].includes(row.status))return;
    const employee=(await c.db.doc('users/'+row.userId).get()).data();if(!employee)return;
    await c.notification({recipientUid:row.userId,employee,category:'leave_'+row.status,title:'Leave request '+row.status.replace('_',' '),message:`${row.leaveType||'Leave'} · ${row.startDate} to ${row.endDate}. ${row.adminRemarks||row.reviewRemarks||''}`,eventId:c.digest([event.params.id,row.status,row.updatedAt?.toMillis?.()]),emailTo:employee.email||null,action:{kind:'leave',requestId:event.params.id}});
  }
  async function operationalTick(today){
    const deletedMachines = await c.db.collection('machines').where('isDeleted', '==', true).get();
    const expiredTrash = deletedMachines.docs.filter(doc => doc.get('purgeAfter') && c.millis(doc.get('purgeAfter')) <= Date.now());
    for (const doc of expiredTrash) {
      for (const childName of ['timeline', 'counterReadings', 'attachments']) {
        const children = await doc.ref.collection(childName).get();
        for (const child of children.docs) await child.ref.delete();
      }
      const reviewRows = await c.db.collection('machineReviewQueue').where('machineId', '==', doc.id).get();
      for (const review of reviewRows.docs) await review.ref.delete();
      const serialKey = doc.get('serialKey');
      if (serialKey) {
        const identityRef = c.db.doc('machineIdentities/' + c.digest(serialKey));
        const identity = await identityRef.get();
        if (identity.exists && identity.get('machineId') === doc.id) await identityRef.delete();
      }
      await doc.ref.delete();
    }
    const versions=await attendance.policies(),policy=c.policyForDate(today,versions.base,versions.versions);
    const local=new Date(Date.now()+19800000),minute=local.getUTCHours()*60+local.getUTCMinutes();
    if(!policy.weeklyOffDays.includes(local.getUTCDay())){
      const holiday=await c.db.collection('holidays').where('date','==',today).get();
      if(!holiday.docs.some(d=>!d.get('isDeleted'))){
        const employees=await c.db.collection('users').where('role','==','employee').where('accountStatus','==','active').get();
        for(const doc of employees.docs.filter(d=>!d.get('isDeleted'))){
          const person={uid:doc.id,...doc.data()};if(person.dateOfJoining>today||(person.exitDate&&person.exitDate<today)||c.millis(person.exitDateAt)<=Date.now())continue;
          const effective=c.policyForDate(today,versions.base,versions.versions,person);
          const leave=await c.db.collection('leaveRequests').where('userId','==',doc.id).where('status','==','approved').get();
          if(leave.docs.some(d=>d.get('startDate')<=today&&d.get('endDate')>=today&&!['first_half','second_half','half'].includes(d.get('leavePortion'))&&!d.get('halfDay')&&d.get('dayPortion')!==0.5))continue;
          const [checkin,checkout]=await c.db.getAll(c.db.doc('attendance/'+doc.id+'_'+today+'_in'),c.db.doc('attendance/'+doc.id+'_'+today+'_out'));
          const end=local.getUTCDay()===6?effective.saturdayEndMinute:effective.workEndMinute;
          const category=!checkin.exists&&minute>effective.workStartMinute+effective.lateArrivalGraceMinutes?'missing_check_in':checkin.exists&&!checkout.exists&&minute>end+15?'missing_check_out':null;
          if(category)await c.employeeAndAdminNotification(person,'attendance_'+category,category==='missing_check_in'?'Missing check-in':'Missing checkout',today+': no '+category.replaceAll('_',' ')+' record has reached the database. Review attendance or request a correction.',today,{period:today.slice(0,7)},true);
        }
      }
    }
    const calls=await c.db.collection('serviceCalls').get();
    for(const doc of calls.docs){const work=doc.data();if(work.isDeleted||['completed','closed','cancelled'].includes(work.status))continue;
      const overdue=c.millis(work.dueAt)<Date.now();if(!overdue&&work.status!=='awaiting_assignment')continue;
      await administrators(overdue?'work_escalation':'work_pending',overdue?'Service turnaround time exceeded':'Service call awaits assignment',`${work.serviceCallNumber||work.callNumber||'Service call'} · ${work.customerName||'Customer'} · ${work.status}. ${work.holdReason||work.holdRemarks||''}`,doc.id+'_'+today,{}, {workOrderId:doc.id},overdue);
    }
  }
  let ticking=false;
  async function tick(){
    if(ticking)return;ticking=true;try{await runTick();}finally{ticking=false;}
  }
  async function runTick(){
    const today=c.dayKey(Date.now()), state=c.db.doc('backendState/dailyWorkflows');
    await operationalTick(today);
    if((await state.get()).get('completedDate')===today)return;
    const versions=await attendance.policies(),effective=c.policyForDate(today,versions.base,versions.versions);
    if(effective.revision && effective.revision!==versions.base.attendancePolicyRevision)await c.db.doc('appSettings/organization').set({...effective,attendancePolicyRevision:effective.revision,updatedAt:c.stamp()},{merge:true});
    const now=new Date(Date.now()+19800000), priorMonth=new Date(Date.UTC(now.getUTCFullYear(),now.getUTCMonth()-1,1)).toISOString().slice(0,7);
    if(now.getUTCDate()<=5){
      const employees=await c.db.collection('users').where('role','==','employee').get();let pending=0, reviews=0;
      for(const doc of employees.docs.filter(d=>!d.get('isDeleted')&&d.get('accountStatus')==='active')){
        const payroll=await c.db.doc('payrollEntries/'+doc.id+'_'+priorMonth).get();if(['processed','paid'].includes(payroll.get('status')))continue;
        const month=await attendance.monthly(doc.id,priorMonth);if(!month.activeCalendarDays)continue;pending++;reviews+=month.pendingMandatoryReviews;
        await c.db.doc('monthlyAttendance/'+month.id).set({userId:doc.id,username:doc.get('username')||'',period:priorMonth,lastSummaryAt:c.stamp(),summaryTotals:{presentDays:month.presentDays,lateArrivals:month.lateArrivals,earlyDepartures:month.earlyDepartures,pendingMandatoryReviews:month.pendingMandatoryReviews,payableDays:month.payableDays}},{merge:true});
      }
      if(pending)await administrators('monthly_attendance','Monthly attendance and payroll review',`${priorMonth}: ${pending} employee(s) await payroll approval. ${reviews} attendance discrepancy review(s) remain. Approve and lock each employee's attendance before finalizing payroll.`,today,{}, {period:priorMonth},true);
    }
    const all=await c.db.collection('machines').get();const incomplete=all.docs.filter(d=>!d.get('isDeleted')&&!d.get('mergedInto')&&(d.get('needsReview')||!d.get('model')||!d.get('serialNumber')||c.brandKey(d.get('brand')||d.get('manufacturer'))==='UNIDENTIFIED'));
    if(incomplete.length)await administrators('machine_review','Machine verification pending',`${incomplete.length} machine record(s) need completion, identification or counter verification.`,today,{}, {},false);
    for(const doc of all.docs.filter(d=>!d.get('isDeleted')&&!d.get('mergedInto')&&d.get('nextCounterDueDate')&&d.get('nextCounterDueDate')<today))await administrators('machine_counter_overdue','Machine counter reading overdue',`${doc.get('brand')||'Unidentified'} · ${doc.get('serialNumber')||'Serial not recorded'} · ${doc.get('customerName')||'Customer'} · Due ${doc.get('nextCounterDueDate')}`,doc.id+'_'+today,{}, {machineId:doc.id});
    await state.set({completedDate:today,updatedAt:c.stamp()},{merge:true});
  }
  function start(){tick().catch(e=>console.error('Daily workflow',e.code||e.name));timer=setInterval(()=>tick().catch(e=>console.error('Daily workflow',e.code||e.name)),600000);timer.unref();}
  return {workOrder,machineReview,leave,tick,start,stop:()=>clearInterval(timer),administrators};
}
module.exports={createWorkflowEvents};
