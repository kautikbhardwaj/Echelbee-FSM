"use strict";
const fs=require('node:fs');
const path=require('node:path');
const assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
const sdk=require('node:module').createRequire(path.join(root,'milesweb-backend/package.json'));
const {initializeApp,cert}=sdk('firebase-admin/app');
const {getAuth}=sdk('firebase-admin/auth');
const {getFirestore,FieldValue}=sdk('firebase-admin/firestore');
const privateFolder=process.env.FSM_PRIVATE_DIR;
assert(privateFolder,'FSM_PRIVATE_DIR is required');
const key=JSON.parse(fs.readFileSync(path.join(privateFolder,'service-account.json')));
assert.equal(key.project_id,'ech-el-bee-fsm');
initializeApp({credential:cert(key),projectId:key.project_id});
const db=getFirestore();
async function main(){
  const manifest=JSON.parse(fs.readFileSync(path.join(root,'outputs/android-release/milesweb-build63/android-release-63.json')));
  assert.equal(manifest.versionCode,63);assert.equal(manifest.versionName,'1.1.47');assert.equal(manifest.releaseNotes,'');
  const health=await(await fetch('https://echelbee.in/fsm-api/health')).json();assert.equal(health.ready,true);assert.equal(health.build,63);assert.equal(health.version,manifest.versionName);
  const version=await(await fetch('https://echelbee.in/fsm-portal/version.json?verify=63')).json();assert.equal(version.build,'63');assert.equal(version.version,manifest.versionName);
  const url='https://echelbee.in/fsm-portal/app-updates/EchElBeeFSM_build_63.apk';
  const response=await fetch(url,{method:'HEAD',signal:AbortSignal.timeout(30000)});assert.equal(response.status,200);
  assert.equal(Number(response.headers.get('content-length')),manifest.sizeBytes);
  const contentType=(response.headers.get('content-type')||'').toLowerCase();
  assert(contentType.includes('android.package-archive')||contentType.includes('application/octet-stream'),'Public URL must serve an APK content type');
  assert(response.headers.get('etag'),'Public APK upload must have a stable host ETag');
  const localApk=path.join(root,'outputs/android-release/milesweb-build63/EchElBeeFSM_build_63.apk');
  const localHash=require('node:crypto').createHash('sha256').update(fs.readFileSync(localApk)).digest('hex');
  assert.equal(localHash,manifest.sha256);
  console.log('Build 63 backend, web version, public APK URL and exact public size are verified; local APK SHA-256 matches its manifest.');
  const report={checkedAt:new Date().toISOString(),url,...manifest,publicSizeVerified:true,localArtifactHashVerified:true,publicBytesFullyHashed:false,published:false};
  if(process.argv.includes('--publish')){
    const baseline=JSON.parse(fs.readFileSync(path.join(root,'outputs/deploy/build62-live-verification.json')));
    assert(baseline.results.length>=12&&baseline.results.every(r=>r.passed),'Build62 production feature verification must remain fully green');
    const administrator=await getAuth().getUserByEmail('support@echelbee.in');
    const profile=await db.doc('users/'+administrator.uid).get();assert.equal(profile.get('role'),'admin');assert.equal(profile.get('accountStatus'),'active');
    const ref=db.doc('appReleases/android');const old=await ref.get();
    const backup=path.join(privateFolder,'backup-before-build63','android-release.json');
    fs.mkdirSync(path.dirname(backup),{recursive:true,mode:0o700});
    if(!fs.existsSync(backup))fs.writeFileSync(backup,JSON.stringify(old.data()||{},null,2),{flag:'wx',mode:0o600});
    await db.runTransaction(async tx=>{const current=await tx.get(ref);assert((current.get('versionCode')||0)<=63,'A newer release exists');tx.set(ref,{...manifest,enabled:true,publishedByUid:administrator.uid,publishedAt:FieldValue.serverTimestamp()});});
    assert.equal((await ref.get()).get('versionCode'),63);report.published=true;
    console.log('Build63 is published as the single latest Android release. Release notes remain empty.');
  }
  fs.writeFileSync(path.join(root,'outputs/deploy/build63-publication.json'),JSON.stringify(report,null,2));
}
main().catch(error=>{console.error(error.message);process.exitCode=1;}).finally(()=>db.terminate());
