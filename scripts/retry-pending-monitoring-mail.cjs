"use strict";
const fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const sdk=require('node:module').createRequire(path.resolve(__dirname,'../milesweb-backend/package.json'));
const {initializeApp,cert}=sdk('firebase-admin/app');
const {getFirestore,Timestamp,FieldValue}=sdk('firebase-admin/firestore');
const credentials=JSON.parse(fs.readFileSync(path.join(process.env.FSM_PRIVATE_DIR,'service-account.json')));
if(credentials.project_id!=='ech-el-bee-fsm')throw Error('Project mismatch');
initializeApp({credential:cert(credentials),projectId:credentials.project_id});const db=getFirestore();
async function main(){
  const rows=await db.collection('supportAlerts').where('emailStatus','in',['pending','failed']).limit(20).get();
  const targets=rows.docs.filter(doc=>{
    const row=doc.data(),at=row.createdAt?.toMillis?.();
    return at && Date.now()-at<30*86400000 && doc.id.startsWith(row.userId+'_'+row.alertType+'_');
  });
  for(const doc of targets){
    const payload={id:doc.id},id=crypto.createHash('sha256').update('deliverMonitoringMail'+JSON.stringify(payload)).digest('hex');
    await db.doc('backendTasks/'+id).set({handler:'deliverMonitoringMail',data:payload,state:'pending',attempts:0,notBefore:Timestamp.now(),repairRetriedAt:FieldValue.serverTimestamp()},{merge:true});
  }
  const end=Date.now()+60000;let accepted=0;
  do{
    accepted=targets.length ? (await db.getAll(...targets.map(doc=>doc.ref))).filter(doc=>doc.get('emailStatus')==='sent').length : 0;
    if(accepted===targets.length)break;
    await new Promise(resolve=>setTimeout(resolve,1500));
  }while(Date.now()<end);
  const report={checkedAt:new Date().toISOString(),retried:targets.length,mailServerAccepted:accepted};
  fs.writeFileSync(path.resolve(__dirname,'../outputs/deploy/build60-mail-recovery.json'),JSON.stringify(report,null,2));
  console.log(JSON.stringify(report));
  if(accepted!==targets.length)process.exitCode=1;
}
main().catch(e=>{console.error(e.message);process.exitCode=1;}).finally(()=>db.terminate());
