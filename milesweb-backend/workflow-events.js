"use strict";
function createWorkflowEvents(c, { attendance, machines }) {
  let timer;
  async function administrators(category, title, message, eventId, employee = {}, payload = {}, email = false) {
    const admins = await c.db.collection('users').where('role','==','admin').where('accountStatus','==','active').get();
    let emailed = false;
    for (const doc of admins.docs.filter(d => !d.get('isDeleted'))) {
      await c.notification({ recipientUid: doc.id, employee, category, title, message, eventId, severity:'warning', payload, emailTo: email && !emailed ? 'support@echelbee.in' : null, action:{ kind:category.startsWith('machine')?'machines':category.startsWith('work')?'field_work':'attendance_approval',...payload } });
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
  async function leave(event){
    const row=event.data.after.data();if(!row||!row.userId||!['approved','rejected','on_hold','cancelled'].includes(row.status))return;
    const employee=(await c.db.doc('users/'+row.userId).get()).data();if(!employee)return;
    await c.notification({recipientUid:row.userId,employee,category:'leave_'+row.status,title:'Leave request '+row.status.replace('_',' '),message:`${row.leaveType||'Leave'} · ${row.startDate} to ${row.endDate}. ${row.adminRemarks||row.reviewRemarks||''}`,eventId:c.digest([event.params.id,row.status,row.updatedAt?.toMillis?.()]),emailTo:employee.email||null,action:{kind:'leave',requestId:event.params.id}});
  }
  async function tick(){
    const today=c.dayKey(Date.now()), state=c.db.doc('backendState/dailyWorkflows');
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
    await state.set({completedDate:today,updatedAt:c.stamp()},{merge:true});
  }
  function start(){tick().catch(e=>console.error('Daily workflow',e.code||e.name));timer=setInterval(()=>tick().catch(e=>console.error('Daily workflow',e.code||e.name)),600000);timer.unref();}
  return {workOrder,leave,start,stop:()=>clearInterval(timer),administrators};
}
module.exports={createWorkflowEvents};
