"use strict";
// Tests only a newly created synthetic employee. Never changes real punches.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');
const root = path.resolve(__dirname, '..');
const sdk = require('node:module').createRequire(path.join(root,'milesweb-backend/package.json'));
const {initializeApp, cert} = sdk('firebase-admin/app');
const {getAuth} = sdk('firebase-admin/auth');
const {getFirestore, Timestamp, FieldValue} = sdk('firebase-admin/firestore');
const key = JSON.parse(fs.readFileSync(path.join(process.env.FSM_PRIVATE_DIR,'service-account.json')));
if(key.project_id !== 'ech-el-bee-fsm') throw Error('Project mismatch');
initializeApp({credential:cert(key),projectId:key.project_id});
const db=getFirestore(), auth=getAuth();
const api='https://echelbee.in/fsm-api/';
const identity='https://identitytoolkit.googleapis.com/v1/accounts:';
const apiKey='AIzaSyDkme6JMft-RGQANDKiaxAvS-bzlBhR34I';
const project='projects/ech-el-bee-fsm/databases/(default)/documents/';
const rest='https://firestore.googleapis.com/v1/';
const hex=()=>crypto.randomBytes(32).toString('hex');
const sleep=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const results=[];
const uid='build62_verify_'+Date.now();
const email=uid+'@users.echelbee.invalid';
const workDate=new Date(Date.now()+19800000).toISOString().slice(0,10);
const requestIds=[], alertIds=[];
let created=false;
async function record(name,work){await work();results.push({name,passed:true});console.log('PASS '+name);}
async function login(method,data,expected=200){
  const r=await fetch(identity+method+'?key='+apiKey,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({...data,returnSecureToken:true})});
  assert.equal(r.status,expected,'Firebase sign-in status');
  return r.json();
}
async function call(name,token,data,expected=200){
  const r=await fetch(api+name,{method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(data)});
  const result=await r.json();
  assert.equal(r.status,expected,name+': '+(result.error?.message||r.status));
  return result.data||result.error;
}
async function waitFor(test,label,timeout=35000){
  const end=Date.now()+timeout;
  while(Date.now()<end){const value=await test();if(value)return value;await sleep(1000);}
  throw Error('Timed out: '+label);
}
async function restRead(relative,token,expected){
  const r=await fetch(rest+project+relative,{headers:{Authorization:'Bearer '+token}});
  assert.equal(r.status,expected,relative+' access');return r;
}
async function punch(kind,token,sessionId){
  // Synthetic captures are two seconds old so subsecond client/server clock skew cannot create a future test timestamp.
  const captured=new Date(Date.now()-2000).toISOString();
  const values={userId:uid,eventType:kind,workDate,authSessionId:sessionId,locationStatus:'captured',devicePlatform:'android',networkStatus:'online'};
  const fields=Object.fromEntries(Object.entries(values).map(([k,v])=>[k,{stringValue:v}]));
  Object.assign(fields,{capturedAt:{timestampValue:captured},locationCapturedAt:{timestampValue:captured},latitude:{doubleValue:0},longitude:{doubleValue:0},accuracyMeters:{doubleValue:10}});
  const name=project+'attendance/'+uid+'_'+workDate+'_'+(kind==='checkIn'?'in':'out');
  const r=await fetch(rest+project.slice(0,-1)+':commit',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({writes:[{update:{name,fields},currentDocument:{exists:false},updateTransforms:[{fieldPath:'eventAt',setToServerValue:'REQUEST_TIME'},{fieldPath:'createdAt',setToServerValue:'REQUEST_TIME'}]}]})});
  assert.equal(r.status,200,'Synthetic '+kind+' through production rules');
  await waitFor(async()=>{const docs=await db.collection('locations').where('userId','==',uid).where('source','==',kind==='checkIn'?'attendance_check_in':'attendance_check_out').get();return docs.size>0;},'punch location reconciliation');
}
async function cleanup(){
  if(!created)return;
  const batch=db.batch();
  for(const collection of ['attendance','locations','locationAttemptEvents','locationRequestEvents','supportAlerts']){
    const docs=await db.collection(collection).where('userId','==',uid).get();docs.forEach(d=>batch.delete(d.ref));
  }
  for(const collection of ['users','activeEmployeeSessions','privateEmployeeSessions','currentLocations','locationRequests','monitoringHealth'])batch.delete(db.doc(collection+'/'+uid));
  for(const type of ['location_not_updated','mobile_data_off'])batch.delete(db.doc('locationFailureStates/'+uid+'_'+type));
  for(const [handler,payload] of [...requestIds.map(requestId=>['expireLocationRequest',{uid,requestId}]),...alertIds.map(id=>['deliverMonitoringMail',{id}])]){
    const id=crypto.createHash('sha256').update(handler+JSON.stringify(payload)).digest('hex');batch.delete(db.doc('backendTasks/'+id));
  }
  await batch.commit();await auth.deleteUser(uid);
  console.log('Synthetic employee and test records removed; real employee data untouched.');
}
async function main(){
  const health=await (await fetch(api+'health')).json();assert.equal(health.ready,true);assert.equal(health.build,62);
  const admin=await auth.getUserByEmail('support@echelbee.in');
  const adminProfile=await db.doc('users/'+admin.uid).get();assert.equal(adminProfile.get('role'),'admin');assert.equal(adminProfile.get('accountStatus'),'active');
  const adminToken=(await login('signInWithCustomToken',{token:await auth.createCustomToken(admin.uid)})).idToken;
  let password=hex();await auth.createUser({uid,email,password,displayName:'Build 62 Synthetic Verification'});created=true;
  await db.doc('users/'+uid).set({fullName:'Build 62 Synthetic Verification (not a real employee)',username:uid,employeeId:'BUILD62-TEST',role:'employee',accountStatus:'active',createdAt:FieldValue.serverTimestamp()});
  const device={deviceId:hex(),hardwareDeviceId:hex(),proof:hex(),platform:'android',deviceLabel:'Synthetic deployment verification',appVersion:'61'};
  let initial=(await login('signInWithPassword',{email,password})).idToken;
  let session,token;
  await record('Unauthenticated backend actions rejected',async()=>{assert.equal((await call('claimEmployeeDevice',null,device,401)).code,'unauthenticated');});
  await record('Password login creates a verified device session',async()=>{session=await call('claimEmployeeDevice',initial,device);token=(await login('signInWithCustomToken',{token:session.token})).idToken;});
  await record('Same installation retains session across app update',async()=>{const next=await call('claimEmployeeDevice',token,{...device,appVersion:'62'});assert.equal(next.sessionId,session.sessionId);assert.equal(next.token,null);});
  await record('Second installation is rejected',async()=>{assert.equal((await call('claimEmployeeDevice',initial,{...device,proof:hex()},409)).code,'already-exists');});
  await record('Production rules accept bound token and reject unbound token',async()=>{await restRead('activeEmployeeSessions/'+uid,token,200);await restRead('attendance/'+uid+'_'+workDate+'_in',initial,403);});
  await record('Employee cannot perform administrator action',async()=>{assert.equal((await call('endEmployeeDevices',token,{uid:admin.uid},403)).code,'permission-denied');});
  await record('Check-in and server-saved punch location',()=>punch('checkIn',token,session.sessionId));
  await record('Three silent requests create one incident and send support mail',async()=>{
    const settings=await db.doc('appSettings/organization').get();
    const threshold=Math.max(1,Math.min(10,Number(settings.get('locationFailureThreshold'))||3));
    assert.equal(threshold,3,'Configured failure threshold');
    for(let i=0;i<3;i++){
      const requestId=uid+'_request_'+i;requestIds.push(requestId);
      const row={userId:uid,requestedByUid:admin.uid,status:'pending',requestId,attemptDate:workDate,consecutiveFailureCount:i,timeoutSeconds:5,requestedAt:Timestamp.now()};
      await db.doc('locationRequestEvents/'+requestId).set(row);await db.doc('locationRequests/'+uid).set(row);
      await waitFor(async()=>{const doc=await db.doc('locationRequests/'+uid).get();return doc.get('status')==='timed_out';},'request timeout');
      await waitFor(async()=>{const state=await db.doc('locationFailureStates/'+uid+'_location_not_updated').get();return state.get('count')===i+1;},'failure aggregation');
    }
    const alerts=await waitFor(async()=>{const rows=await db.collection('supportAlerts').where('userId','==',uid).get();return rows.size===1?rows:null;},'single support incident');
    const alert=alerts.docs[0];alertIds.push(alert.id);
    await waitFor(async()=>{const row=await alert.ref.get();return row.get('emailStatus')==='sent';},'support mail acceptance',60000);
    assert.equal(alert.get('failedAttempts').length,3);
  });
  await record('Checkout saves its own location and resets failures',async()=>{await punch('checkOut',token,session.sessionId);await waitFor(async()=>(await db.doc('locationFailureStates/'+uid+'_location_not_updated').get()).get('count')===0,'recovery reset');});
  await record('Request after checkout does not monitor or count failure',async()=>{
    const requestId=uid+'_after_checkout';requestIds.push(requestId);
    await db.doc('locationRequests/'+uid).set({userId:uid,requestedByUid:admin.uid,status:'pending',requestId,attemptDate:workDate,consecutiveFailureCount:0,timeoutSeconds:5,requestedAt:Timestamp.now()});
    await waitFor(async()=>(await db.doc('locationRequests/'+uid).get()).get('status')==='outside_window','checkout policy');
    assert.equal((await db.doc('locationFailureStates/'+uid+'_location_not_updated').get()).get('count'),0);
  });
  await record('Admin resets password directly and old password stops working',async()=>{
    const next=hex();await call('adminSetEmployeePassword',adminToken,{userId:uid,newPassword:next});await login('signInWithPassword',{email,password},400);password=next;
    await restRead('attendance/'+uid+'_'+workDate+'_in',token,403);
  });
  await record('Admin sign-out revokes device and fresh password login recovers',async()=>{
    await sleep(1200);initial=(await login('signInWithPassword',{email,password})).idToken;session=await call('claimEmployeeDevice',initial,device);token=(await login('signInWithCustomToken',{token:session.token})).idToken;
    await call('endEmployeeDevices',adminToken,{uid});assert.equal((await db.doc('activeEmployeeSessions/'+uid).get()).exists,false);
    await call('claimEmployeeDevice',token,device,401);
    await sleep(1200);initial=(await login('signInWithPassword',{email,password})).idToken;await call('claimEmployeeDevice',initial,device);
  });
}
main().catch(error=>{results.push({name:'Live verification error',passed:false,message:error.message});console.error(error.message);process.exitCode=1;}).finally(async()=>{
  try{await cleanup();}catch(error){console.error('Synthetic cleanup failed: '+error.message);process.exitCode=1;}
  fs.mkdirSync(path.join(root,'outputs/deploy'),{recursive:true});
  fs.writeFileSync(path.join(root,'outputs/deploy/build62-live-verification.json'),JSON.stringify({checkedAt:new Date().toISOString(),results,physicalGpsTested:false,mailInboxReceiptVerified:false},null,2));
  await db.terminate();
});
