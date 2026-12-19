"use strict";
const fs=require('node:fs');const path=require('node:path');
const sqlite=require('node:sqlite');const Database=sqlite.Database||sqlite.DatabaseSync;
const {FieldPath}=require('firebase-admin/firestore');
const {digest,brandKey,serialKey,text}=require('./workflow-domain');
function encode(value){
  if(value?.toMillis && Number.isInteger(value.seconds))return {__firestoreType:'timestamp',seconds:value.seconds,nanoseconds:value.nanoseconds};
  if(value?.path&&value?.firestore)return {__firestoreType:'reference',path:value.path};
  if(Array.isArray(value))return value.map(encode);
  if(value&&typeof value==='object')return Object.fromEntries(Object.entries(value).map(([k,v])=>[k,encode(v)]));
  return value===undefined?null:value;
}
function openRelationalStore(filename){
  if(filename!==':memory:')fs.mkdirSync(path.dirname(filename),{recursive:true,mode:0o700});
  const sql=new Database(filename,{enableForeignKeyConstraints:true,timeout:5000});
  const manufacturerSchema=sql.prepare("SELECT sql FROM sqlite_master WHERE type='table' AND name='manufacturers'").get()?.sql||'';
  if(manufacturerSchema&&!manufacturerSchema.includes('KONICA_MINOLTA')){
    sql.exec('PRAGMA foreign_keys=OFF; BEGIN IMMEDIATE; CREATE TABLE manufacturers_expanded(id TEXT PRIMARY KEY CHECK(id IN (\'RICOH\',\'SHARP\',\'KONICA_MINOLTA\',\'UNIDENTIFIED\'))); INSERT INTO manufacturers_expanded SELECT id FROM manufacturers; DROP TABLE manufacturers; ALTER TABLE manufacturers_expanded RENAME TO manufacturers; COMMIT; PRAGMA foreign_keys=ON;');
  }
  sql.exec(fs.readFileSync(path.join(__dirname,'db/schema.sql'),'utf8'));
  if(filename!==':memory:')fs.chmodSync(filename,0o600);
  const run=(query,...args)=>sql.prepare(query).run(...args);
  const get=(query,...args)=>sql.prepare(query).get(...args);
  const getMigrationCheckpoint=collectionPath=>get('SELECT last_document_id AS lastDocumentId,complete,updated_at AS updatedAt FROM migration_checkpoints WHERE collection_path=?',collectionPath)||null;
  const saveMigrationCheckpoint=(collectionPath,lastDocumentId,complete=false)=>run('INSERT INTO migration_checkpoints(collection_path,last_document_id,complete,updated_at) VALUES(?,?,?,?) ON CONFLICT(collection_path) DO UPDATE SET last_document_id=excluded.last_document_id,complete=excluded.complete,updated_at=excluded.updated_at',collectionPath,lastDocumentId||null,complete?1:0,new Date().toISOString());
  const migrationCheckpointStatus=()=>sql.prepare('SELECT collection_path AS collectionPath,last_document_id AS lastDocumentId,complete,updated_at AS updatedAt FROM migration_checkpoints ORDER BY collection_path').all();
  const uid=value=>{if(!value)return null;run('INSERT OR IGNORE INTO principals(uid) VALUES(?)',String(value));return String(value);};
  const machine=value=>{if(!value)return null;run("INSERT OR IGNORE INTO machines(id,manufacturer_id) VALUES(?,'UNIDENTIFIED')",String(value));return String(value);};
  const customer=value=>{if(!value)return null;run('INSERT OR IGNORE INTO customers(id) VALUES(?)',String(value));return String(value);};
  const time=value=>value?.toDate?.().toISOString()|| (typeof value==='string'?value:null);
  const entityTables={attendanceViolations:'attendance_violations',lateArrivalPenaltyLedger:'leave_deduction_approvals',payrollDeductionApprovals:'payroll_deduction_approvals'};
  function project(sourcePath,data,removed=false){
    const json=JSON.stringify(encode(data)),hash=digest([json,removed]);
    if(get('SELECT revision_hash FROM source_records WHERE path=?',sourcePath)?.revision_hash===hash)return false;
    const segments=sourcePath.split('/'),collection=segments.at(-2),id=segments.at(-1),at=new Date().toISOString();
    sql.exec('BEGIN IMMEDIATE');
    try{
      run('INSERT INTO source_records VALUES(?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET revision_hash=excluded.revision_hash,payload=excluded.payload,archived=excluded.archived,synchronized_at=excluded.synchronized_at',sourcePath,hash,json,removed?1:0,at);
      run('INSERT OR IGNORE INTO source_revisions VALUES(?,?,?,?,?)',sourcePath,hash,json,removed?1:0,at);
      if(collection==='users'){
        run('INSERT INTO principals VALUES(?,?,?,?) ON CONFLICT(uid) DO UPDATE SET username=excluded.username,archived=excluded.archived,payload=excluded.payload',id,data.username||null,data.isDeleted||removed?1:0,json);
        run('INSERT INTO employee_web_permissions VALUES(?,?,?,?) ON CONFLICT(uid) DO UPDATE SET enabled=excluded.enabled,revision=excluded.revision,payload=excluded.payload',id,data.webAccessEnabled===true?1:0,data.webAccessRevision||0,json);
      }else if(collection==='customers')run('INSERT INTO customers VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,payload=excluded.payload',id,data.name||data.customerName||'',json);
      else if(collection==='machines'){
        const brand=brandKey(data.brand||data.manufacturer),model=text(data.model),modelId=model?digest([brand,model.toUpperCase()]):null,serial=serialKey(data.serialNumber),identity=serial&&!data.isDeleted&&!data.mergedInto?digest(serial):null;
        if(modelId)run('INSERT OR IGNORE INTO machine_models VALUES(?,?,?)',modelId,brand,model);
        const duplicate=identity?get('SELECT id FROM machines WHERE identity_key=? AND id<>?',identity,id):null;
        if(duplicate)run('INSERT OR REPLACE INTO integrity_conflicts VALUES(?,?,?,?,?,0)',digest(sourcePath),sourcePath,'Duplicate normalized machine identity',JSON.stringify({machineId:id,otherMachineId:duplicate.id}),at);
        if(data.mergedInto)machine(data.mergedInto);
        run('INSERT INTO machines VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET manufacturer_id=excluded.manufacturer_id,model_id=excluded.model_id,customer_id=excluded.customer_id,serial_key=excluded.serial_key,identity_key=excluded.identity_key,organization=excluded.organization,location=excluded.location,service_mode=excluded.service_mode,needs_review=excluded.needs_review,archived=excluded.archived,merged_into=excluded.merged_into,payload=excluded.payload',id,brand,modelId,customer(data.customerId),serial||null,duplicate?null:identity,data.customerName||data.organizationName||'',data.location||'',data.serviceMode||'on_call',data.needsReview||duplicate||brand==='UNIDENTIFIED'?1:0,data.isDeleted||removed?1:0,data.mergedInto||null,json);
        run('DELETE FROM machine_readers WHERE machine_id=?',id);for(const reader of data.historyReaderUids||[])run('INSERT OR IGNORE INTO machine_readers VALUES(?,?)',id,uid(reader));
        if(data.contractNumber||data.amcStartDate||data.amcEndDate)run('INSERT OR REPLACE INTO machine_contracts VALUES(?,?,?,?,?,?)',id,id,data.serviceMode||'on_call',data.amcStartDate||null,data.amcEndDate||null,json);
      }else if(collection==='counterReadings'){
        const m=machine(segments[1]),record=sourcePath;
        run('INSERT INTO counter_readings VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET observed_at=excluded.observed_at,epoch=excluded.epoch,status=excluded.status,payload=excluded.payload',record,m,uid(data.submittedByUid),data.observedAt||null,data.epoch||0,data.status||'pending_verification',json);
        for(const [field,value]of Object.entries(data.counters||{}))if(Number.isSafeInteger(value)&&value>=0)run('INSERT OR REPLACE INTO counter_values VALUES(?,?,?)',record,field,value);
        run('INSERT OR REPLACE INTO ocr_extractions VALUES(?,?,?,?)',record,data.originalText||'',typeof data.confidence==='number'?data.confidence:null,json);
        for(const attachment of data.attachmentIds||[]){run('INSERT OR IGNORE INTO attachments(id,payload) VALUES(?,?)',attachment,'{}');run('INSERT OR IGNORE INTO machine_attachments VALUES(?,?)',m,attachment);}
      }else if(collection==='serviceHistory'){
        const m=machine(segments[1]),record=sourcePath;
        run('INSERT INTO service_records VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET performed_at=excluded.performed_at,payload=excluded.payload',record,m,data.workOrderId||id,time(data.performedAt||data.completedAt),json);
        if((data.type||data.workType)==='installation')run('INSERT OR REPLACE INTO installation_records VALUES(?,?,?,?,?)',record,m,data.workOrderId||id,time(data.performedAt||data.completedAt),json);
        for(const [i,part]of (Array.isArray(data.replacementParts||data.parts)?data.replacementParts||data.parts:[]).entries()){
          const name=typeof part==='string'?part:part.name||part.description||part.partName||'';
          const table=/toner|ink|cartridge|consumable/i.test(name)?'consumables_history':'parts_replacements';
          run(`INSERT OR REPLACE INTO ${table} VALUES(?,?,?,?,?)`,record+'_'+i,record,m,name,JSON.stringify(encode(part)));
        }
      }else if(collection==='timeline'){
        const m=machine(segments[1]);run('INSERT OR REPLACE INTO lifecycle_events VALUES(?,?,?,?,?)',sourcePath,m,data.type||'',time(data.createdAt),json);
        run('INSERT OR REPLACE INTO machine_audits VALUES(?,?,?,?,?)',sourcePath,m,uid(data.actorUid),time(data.createdAt),json);
        if(data.updatedValue?.customerId)run('INSERT OR REPLACE INTO customer_assignment_history VALUES(?,?,?,?,?)',sourcePath,m,customer(data.updatedValue.customerId),time(data.createdAt),json);
        if(data.updatedValue?.siteAddress||data.updatedValue?.location)run('INSERT OR REPLACE INTO machine_location_history VALUES(?,?,?,?,?)',sourcePath,m,time(data.createdAt),data.updatedValue.location||data.updatedValue.siteAddress,json);
      }else if(collection==='machineAttachments')run('INSERT INTO attachments VALUES(?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET owner_uid=excluded.owner_uid,sha256=excluded.sha256,mime=excluded.mime,size=excluded.size,payload=excluded.payload',id,uid(data.ownerUid),data.sha256||null,data.mime||null,data.size||0,json);
      else if(collection==='machineReviewQueue')run('INSERT OR REPLACE INTO machine_reviews VALUES(?,?,?,?,?)',id,machine(data.machineId),data.status||'',data.assignedToUsername||'',json);
      else if(collection==='counterOcrTemplates')run('INSERT OR REPLACE INTO ocr_templates VALUES(?,?,?)',id,brandKey(data.brand),json);
      else if(collection==='attendanceViolations')run('INSERT OR REPLACE INTO attendance_violations VALUES(?,?,?,?,?,?)',id,uid(data.userId),data.period||'',data.date||'',data.category||'',json);
      else if(entityTables[collection])run(`INSERT OR REPLACE INTO ${entityTables[collection]} VALUES(?,?,?,?)`,id,uid(data.userId),data.period||'',json);
      else if(collection==='monthlyAttendance')run('INSERT INTO monthly_attendance VALUES(?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET revision=excluded.revision,locked=excluded.locked,payload=excluded.payload',id,uid(data.userId),data.period||'',data.revision||0,data.locked?1:0,json);
      else if(collection==='payrollEntries'){
        let approval=data.attendanceApprovalId||null;
        if(approval&&!get('SELECT id FROM monthly_attendance WHERE id=?',approval))run("INSERT OR IGNORE INTO monthly_attendance VALUES(?,?,?,0,0,'{}')",approval,uid(data.userId),data.period||'');
        run('INSERT INTO payroll_records VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET attendance_id=excluded.attendance_id,status=excluded.status,net_pay=excluded.net_pay,payload=excluded.payload',id,uid(data.userId),data.period||'',approval,data.status||'',Number(data.netPay)||0,json);
      }else if(collection==='notifications')run('INSERT OR REPLACE INTO notification_history VALUES(?,?,?,?,?,?,?)',id,uid(data.userId||data.recipientUid),data.category||data.type||'',data.severity||'information',data.status||'',time(data.createdAt),json);
      sql.exec('COMMIT');return true;
    }catch(error){
      sql.exec('ROLLBACK');
      if(!/UNIQUE constraint failed|NOT NULL constraint failed|CHECK constraint failed/.test(error.message))throw error;
      // A malformed legacy row is preserved verbatim and quarantined for review.
      // Never drop a historical record to make a migration appear successful.
      sql.exec('BEGIN IMMEDIATE');
      try{
        run('INSERT INTO source_records VALUES(?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET revision_hash=excluded.revision_hash,payload=excluded.payload,archived=excluded.archived,synchronized_at=excluded.synchronized_at',sourcePath,hash,json,removed?1:0,at);
        run('INSERT OR IGNORE INTO source_revisions VALUES(?,?,?,?,?)',sourcePath,hash,json,removed?1:0,at);
        run('INSERT OR REPLACE INTO integrity_conflicts VALUES(?,?,?,?,?,0)',digest(sourcePath),sourcePath,error.message.slice(0,300),json,at);sql.exec('COMMIT');return true;
      }catch(failure){sql.exec('ROLLBACK');throw failure;}
    }
  }
  function listMachines({brand='',serviceMode='',search='',incomplete=false,uid:reader=null,limit=100,offset=0}={}){
    const predicates=['m.archived=0','m.merged_into IS NULL'],args=[];
    if(brand){predicates.push('m.manufacturer_id=?');args.push(brand);}
    if(serviceMode){predicates.push('m.service_mode=?');args.push(serviceMode);}
    if(incomplete)predicates.push("(m.needs_review=1 OR m.serial_key IS NULL OR m.model_id IS NULL OR m.organization='')");
    if(reader){predicates.push('EXISTS(SELECT 1 FROM machine_readers r WHERE r.machine_id=m.id AND r.uid=?)');args.push(reader);}
    if(search){predicates.push('(m.organization LIKE ? ESCAPE \'\\\' OR m.serial_key LIKE ? ESCAPE \'\\\' OR m.location LIKE ? ESCAPE \'\\\' OR m.payload LIKE ? ESCAPE \'\\\')');const q='%'+search.replace(/[\\%_]/g,'\\$&')+'%';args.push(q,q,q,q);}
    const where=predicates.join(' AND '),total=get('SELECT COUNT(*) n FROM machines m WHERE '+where,...args).n;
    const rows=sql.prepare('SELECT m.id,m.payload FROM machines m WHERE '+where+' ORDER BY m.organization,m.id LIMIT ? OFFSET ?').all(...args,Math.min(500,Math.max(1,limit)),Math.max(0,offset));
    const decode=(key,value)=>value?.__firestoreType==='timestamp'?new Date(value.seconds*1000+value.nanoseconds/1e6).toISOString():value;
    return {total,rows:rows.map(r=>({...JSON.parse(r.payload,decode),id:r.id})),offset,nextOffset:offset+rows.length<total?offset+rows.length:null};
  }
  function statistics(reader=null){
    const scope=reader?' AND EXISTS(SELECT 1 FROM machine_readers r WHERE r.machine_id=m.id AND r.uid=?)':'',args=reader?[reader]:[],where='m.archived=0 AND m.merged_into IS NULL'+scope;
    const counts={all:0,RICOH:0,SHARP:0,KONICA_MINOLTA:0,UNIDENTIFIED:0,incomplete:0,amc:0,on_call:0};
    for(const row of sql.prepare('SELECT manufacturer_id,service_mode,needs_review,model_id,serial_key,organization FROM machines m WHERE '+where).all(...args)){counts.all++;counts[row.manufacturer_id]++;counts[row.service_mode==='amc'?'amc':'on_call']++;if(row.needs_review||!row.model_id||!row.serial_key||!row.organization)counts.incomplete++;}
    return counts;
  }
  return {sql,project,listMachines,statistics,getMigrationCheckpoint,saveMigrationCheckpoint,migrationCheckpointStatus,integrity:()=>({foreignKeyErrors:sql.prepare('PRAGMA foreign_key_check').all(),check:sql.prepare('PRAGMA quick_check').get(),records:get('SELECT COUNT(*) n FROM source_records').n,conflicts:get('SELECT COUNT(*) n FROM integrity_conflicts WHERE resolved=0').n}),backup:target=>sqlite.backup(sql,target),close:()=>sql.close()};
}
function createRelationalProjection({db,filename,primaryStore=null,log=console.error}){
  const store=openRelationalStore(filename),expected=new Set(),ready=new Set();let lastError=null,lastErrorDetail=null,backupDate=null,backupBusy=false,closed=false,syncBusy=false,syncTimer=null,syncCollectionName=null,syncPagePending=0,mirrorLastError=null,mirrorLastSuccessAt=null,mirrorTotal=0;
  // Keep this inventory aligned with top-level collections used by the clients.
  // Collections are paged sequentially: opening 70 full Firestore listeners at
  // once retains every initial snapshot in memory and can restart small hosts.
  // Prioritize identity and operational data. If Firestore quota permits only
  // a partial first pass, the records needed for MySQL-backed sign-in and
  // day-to-day work are copied before marketing and archive collections.
  const roots=[
    'users','loginDirectory','employeeCodes','activeEmployeeSessions','employeeSessionEvents','passwordResetRequests',
    'appSettings','attendancePolicyVersions','holidays','holidayChanges','attendance','attendanceDays',
    'attendanceArchives','attendanceChangeRequests','attendanceViolationReviews','attendanceViolations','monthlyAttendance',
    'leaveRequests','leaveAdjustmentLedger','lateArrivalPenaltyLedger','lateArrivalPenaltyRequests','latePenaltyReversals',
    'payrollEntries','payrollAdjustments','payrollClarifications','payrollDeductionApprovals','salaryRecords','payslipTemplates',
    'serviceCalls','machines','customers','serviceHistory','timeline','counterDefinitions','counterOcrTemplates',
    'counterReadings','counterSubmissions','machineAttachments','machineImportRows','machineMergeJobs','machineReviewQueue',
    'locations','currentLocations','locationAttemptEvents','locationFailureStates','locationOverrides','locationRequestEvents','locationRequests','monitoringPreferences',
    'notifications','supportAlerts','systemIssues','auditLogs','trash','appReleases',
    'salesLeads','salesLeadEvents','salesProducts','salesProductEvents','salesTenders','salesTenderEvents',
    'salesQuotations','salesQuotationEvents','salesQuotationVersions','leadSources','crawlRuns',
    'adminCommunicationSettings','adminEmailRecords','adminPhoneCalls','callEvents',
  ];
  const pageSize=10,mirrorConcurrency=3;
  const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
  let lastFailedCollection=null,lastAttemptAt=null,lastSweepCompletedAt=null,nextRetryAt=null,lastSweepDurationMs=null,sweepCount=0,quotaRetryCount=0,syncPhase='idle';
  const retryableReadError=error=>['8','resource-exhausted','unavailable','deadline-exceeded','aborted','ECONNRESET','ETIMEDOUT'].includes(String(error?.code||''));
  async function readPage(query,name){
    let attempt=0;
    while(!closed){
      try{return await query.get();}
      catch(error){
        attempt++;
        const code=String(error?.code||error?.name||'firestore-read-error');
        lastError=code;
        lastErrorDetail=String(error?.message||'').slice(0,240);
        log('Firestore reconciliation',name,code,attempt,lastErrorDetail);
        // A project quota wall will not clear through a few seconds of local
        // retries. Save the collection cursor and let the normal minute retry
        // schedule resume it without sending more reads into the same limit.
        if(code==='8'&&/quota exceeded/i.test(lastErrorDetail))throw error;
        if(!retryableReadError(error)||attempt>=5)throw error;
        await delay(Math.min(60000,5000*2**(attempt-1)));
      }
    }
    return null;
  }
  async function mirrorPage(documents){
    if(!primaryStore||documents.length===0)return true;
    let succeeded=true;
    syncPagePending=documents.length;
    for(let offset=0;offset<documents.length&&!closed;offset+=mirrorConcurrency){
      const batch=documents.slice(offset,offset+mirrorConcurrency);
      const results=await Promise.allSettled(batch.map(({path,data})=>primaryStore.mirrorFirestoreDocument(path,data,false)));
      for(let index=0;index<results.length;index++){
        const result=results[index];
        if(result.status==='fulfilled'){mirrorTotal++;syncPagePending--;}
        else{
          const documentPath=batch[index].path,error=result.reason;
          mirrorLastError=error?.code||error?.name||'mirror-error';lastError=mirrorLastError;
          log('MySQL mirror',documentPath,mirrorLastError);
          syncPagePending--;succeeded=false;
        }
      }
      if(results.some(result=>result.status==='fulfilled'))mirrorLastSuccessAt=new Date().toISOString();
    }
    syncPagePending=0;
    return succeeded;
  }
  async function syncCollection(collectionRef,name,{includeMachineChildren=false,trackReadiness=true}={}){
    if(trackReadiness)expected.add(name);syncCollectionName=name;
    const checkpoint=store.getMigrationCheckpoint(name);
    let cursor=checkpoint&&!checkpoint.complete?checkpoint.lastDocumentId:null,succeeded=true;
    do{
      if(closed)return;
      let query=collectionRef.orderBy(FieldPath.documentId()).limit(pageSize);
      if(cursor)query=query.startAfter(cursor);
      let snapshot;
      try{snapshot=await readPage(query,name);lastError=null;lastErrorDetail=null;}
    catch(error){succeeded=false;lastFailedCollection=name;lastError=error?.code||error?.name||'firestore-read-error';lastErrorDetail=String(error?.message||'').slice(0,240);break;}
      if(!snapshot){break;}
      if(snapshot.empty){store.saveMigrationCheckpoint(name,null,true);break;}
      const documents=[];
      for(const document of snapshot.docs){
        const data=document.data();
        try{store.project(document.ref.path,data,false);}
        catch(error){succeeded=false;lastError=error?.code||error?.name||'relational-project-error';log('Relational projection',document.ref.path,lastError);}
        documents.push({path:document.ref.path,data});
      }
      if(!await mirrorPage(documents))succeeded=false;
      if(includeMachineChildren){
        for(const document of snapshot.docs){
          for(const child of ['counterReadings','serviceHistory','timeline']){
            if(!await syncCollection(document.ref.collection(child),`machines/${document.id}/${child}`,{trackReadiness:false}))succeeded=false;
          }
        }
      }
      const lastDocument=snapshot.docs.at(-1)||null;
      if(!lastDocument){store.saveMigrationCheckpoint(name,null,true);break;}
      if(succeeded)store.saveMigrationCheckpoint(name,lastDocument.id,snapshot.size<pageSize);
      cursor=lastDocument.id;
      if(snapshot.size<pageSize)break;
      await delay(150);
    }while(!closed);
    const finalCheckpoint=store.getMigrationCheckpoint(name);
    if(trackReadiness&&succeeded&&finalCheckpoint?.complete)ready.add(name);else if(trackReadiness)ready.delete(name);
    return succeeded;
  }
  async function syncSweep(){
    if(syncBusy||closed)return;
    syncBusy=true;syncPhase='synchronizing';lastAttemptAt=new Date().toISOString();nextRetryAt=null;sweepCount++;mirrorLastError=null;lastError=null;
    const checkpointByCollection = new Map(store.migrationCheckpointStatus().map(row => [row.collectionPath, row]));
    const baselineComplete = roots.every(name => checkpointByCollection.get(name)?.complete === true);
    ready.clear();
    for(const name of roots){if(checkpointByCollection.get(name)?.complete===true)ready.add(name);}
    try{
      for(const name of roots){
        if(closed)return;
        // While the first copy is incomplete, retain completed roots and
        // resume at the first unfinished one instead of rereading good pages
        // on every quota retry. Once all roots have a baseline, periodic full
        // sweeps resume so later Firestore changes are reconciled too.
        if(!baselineComplete&&checkpointByCollection.get(name)?.complete===true)continue;
        const completed=await syncCollection(db.collection(name),name,{includeMachineChildren:name==='machines'});
        if(!completed&&['8','resource-exhausted'].includes(String(lastError)))break;
      }
    }catch(error){
      lastError=error?.code||error?.name||'sync-error';
      log('Relational migration sweep',syncCollectionName,lastError);
    }finally{
      lastSweepCompletedAt=new Date().toISOString();
      lastSweepDurationMs=Math.max(0,Date.now()-Date.parse(lastAttemptAt||lastSweepCompletedAt));
      syncPagePending=0;syncCollectionName=null;syncBusy=false;
      if(ready.size===expected.size&&!lastError&&!mirrorLastError){lastErrorDetail=null;lastFailedCollection=null;}
      const quotaLimited=lastError==='8'||lastError==='resource-exhausted'||/quota exceeded/i.test(lastErrorDetail||'');
      if(quotaLimited)quotaRetryCount++;else if(!lastError)quotaRetryCount=0;
      const retryDelay=ready.size===expected.size?5*60*1000:quotaLimited?Math.min(60*60*1000,5*60*1000*2**Math.min(quotaRetryCount-1,8)):60*1000;
      syncPhase=ready.size===expected.size&&!lastError&&!mirrorLastError?'caught-up':quotaLimited?'quota-paused':'waiting-to-retry';
      if(!closed){nextRetryAt=new Date(Date.now()+retryDelay).toISOString();syncTimer=setTimeout(syncSweep,retryDelay);syncTimer.unref();}
    }
  }
  async function dailyBackup(){
    const date=new Date().toISOString().slice(0,10);if(backupDate===date||backupBusy||ready.size!==expected.size)return;
    backupBusy=true;try{const directory=path.join(path.dirname(filename),'database-backups');fs.mkdirSync(directory,{recursive:true,mode:0o700});const destination=path.join(directory,'fsm-'+date+'.sqlite');await store.backup(destination);fs.chmodSync(destination,0o600);backupDate=date;}finally{backupBusy=false;}
  }
  let backupTimer;
  return {...store,start(){roots.forEach(name=>expected.add(name));syncSweep();backupTimer=setInterval(()=>dailyBackup().catch(e=>log('Database backup',e.code||e.name)),60000);backupTimer.unref();},status:()=>({ready:expected.size>0&&ready.size===expected.size,streams:ready.size,expected:expected.size,lastError,lastErrorDetail,backupDate,mysqlMirror:{configured:Boolean(primaryStore),phase:syncPhase,sweepCount,quotaRetryCount,lastAttemptAt,lastSweepCompletedAt,lastSweepDurationMs,nextRetryAt,queued:syncPagePending,synchronizedChangesSinceStart:mirrorTotal,lastError:mirrorLastError,lastSuccessAt:mirrorLastSuccessAt,watchedCollections:expected.size,readyCollections:ready.size,rootCollections:roots.length,completedCollections:store.migrationCheckpointStatus().filter(row=>row.complete).length,checkpointCollections:store.migrationCheckpointStatus().length,caughtUp:Boolean(primaryStore)&&!syncBusy&&expected.size>0&&ready.size===expected.size&&!lastError&&!mirrorLastError,currentCollection:syncCollectionName,pausedCollection:lastFailedCollection}}),stop(){closed=true;clearTimeout(syncTimer);clearInterval(backupTimer);store.close();}};
}
module.exports={openRelationalStore,createRelationalProjection,encode};
