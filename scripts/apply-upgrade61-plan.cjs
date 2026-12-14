"use strict";
// Reuse a verified private snapshot; never replace existing records wholesale.
const fs=require('node:fs'),path=require('node:path'),zlib=require('node:zlib');
const sdk=require('node:module').createRequire(path.resolve(__dirname,'../milesweb-backend/package.json'));
const {digest,brandKey,serialKey}=require('../milesweb-backend/workflow-domain');
const folder=process.env.FSM_BACKUP_DIRECTORY;if(!folder||!path.isAbsolute(folder)||folder.startsWith(path.resolve(__dirname,'..')+path.sep))throw Error('Private backup directory outside the repository required');
if(process.env.FIRESTORE_EMULATOR_HOST||process.env.FIREBASE_AUTH_EMULATOR_HOST)throw Error('Production plan runner cannot use emulators');
const manifest=JSON.parse(fs.readFileSync(path.join(folder,'manifest.json'),'utf8')),bytes=fs.readFileSync(path.join(folder,'firestore.jsonl.gz'));
if(!manifest.complete||manifest.project!=='ech-el-bee-fsm'||digest(bytes)!==manifest.sha256||Date.now()-Date.parse(manifest.createdAt)>6*3600000)throw Error('A complete verified snapshot less than six hours old is required');
const rows=zlib.gunzipSync(bytes).toString('utf8').trim().split('\n').map(JSON.parse),byPath=new Map(rows.map(r=>[r.path,r.data]));if(rows.length!==manifest.documents)throw Error('Backup count mismatch');
const plan=JSON.parse(fs.readFileSync(path.join(folder,'migration-plan.json'),'utf8'));
const archivedNames=new Map(rows.filter(r=>r.data.sourceCollection==='users'&&r.data.archivedData?.username).map(r=>[r.data.sourceId,r.data.archivedData.username]));
for(const item of plan.updates){const original=byPath.get(item.path)||{};if(item.changes.username){const uid=original.userId||original.submittedByUid||original.actorUid;if(archivedNames.has(uid))item.changes.username=archivedNames.get(uid);}
 if(item.path.startsWith('machines/')&&item.path.split('/').length===2&&(item.changes.brand||item.changes.manufacturer)&&!original.migrationSourceIdentity)item.changes.migrationSourceIdentity={brand:original.brand??null,manufacturer:original.manufacturer??null,serialKey:original.serialKey??null};
}
for(const row of rows.filter(r=>/^machines\/[^/]+$/.test(r.path)&&!r.data.isDeleted&&!r.data.mergedInto&&r.data.verificationStatus!=='verified')){const id=row.path.split('/')[1],name='machineReviewQueue/master_'+id;if(!byPath.has(name))plan.updates.push({path:name,create:true,changes:{machineId:id,source:'legacy_migration',status:'pending',submittedByUsername:'system',reason:'Historical machine details require administrator verification.'}});}
if(!process.argv.includes('--apply')){console.log(JSON.stringify({verified:true,proposedChanges:plan.updates.length,identityConflicts:plan.conflicts.length,applied:false}));process.exit(0);}
const key=JSON.parse(fs.readFileSync(process.env.GOOGLE_APPLICATION_CREDENTIALS,'utf8'));if(key.project_id!=='ech-el-bee-fsm')throw Error('Credential project mismatch');sdk('firebase-admin/app').initializeApp({credential:sdk('firebase-admin/app').cert(key),projectId:key.project_id});const{getFirestore,Timestamp,GeoPoint}=sdk('firebase-admin/firestore'),db=getFirestore();
function encode(v){if(v instanceof Timestamp)return {__type:'timestamp',seconds:v.seconds,nanoseconds:v.nanoseconds};if(v instanceof GeoPoint)return {__type:'geopoint',latitude:v.latitude,longitude:v.longitude};if(v?.path&&v?.firestore)return {__type:'reference',path:v.path};if(Buffer.isBuffer(v))return {__type:'bytes',base64:v.toString('base64')};if(Array.isArray(v))return v.map(encode);if(v&&typeof v==='object')return Object.fromEntries(Object.entries(v).map(([k,x])=>[k,encode(x)]));return v;}
(async()=>{let written=0,alreadyCurrent=0;
 for(const item of plan.updates){const changed=await db.runTransaction(async tx=>{const ref=db.doc(item.path),current=await tx.get(ref);if(item.create){if(current.exists)return false;tx.create(ref,{...item.changes,createdAt:Timestamp.now(),updatedAt:Timestamp.now(),migratedAt:Timestamp.now()});return true;}
 if(!current.exists)throw Error('A source record disappeared; migration stopped');const original=byPath.get(item.path)||{},changes={};
 for(const[field,value]of Object.entries(item.changes)){const actual=encode(current.get(field));if(JSON.stringify(actual)===JSON.stringify(value))continue;if(JSON.stringify(actual)!==JSON.stringify(original[field]))throw Error('Concurrent change: stopped without overwriting newer data');changes[field]=value;}
 if(!Object.keys(changes).length)return false;tx.update(ref,{...changes,upgrade61MigratedAt:Timestamp.now()});return true;});changed?written++:alreadyCurrent++;
 }
 for(const row of plan.conflicts)await db.doc('machineReviewQueue/migration61_'+row.identity).set({machineId:row.machineIds[0],machineIds:row.machineIds,source:'legacy_migration',status:'pending',reason:'Duplicate normalized identities require explicit review',createdAt:Timestamp.now(),updatedAt:Timestamp.now()},{merge:true});
 const result={applied:true,written,alreadyCurrent,identityConflicts:plan.conflicts.length,completedAt:new Date().toISOString()};fs.writeFileSync(path.join(folder,'migration-applied.json'),JSON.stringify(result,null,2),{mode:0o600});console.log(JSON.stringify(result));await db.terminate();
})().catch(e=>{console.error(e.message);process.exitCode=1;});
