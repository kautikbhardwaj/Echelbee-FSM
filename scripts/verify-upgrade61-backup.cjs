"use strict";
// Restore rehearsal is permitted only in the dedicated disposable demo emulator.
const fs=require('node:fs'),path=require('node:path'),zlib=require('node:zlib');
const sdk=require('node:module').createRequire(path.resolve(__dirname,'../milesweb-backend/package.json'));
const {digest}=require('../milesweb-backend/workflow-domain');
const folder=process.env.FSM_BACKUP_DIRECTORY;if(!folder||!path.isAbsolute(folder))throw Error('Absolute private backup directory required');
const manifest=JSON.parse(fs.readFileSync(path.join(folder,'manifest.json'),'utf8')),bytes=fs.readFileSync(path.join(folder,'firestore.jsonl.gz'));
if(!manifest.complete||manifest.project!=='ech-el-bee-fsm'||digest(bytes)!==manifest.sha256)throw Error('Backup integrity failed');
const rows=zlib.gunzipSync(bytes).toString('utf8').trim().split('\n').map(JSON.parse);
if(manifest.authentication){const authBytes=fs.readFileSync(path.join(folder,'auth-users.json.gz'));if(digest(authBytes)!==manifest.authentication.sha256||JSON.parse(zlib.gunzipSync(authBytes).toString('utf8')).length!==manifest.authentication.accounts)throw Error('Authentication backup integrity failed');}
if(rows.length!==manifest.documents||new Set(rows.map(r=>r.path)).size!==rows.length)throw Error('Backup document count or identity failed');
(async()=>{
 if(!process.argv.includes('--rehearse')){console.log(JSON.stringify({verified:true,documents:rows.length}));return;}
 if(process.env.FIRESTORE_EMULATOR_HOST!=='127.0.0.1:8082'||process.env.GCLOUD_PROJECT!=='demo-echelbee-location-rules')throw Error('Rehearsal requires the dedicated loopback demo emulator');
 sdk('firebase-admin/app').initializeApp({projectId:'demo-echelbee-location-rules'});const {getFirestore,Timestamp,GeoPoint}=sdk('firebase-admin/firestore'),db=getFirestore();
 function decode(v){if(v?.__type==='timestamp')return new Timestamp(v.seconds,v.nanoseconds);if(v?.__type==='geopoint')return new GeoPoint(v.latitude,v.longitude);if(v?.__type==='reference')return db.doc(v.path);if(v?.__type==='bytes')return Buffer.from(v.base64,'base64');if(Array.isArray(v))return v.map(decode);if(v&&typeof v==='object')return Object.fromEntries(Object.entries(v).map(([k,x])=>[k,decode(x)]));return v;}
 // Preserve originals in the private archive. Rehearse representative types and
 // nested records in a private local collection without modifying live data.
 const sample=['users','machines','attendance','locations','payrollEntries','appSettings'].flatMap(name=>rows.filter(r=>r.path.startsWith(name+'/')).slice(0,8));
 function encode(v){if(v instanceof Timestamp)return {__type:'timestamp',seconds:v.seconds,nanoseconds:v.nanoseconds};if(v instanceof GeoPoint)return {__type:'geopoint',latitude:v.latitude,longitude:v.longitude};if(v?.path&&v?.firestore)return {__type:'reference',path:v.path};if(Buffer.isBuffer(v))return {__type:'bytes',base64:v.toString('base64')};if(Array.isArray(v))return v.map(encode);if(v&&typeof v==='object')return Object.fromEntries(Object.entries(v).map(([k,x])=>[k,encode(x)]));return v;}
 for(const row of sample){const ref=db.doc('restoreRehearsal/'+digest(row.path));await ref.set({originalPath:row.path,restored:decode(row.data)});const read=await ref.get();if(!read.exists||read.get('originalPath')!==row.path)throw Error('Restored document failed verification');require('node:assert/strict').deepEqual(encode(read.get('restored')),row.data);}
 console.log(JSON.stringify({verified:true,documents:rows.length,rehearsed:sample.length,productionWritten:false}));await db.terminate();
})().catch(e=>{console.error(e.message);process.exitCode=1;});
