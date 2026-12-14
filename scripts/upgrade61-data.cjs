"use strict";
// Back up first. The default mode is read-only; applying additive changes requires --apply.
const fs=require('node:fs'),path=require('node:path'),zlib=require('node:zlib');
const sdk=require('node:module').createRequire(path.resolve(__dirname,'../milesweb-backend/package.json'));
const {initializeApp,cert}=sdk('firebase-admin/app'),{getFirestore,Timestamp,GeoPoint,FieldPath}=sdk('firebase-admin/firestore');
const {getAuth}=sdk('firebase-admin/auth');
const {digest,brandKey,serialKey,attendancePolicy}=require('../milesweb-backend/workflow-domain');
const folder=process.env.FSM_PRIVATE_DIR,credential=process.env.GOOGLE_APPLICATION_CREDENTIALS;
if(!folder||!path.isAbsolute(folder)||folder.startsWith(path.resolve(__dirname,'..')+path.sep))throw Error('Choose an absolute private directory outside the public repository.');
if(process.env.FIRESTORE_EMULATOR_HOST||process.env.FIREBASE_AUTH_EMULATOR_HOST)throw Error('Production backup runner cannot use an emulator.');
const key=JSON.parse(fs.readFileSync(credential,'utf8'));if(key.project_id!=='ech-el-bee-fsm')throw Error('Project mismatch');
initializeApp({credential:cert(key),projectId:key.project_id});const db=getFirestore();
function encode(v){if(v instanceof Timestamp)return {__type:'timestamp',seconds:v.seconds,nanoseconds:v.nanoseconds};if(v instanceof GeoPoint)return {__type:'geopoint',latitude:v.latitude,longitude:v.longitude};if(v?.path&&v?.firestore)return {__type:'reference',path:v.path};if(Buffer.isBuffer(v))return {__type:'bytes',base64:v.toString('base64')};if(Array.isArray(v))return v.map(encode);if(v&&typeof v==='object')return Object.fromEntries(Object.entries(v).map(([k,value])=>[k,encode(value)]));return v;}
async function main(){
 fs.mkdirSync(folder,{recursive:true,mode:0o700});const output=path.join(folder,'backup-'+new Date().toISOString().replace(/[:.]/g,'-'));fs.mkdirSync(output,{mode:0o700});
 const accounts=[];let nextPage;
 do{const page=await getAuth().listUsers(1000,nextPage);accounts.push(...page.users.map(u=>u.toJSON()));nextPage=page.pageToken;}while(nextPage);
 const authBytes=zlib.gzipSync(Buffer.from(JSON.stringify(accounts)));
 fs.writeFileSync(path.join(output,'auth-users.json.gz'),authBytes,{flag:'wx',mode:0o600});
 const authManifest={accounts:accounts.length,sha256:digest(authBytes),passwordHashesExported:accounts.filter(u=>!!u.passwordHash).length};
 const rows=[],counts={};
 async function walk(collection){let cursor=null;for(;;){let query=collection.orderBy(FieldPath.documentId()).limit(200);if(cursor)query=query.startAfter(cursor);const page=await query.get();for(const doc of page.docs){rows.push({path:doc.ref.path,data:encode(doc.data())});counts[collection.path]=(counts[collection.path]||0)+1;for(const child of await doc.ref.listCollections())await walk(child);}if(page.size<200)break;cursor=page.docs.at(-1);}}
 for(const collection of await db.listCollections())await walk(collection);
 const bytes=zlib.gzipSync(Buffer.from(rows.map(r=>JSON.stringify(r)).join('\n')+'\n'));
 fs.writeFileSync(path.join(output,'firestore.jsonl.gz'),bytes,{flag:'wx',mode:0o600});
 fs.writeFileSync(path.join(output,'manifest.json'),JSON.stringify({project:key.project_id,createdAt:new Date().toISOString(),documents:rows.length,collections:counts,sha256:digest(bytes),authentication:authManifest,complete:true},null,2),{flag:'wx',mode:0o600});
 const users=new Map(rows.filter(r=>/^users\/[^/]+$/.test(r.path)).map(r=>[r.path.split('/')[1],r.data]));
 const archivedNames=new Map(rows.filter(r=>r.data.sourceCollection==='users'&&r.data.archivedData?.username).map(r=>[r.data.sourceId,r.data.archivedData.username]));
 const updates=[],identities=new Map(),conflicts=[];
 for(const row of rows){const parts=row.path.split('/'),data=row.data,changes={};
  if(parts[0]==='users'&&parts.length===2&&data.role==='employee'&&typeof data.webAccessEnabled!=='boolean')changes.webAccessEnabled=false;
  const actor=data.userId||data.submittedByUid||data.actorUid;const person=users.get(actor);const assignedUsername=person?.originalUsername||archivedNames.get(actor)||person?.username;if(assignedUsername&&!data.username&&['attendance','attendanceArchives','locations','supportAlerts','leaveRequests','salaryRecords','payrollEntries','callEvents','locationAttemptEvents'].includes(parts[0]))changes.username=assignedUsername;
  if(parts[0]==='machines'&&parts.length===2){const brand=brandKey(data.brand||data.manufacturer),serial=serialKey(data.serialNumber);if(data.brand!==brand)changes.brand=brand;if(data.manufacturer!==brand)changes.manufacturer=brand;if(data.serialKey!==serial)changes.serialKey=serial;if(!data.verificationStatus)changes.verificationStatus=brand==='UNIDENTIFIED'||!serial||!data.model||!data.customerName?'incomplete':'pending_verification';if(data.needsReview===undefined)changes.needsReview=true;if(serial&&!data.isDeleted&&!data.mergedInto){const identity=digest([brand,serial]);const list=identities.get(identity)||[];list.push({id:parts[1],brand,serial});identities.set(identity,list);}}
  if(Object.keys(changes).length)updates.push({path:row.path,changes});
 }
 for(const [identity,machines]of identities){if(machines.length>1)conflicts.push({identity,machineIds:machines.map(m=>m.id)});else{const m=machines[0];const existing=rows.find(r=>r.path==='machineIdentities/'+identity);if(!existing)updates.push({path:'machineIdentities/'+identity,create:true,changes:{machineId:m.id,brand:m.brand,serialKey:m.serial}});else if(existing.data.machineId!==m.id)conflicts.push({identity,machineIds:[m.id,existing.data.machineId]});}}
 const settings=rows.find(r=>r.path==='appSettings/organization');if(!rows.some(r=>r.path==='attendancePolicyVersions/legacy_baseline'))updates.push({path:'attendancePolicyVersions/legacy_baseline',create:true,changes:{...attendancePolicy(settings?.data||{}),id:'legacy_baseline',effectiveDate:'1900-01-01',revision:0,source:'build61_additive_migration'}});
 fs.writeFileSync(path.join(output,'migration-plan.json'),JSON.stringify({updates,conflicts},null,2),{mode:0o600});
 if(process.argv.includes('--apply')){
  for(const item of updates)await db.runTransaction(async tx=>{const ref=db.doc(item.path),prior=await tx.get(ref);if(item.create){if(!prior.exists)tx.create(ref,{...item.changes,migratedAt:Timestamp.now()});}else if(prior.exists){const original=rows.find(r=>r.path===item.path);for(const field of Object.keys(item.changes))if(JSON.stringify(encode(prior.get(field)))!==JSON.stringify(original?.data[field]))throw Error('Concurrent edit: migration stopped without overwriting newer changes.');tx.update(ref,{...item.changes,upgrade61MigratedAt:Timestamp.now()});}});
  for(const item of conflicts)await db.doc('machineReviewQueue/migration61_'+item.identity).set({machineId:item.machineIds[0],machineIds:item.machineIds,source:'build61_identity_migration',status:'pending',reason:'Duplicate normalized machine identity requires explicit review',createdAt:Timestamp.now()},{merge:true});
 }
 console.log(JSON.stringify({backupDirectory:output,documents:rows.length,additiveChanges:updates.length,identityConflicts:conflicts.length,applied:process.argv.includes('--apply')}));await db.terminate();
}
main().catch(e=>{console.error(e.code||e.message);process.exitCode=1;});
