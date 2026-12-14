"use strict";
const {spawnSync}=require('node:child_process');
const path=require('node:path');
if(process.env.GCLOUD_PROJECT!=='demo-echelbee-location-rules'||process.env.FIRESTORE_EMULATOR_HOST!=='127.0.0.1:8082'||process.env.FIREBASE_AUTH_EMULATOR_HOST!=='127.0.0.1:9098')throw Error('Dedicated loopback test emulators required.');
(async()=>{for(const file of ['site-health.test.js','http.test.js','relational-store.test.js','workflow-domain.test.js','backend.test.js','worker.test.js','workflow-integration.test.js']){
 for(const url of ['http://127.0.0.1:8082/emulator/v1/projects/demo-echelbee-location-rules/databases/(default)/documents','http://127.0.0.1:9098/emulator/v1/projects/demo-echelbee-location-rules/accounts']){const response=await fetch(url,{method:'DELETE'});if(!response.ok)throw Error('Isolated test reset failed');}
 const run=spawnSync(process.execPath,['--test',file],{cwd:path.join(__dirname,'../milesweb-backend'),env:process.env,stdio:'inherit'});if(run.status!==0){process.exitCode=run.status||1;return;}
}})().catch(e=>{console.error(e.message);process.exitCode=1;});
