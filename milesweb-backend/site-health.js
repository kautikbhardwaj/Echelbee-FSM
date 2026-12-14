"use strict";
const fs=require('node:fs/promises'),path=require('node:path');
const ENTRY="<?php\ndefine('WP_USE_THEMES', true);\nrequire __DIR__ . '/wp-blog-header.php';\n";
function createSiteHealth(c){
 const root=path.resolve(c.config.publicWebsiteDirectory||path.join(__dirname,'../public_html'));let timer;
 async function check(){
  if(c.config.testMode)return {skipped:true};
  const exists=async name=>fs.stat(path.join(root,name)).then(s=>s.isFile()).catch(e=>{if(e.code==='ENOENT')return false;throw e;});
  if(await exists('index.php')||await exists('index.html'))return {healthy:true};
  if(!(await exists('wp-blog-header.php')))throw Error('Public site entry and WordPress front controller are unavailable');
  const handle=await fs.open(path.join(root,'index.php'),'wx',0o644).catch(e=>{if(e.code==='EEXIST')return null;throw e;});if(!handle)return {healthy:true};try{await handle.writeFile(ENTRY,'utf8');await handle.sync();}finally{await handle.close();}
  await c.db.collection('systemIssues').add({type:'website_entry_restored',severity:'resolved',status:'resolved',reason:'The missing WordPress front controller was restored without modifying any existing website file.',createdAt:c.stamp(),resolvedAt:c.stamp()});return {healthy:true,repaired:true};
 }
 function start(){const run=()=>check().catch(e=>console.error('Public website health check',e.code||e.name));run();timer=setInterval(run,600000);timer.unref();}
 return {check,start,stop:()=>clearInterval(timer)};
}
module.exports={createSiteHealth};
