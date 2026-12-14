"use strict";
const fs=require('node:fs'),path=require('node:path');
(async()=>{
 const auth=require(path.join(process.env.FIREBASE_TOOLS_ROOT,'lib/auth')),account=auth.getGlobalDefaultAccount();if(!account)throw Error('Firebase owner session is unavailable');
 const token=await auth.getAccessToken(account.tokens.refresh_token,['https://www.googleapis.com/auth/cloud-platform','https://www.googleapis.com/auth/firebase']);
 async function call(url,body){const r=await fetch(url,{method:body?'POST':'GET',headers:{Authorization:'Bearer '+token.access_token,'Content-Type':'application/json'},...(body?{body:JSON.stringify(body)}:{})});if(!r.ok)throw Error('Google configuration request returned HTTP '+r.status);return r.json();}
 const project='ech-el-bee-fsm',service='https://serviceusage.googleapis.com/v1/projects/'+project+'/services/fcm.googleapis.com';
 const current=await call(service);let enabled=current.state==='ENABLED';if(!enabled&&process.argv.includes('--apply')){const operation=await call(service+':enable',{});for(let i=0;i<12;i++){const result=await call('https://serviceusage.googleapis.com/v1/'+operation.name);if(result.done){if(result.error)throw Error('Messaging API could not be enabled');enabled=true;break;}await new Promise(resolve=>setTimeout(resolve,1000));}}
 const base='https://cloudresourcemanager.googleapis.com/v1/projects/'+project,policy=await call(base+':getIamPolicy',{}),member='serviceAccount:fsm-milesweb-runtime@'+project+'.iam.gserviceaccount.com',role='roles/firebasecloudmessaging.admin';
 const already=policy.bindings?.some(b=>b.role===role&&b.members?.includes(member));
 const folder=process.env.FSM_PRIVATE_DIR;if(!folder||!path.isAbsolute(folder))throw Error('Private backup directory required');fs.mkdirSync(folder,{recursive:true,mode:0o700});const backup=path.join(folder,'iam-before-messaging.json');if(!fs.existsSync(backup))fs.writeFileSync(backup,JSON.stringify(policy,null,2),{mode:0o600,flag:'wx'});
 if(!already&&process.argv.includes('--apply')){const binding=policy.bindings?.find(b=>b.role===role&&!b.condition);if(binding)binding.members.push(member);else(policy.bindings||=[]).push({role,members:[member]});await call(base+':setIamPolicy',{policy});}
 console.log(JSON.stringify({messagingApiEnabled:enabled,sendRoleConfigured:already||process.argv.includes('--apply'),applied:process.argv.includes('--apply')}));
})().catch(e=>{console.error(e.message);process.exitCode=1;});
