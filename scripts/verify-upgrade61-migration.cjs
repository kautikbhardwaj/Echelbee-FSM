"use strict";
const fs=require('node:fs'),zlib=require('node:zlib'),path=require('node:path'),assert=require('node:assert/strict');
const sdk=require('node:module').createRequire(path.resolve(__dirname,'../milesweb-backend/package.json'));
if(process.env.FIRESTORE_EMULATOR_HOST||process.env.FIREBASE_AUTH_EMULATOR_HOST)throw Error('Production verification cannot use emulators');
const folder=process.env.FSM_BACKUP_DIRECTORY,key=JSON.parse(fs.readFileSync(process.env.GOOGLE_APPLICATION_CREDENTIALS));assert.equal(key.project_id,'ech-el-bee-fsm');
sdk('firebase-admin/app').initializeApp({credential:sdk('firebase-admin/app').cert(key),projectId:key.project_id});const db=sdk('firebase-admin/firestore').getFirestore();
(async()=>{const rows=zlib.gunzipSync(fs.readFileSync(path.join(folder,'firestore.jsonl.gz'))).toString().trim().split('\n').map(JSON.parse);let verified=0;
for(let i=0;i<rows.length;i+=100){const batch=rows.slice(i,i+100),docs=await db.getAll(...batch.map(x=>db.doc(x.path)));for(let n=0;n<docs.length;n++){assert(docs[n].exists,'Original record missing after migration');const original=batch[n].data,current=docs[n].data();for(const field of ['latitude','longitude','netPay','grossPay','baseMonthlySalary','employeeId','serialNumber','model','isDeleted'])if(Object.hasOwn(original,field))assert.deepEqual(current[field],original[field],'Protected source field changed');verified++;}}
const result={verified:true,originalRecordsPresent:verified,protectedSourceValuesUnchanged:true,checkedAt:new Date().toISOString()};fs.writeFileSync(path.join(folder,'post-migration-verification.json'),JSON.stringify(result,null,2),{mode:0o600});console.log(JSON.stringify(result));await db.terminate();})().catch(e=>{console.error(e.message);process.exitCode=1;});
