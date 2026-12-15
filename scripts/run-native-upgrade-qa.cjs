"use strict";
const fs=require('node:fs'),path=require('node:path'),{spawnSync,spawn}=require('node:child_process');
const folder=process.env.FSM_QA_PRIVATE_DIR;if(!folder||!path.isAbsolute(folder))throw Error('Private test directory required');
const account=JSON.parse(fs.readFileSync(path.join(folder,'qa-accounts.json'),'utf8'));if(account.project!=='local-emulators-only')throw Error('Synthetic emulator accounts required');
const adb=path.join(process.env.LOCALAPPDATA,'Android/Sdk/platform-tools/adb.exe');
function run(args){const result=spawnSync(adb,['-s','emulator-5554',...args],{encoding:'utf8',maxBuffer:8*1024*1024});if(result.status!==0)throw Error('Android test command failed: '+args[0]);return result.stdout;}
run(['install','-r','build/app/outputs/apk/debug/app-debug.apk']);run(['install','-r','build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk']);
for(const permission of ['ACCESS_COARSE_LOCATION','ACCESS_FINE_LOCATION','ACCESS_BACKGROUND_LOCATION','POST_NOTIFICATIONS'])run(['shell','pm','grant','in.echelbee.fsm','android.permission.'+permission]);
run(['emu','geo','fix','75.80','26.85']);
(async()=>{
 const args=['-s','emulator-5554','shell','am','instrument','-w','-r','-e','qaPassword',account.password,...(process.env.FSM_QA_TEST_CLASS ? ['-e','class',process.env.FSM_QA_TEST_CLASS] : []),'in.echelbee.fsm.test/androidx.test.runner.AndroidJUnitRunner'];
 const child=spawn(adb,args,{stdio:['ignore','pipe','pipe']});let evidence='';child.stdout.on('data',b=>evidence+=b.toString());child.stderr.on('data',b=>evidence+=b.toString());
 // The emulator has no physical GPS radio: inject fresh fixes continuously.
 const feed=setInterval(()=>run(['emu','geo','fix','75.80','26.85']),1000);
 try{await new Promise((resolve,reject)=>{child.on('exit',resolve);child.on('error',reject);});}finally{clearInterval(feed);}
 fs.writeFileSync(path.join(folder,'native-lifecycle-results.txt'),evidence,{mode:0o600});const passed=(process.env.FSM_QA_TEST_CLASS ? /OK \(1 test\)/ : /OK \(3 tests\)/).test(evidence);console.log(JSON.stringify({passed,results:path.join(folder,'native-lifecycle-results.txt')}));if(!passed)process.exitCode=1;
})().catch(e=>{console.error(e.message);process.exitCode=1;});
