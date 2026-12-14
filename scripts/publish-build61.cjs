"use strict";
const fs=require('node:fs');
const path=require('node:path');
const crypto=require('node:crypto');
const assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
const sdk=require('node:module').createRequire(path.join(root,'milesweb-backend/package.json'));
const {initializeApp,cert}=sdk('firebase-admin/app');
const {getAuth}=sdk('firebase-admin/auth');
const {getFirestore,FieldValue}=sdk('firebase-admin/firestore');
const privateFolder=process.env.FSM_PRIVATE_DIR;
const key=JSON.parse(fs.readFileSync(path.join(privateFolder,'service-account.json')));
assert.equal(key.project_id,'ech-el-bee-fsm');
initializeApp({credential:cert(key),projectId:key.project_id});
const db=getFirestore();
async function main(){
  const manifest=JSON.parse(fs.readFileSync(path.join(root,'outputs/android-release/milesweb-build61/android-release-61.json')));
  assert.equal(manifest.versionCode,61);assert.equal(manifest.releaseNotes,'');
  const health=await(await fetch('https://echelbee.in/fsm-api/health')).json();assert.equal(health.ready,true);assert.equal(health.build,61);
  const version=await(await fetch('https://echelbee.in/fsm-portal/version.json?verify=60')).json();assert.equal(version.build,'61');assert.equal(version.version,manifest.versionName);
  const url='https://echelbee.in/fsm-portal/app-updates/EchElBeeFSM_build_61.apk';
  const response=await fetch(url,{signal:AbortSignal.timeout(240000)});assert.equal(response.status,200);
  const hash=crypto.createHash('sha256');let bytes=0;
  for await(const chunk of response.body){hash.update(chunk);bytes+=chunk.length;}
  assert.equal(bytes,manifest.sizeBytes);assert.equal(hash.digest('hex'),manifest.sha256);
  console.log('Public APK size and SHA-256 exactly match signed local artifact.');
  const report={checkedAt:new Date().toISOString(),url,...manifest,downloadVerified:true,published:false};
  if(process.argv.includes('--publish')){
    const verification=JSON.parse(fs.readFileSync(path.join(root,'outputs/deploy/build61-live-verification.json')));
    assert(verification.results.length>=12 && verification.results.every(r=>r.passed),'Live verification must pass before publishing');
    const administrator=await getAuth().getUserByEmail('support@echelbee.in');
    const profile=await db.doc('users/'+administrator.uid).get();assert.equal(profile.get('role'),'admin');assert.equal(profile.get('accountStatus'),'active');
    const ref=db.doc('appReleases/android');const old=await ref.get();
    const backup=path.join(privateFolder,'backup-before-build61','android-release.json');
    fs.mkdirSync(path.dirname(backup),{recursive:true,mode:0o700});
    if(!fs.existsSync(backup))fs.writeFileSync(backup,JSON.stringify(old.data()||{},null,2),{flag:'wx',mode:0o600});
    await db.runTransaction(async tx=>{
      const current=await tx.get(ref);assert((current.get('versionCode')||0)<=61,'A newer release exists');
      tx.set(ref,{...manifest,enabled:true,publishedByUid:administrator.uid,publishedAt:FieldValue.serverTimestamp()});
    });
    assert.equal((await ref.get()).get('versionCode'),61);report.published=true;
    console.log('Build 61 published as the single latest Android release; release notes empty.');
  }
  fs.writeFileSync(path.join(root,'outputs/deploy/build61-publication.json'),JSON.stringify(report,null,2));
}
main().catch(error=>{console.error(error.message);process.exitCode=1;}).finally(()=>db.terminate());
