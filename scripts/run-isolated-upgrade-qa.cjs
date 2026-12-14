"use strict";
// This runner cannot connect to production Firestore or Authentication.
if(process.env.FSM_ISOLATED_TEST!=='1')throw Error('Set FSM_ISOLATED_TEST=1 to use local emulators only.');
process.env.FIRESTORE_EMULATOR_HOST='127.0.0.1:8080';process.env.FIREBASE_AUTH_EMULATOR_HOST='127.0.0.1:9099';process.env.GCLOUD_PROJECT='ech-el-bee-fsm';
const path=require('node:path'),fs=require('node:fs'),http=require('node:http'),crypto=require('node:crypto');
const root=path.resolve(__dirname,'..'),sdk=require('node:module').createRequire(path.join(root,'milesweb-backend/package.json'));
const {initializeApp}=sdk('firebase-admin/app');initializeApp({projectId:'ech-el-bee-fsm'});
const {getFirestore,Timestamp}=sdk('firebase-admin/firestore'),{getAuth}=sdk('firebase-admin/auth');
const db=getFirestore(),authApi=getAuth(),privateFolder=process.env.FSM_QA_PRIVATE_DIR;
if(!privateFolder||!path.isAbsolute(privateFolder))throw Error('An absolute private evidence directory is required.');
fs.mkdirSync(privateFolder,{recursive:true,mode:0o700});
const {createWorkflowContext}=require('../milesweb-backend/workflow-common'),{createAttendanceWorkflows}=require('../milesweb-backend/attendance-workflows'),{createMachineWorkflows}=require('../milesweb-backend/machine-workflows'),{createWorkflowNotifications}=require('../milesweb-backend/workflow-notifications'),{createWorkflowEvents}=require('../milesweb-backend/workflow-events'),{createMonitoringService}=require('../milesweb-backend/monitoring'),{createSessionService}=require('../milesweb-backend/sessions'),{createWorker}=require('../milesweb-backend/worker'),{createHttpServer}=require('../milesweb-backend/server'),{createRelationalProjection}=require('../milesweb-backend/relational-store');
async function main(){
  const rulesSdk=require('node:module').createRequire(path.join(root,'rules-tests/package.json'))('@firebase/rules-unit-testing');
  const environment=await rulesSdk.initializeTestEnvironment({projectId:'ech-el-bee-fsm',firestore:{host:'127.0.0.1',port:8080,rules:fs.readFileSync(path.join(root,'firestore.rules'),'utf8')}});await environment.cleanup();
  const accountPath=path.join(privateFolder,'qa-accounts.json');const password=fs.existsSync(accountPath)?JSON.parse(fs.readFileSync(accountPath,'utf8')).password:crypto.randomBytes(18).toString('base64url')+'A!1';
  for(const [uid,username,role]of [['qa61_admin','qaadmin','admin'],['qa61_engineer','qaengineer','employee'],['qa61_second','qasecond','employee']]){
    try{await authApi.getUser(uid);}catch(e){if(e.code!=='auth/user-not-found')throw e;await authApi.createUser({uid,email:username+'@users.echelbee.invalid',password,displayName:'Synthetic '+username});}
    await db.doc('users/'+uid).set({username,fullName:'Synthetic '+username,role,accountStatus:'active',employeeId:uid==='qa61_engineer'?'QA61-A':uid==='qa61_second'?'QA61-B':'QA61-ADMIN',department:'Quality assurance',designation:role==='admin'?'QA Administrator':'QA Engineer',dateOfJoining:'2026-01-01',isDeleted:false,webAccessEnabled:role==='admin',webAccessRevision:0,createdAt:Timestamp.now()},{merge:true});
    await db.doc('loginDirectory/'+username).set({authEmail:username+'@users.echelbee.invalid'});
    if(role==='employee')await db.doc('salaryRecords/'+uid).set({userId:uid,baseMonthlySalary:27000,salarySlabs:[],effectiveFrom:'2026-01-01'});
  }
  await db.doc('appSettings/organization').set({workStartMinute:570,workEndMinute:1065,saturdayEndMinute:870,locationFetchIntervalMinutes:1,locationRequestTimeoutSeconds:15,locationFailureThreshold:3,lateArrivalGraceMinutes:5,earlyDepartureGraceMinutes:5,latePenaltyEvery:3,monthlyLeaveAccrual:{'Casual Leave':13/12,'Sick Leave':7/12},salaryBasis:'working_days',latePenaltyExcessPayrollPolicy:'manual_review',weeklyOffDays:[0]},{merge:true});
  await db.doc('customers/qa61_customer').set({name:'Synthetic QA Organization',customerName:'Synthetic QA Organization',siteAddress:'Synthetic Jaipur test site',isDeleted:false});
  await db.doc('machines/qa61_machine').set({customerId:'qa61_customer',customerName:'Synthetic QA Organization',brand:'RICOH',manufacturer:'RICOH',model:'IM C3010',serialNumber:'QA61-0001',serialKey:'QA61-0001',serviceMode:'on_call',status:'installed',isDeleted:false,verificationStatus:'verified',needsReview:false,historyReaderUids:['qa61_engineer'],createdAt:Timestamp.now(),updatedAt:Timestamp.now()},{merge:true});
  fs.writeFileSync(path.join(privateFolder,'qa-accounts.json'),JSON.stringify({project:'local-emulators-only',password,admin:'qaadmin',engineer:'qaengineer',second:'qasecond'},null,2),{mode:0o600});
  const config={testMode:true,mailSecret:crypto.randomBytes(32).toString('hex'),mailEndpoint:'http://127.0.0.1:3002/support-alert.php',attachmentDirectory:path.join(privateFolder,'machine-attachments')};
  const mock=http.createServer(async(req,res)=>{let raw='';for await(const part of req)raw+=part;const when=req.headers['x-fsm-time'],signature=req.headers['x-fsm-signature'];const valid=typeof when==='string'&&typeof signature==='string'&&crypto.createHmac('sha256',config.mailSecret).update(when+'.'+raw).digest('hex')===signature;if(valid)fs.appendFileSync(path.join(privateFolder,'mock-mail-receipts.jsonl'),JSON.stringify({at:new Date().toISOString(),payload:JSON.parse(raw)})+'\n');res.setHeader('Content-Type','application/json');res.writeHead(valid?200:403);res.end(JSON.stringify({sent:valid,mock:true}));});await new Promise(resolve=>mock.listen(3002,'127.0.0.1',resolve));
  const c=createWorkflowContext({db,authApi,config}),relational=createRelationalProjection({db,filename:path.join(privateFolder,'qa-relational.sqlite')});c.relational=relational;
  const attendance=createAttendanceWorkflows(c),machines=createMachineWorkflows(c),notifications=createWorkflowNotifications(c),events=createWorkflowEvents(c,{attendance,machines});
  let monitoring;const worker=createWorker({db,monitoring:()=>monitoring,attendance,machines,notifications,events});monitoring=createMonitoringService({db,schedule:worker.schedule,config});
  const sessions={...createSessionService({db,authApi}),...attendance.actions,...machines.actions,...notifications.actions};
  const server=createHttpServer({authApi,sessions,worker,relational,allowedOrigins:['http://127.0.0.1:8081','http://localhost:8081']});
  await new Promise(resolve=>server.listen(3001,'0.0.0.0',resolve));relational.start();await worker.start();events.start();
  console.log('Isolated QA ready on port 3001. Firebase calls use loopback emulators; outbound messages use a private local mock.');
  const stop=()=>{events.stop();worker.stop();relational.stop();server.close();mock.close();db.terminate().finally(()=>process.exit(0));};process.on('SIGINT',stop);process.on('SIGTERM',stop);
}
main().catch(e=>{console.error(e.message);process.exitCode=1;});
