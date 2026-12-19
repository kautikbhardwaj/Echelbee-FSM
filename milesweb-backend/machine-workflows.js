"use strict";
const fs = require('node:fs/promises');
const path = require('node:path');
function createMachineWorkflows(c) {
  const { db, actor, fail, id, reason, stamp, digest, serialKey, brandKey, audit, wire } = c;
  const actions = {};
  const clean = (v, length = 200) => c.text(v).slice(0, length);
  const fields = ['customerName', 'customerId', 'organizationName', 'branch', 'siteAddress', 'location', 'contactName', 'contactPhone', 'contactEmail', 'machineMake', 'model', 'serialNumber', 'installationDate', 'warrantyUntil', 'amcStartDate', 'amcEndDate', 'contractNumber', 'ownership', 'serviceMode', 'status', 'remarks', 'category', 'machineType', 'colourMode', 'manufacturingDetails', 'assetId', 'firmwareVersion', 'department', 'city', 'state', 'postalCode', 'billingAddress', 'ownershipType', 'purchaseOrRental', 'warrantyStartDate', 'warrantyEndDate', 'contractType', 'billingCycle', 'perPageBwRate', 'perPageColourRate', 'contractStatus', 'assignedEngineerUsername', 'installationEngineerUsername', 'firstServiceDate', 'nextServiceDate', 'nextCounterDueDate', 'downtimeMinutes'];
  const uploadRoot = path.resolve(c.config.attachmentDirectory || path.join(__dirname, 'private', 'machine-attachments'));
  async function canRead(who, machineId) {
    const doc = await db.doc('machines/' + id(machineId)).get();
    if (!doc.exists) fail('not-found', 'Machine not found.');
    const row = doc.data();
    if(row.isDeleted)fail('failed-precondition','This machine is in Trash. Restore it before adding activity.');
    if (who.role !== 'admin' && row.createdByUid !== who.uid && !(row.historyReaderUids || []).includes(who.uid)) fail('permission-denied', 'This machine is not assigned to you.');
    if (row.mergedInto) {
      const next = await db.doc('machines/' + id(row.mergedInto)).get();
      if (!next.exists || next.get('mergedInto')) fail('failed-precondition', 'This merged machine requires administrator review.');
      return next;
    }
    return doc;
  }
  async function identityMatch(brand, serial) {
    if (!serial) return null;
    const sentinel = await db.doc('machineIdentities/' + digest(serial)).get();
    if (sentinel.exists) return sentinel.get('machineId');
    // Serial number is the global asset identity; manufacturer/model differences
    // must not create a second machine record. Keep legacy IDs intact.
    const matches = await db.collection('machines').where('serialKey', 'in', [...new Set([serial, serial.toLowerCase()])]).get();
    const same = matches.docs.filter(d => !d.get('isDeleted') && !d.get('mergedInto'));
    if (same.length > 1) fail('failed-precondition', 'Several legacy records match this identity. An administrator must merge them first.');
    return same[0]?.id || null;
  }
  async function ensureCustomer(input,who){
    if(input.customerId){const existing=await db.doc('customers/'+id(input.customerId)).get();if(existing.exists&&!existing.get('isDeleted'))return existing.id;}
    const name=clean(input.organizationName||input.customerName);if(!name)return '';
    const normalize=value=>clean(value,2000).toLowerCase().replace(/\s+/g,' '),address=clean(input.siteAddress,2000),phone=clean(input.contactPhone);
    const siteKey=address?normalize(name)+'|'+normalize(address):'';
    const key='record:'+normalize(name)+'|'+normalize(phone)+'|'+normalize(address);
    const keyed=await db.collection('customers').where(siteKey?'organizationSiteKey':'customerKey','==',siteKey||key).limit(1).get();
    if(!keyed.empty&&!keyed.docs[0].get('isDeleted'))return keyed.docs[0].id;
    const sameName=await db.collection('customers').where('name','==',name).limit(50).get();
    const candidates=sameName.docs.filter(d=>!d.get('isDeleted')&&((address&&normalize(d.get('siteAddress'))===normalize(address))||(phone&&normalize(d.get('phone'))===normalize(phone))||(!address&&!phone&&sameName.size===1)));
    if(candidates.length===1)return candidates[0].id;
    const identity=siteKey?'site:'+siteKey:key;let first=0x45d9f3b,second=0x119de1f3;
    for(let i=0;i<identity.length;i++){first=(first*65599+identity.charCodeAt(i))&0x7fffffff;second=(second*131+identity.charCodeAt(i))&0x7fffffff;}
    const ref=db.doc('customers/customer_'+first.toString(16)+'_'+second.toString(16));
    await db.runTransaction(async tx=>{const old=await tx.get(ref);if(old.exists){if(old.get('isDeleted'))fail('failed-precondition','Restore the customer from Trash before linking the machine.');return;}tx.create(ref,{name,customerKey:key,organizationSiteKey:siteKey,phone,siteAddress:address,contactPerson:clean(input.contactName),email:clean(input.contactEmail),isDeleted:false,verificationStatus:'pending_verification',createdAt:stamp(),updatedAt:stamp(),createdByUid:who.uid,createdByUsername:who.username,source:'machine_master'});});
    return ref.id;
  }
  async function upsert(who, input, { source = 'manual', sourceId = null } = {}) {
    let requestedExisting = false;
    if (input.id) {
      const found = await db.doc('machines/' + id(input.id)).get();
      if(found.exists){const existing = await canRead(who, input.id);input = { ...existing.data(), ...input };requestedExisting=true;}
      else if(who.role!=='admin')fail('not-found','Machine not found.');
    }
    if(who.role==='admin'&&input.confirmVerifiedChange===true)reason(input.reason);
    if(!input.customerId&&(input.organizationName||input.customerName))input.customerId=await ensureCustomer(input,who);
    const serial = serialKey(input.serialNumber), brand = brandKey(input.brand || input.manufacturer);
    const matchingId = await identityMatch(brand, serial);
    if (matchingId && who.role !== 'admin') await canRead(who, matchingId);
    if (input.id && matchingId && input.id !== matchingId && requestedExisting) fail('already-exists', 'This serial number already belongs to another machine record.');
    if(matchingId&&!requestedExisting)input.id=matchingId;
    const ref = db.doc('machines/' + (input.id ? id(input.id) : matchingId || db.collection('machines').doc().id));
    if (input.id && (requestedExisting || matchingId)) await canRead(who, input.id);
    const identity = serial ? db.doc('machineIdentities/' + digest(serial)) : null;
    await db.runTransaction(async tx => {
      const refs = [ref, ...(identity ? [identity] : [])];
      const [prior, unique] = await tx.getAll(...refs);
      const outstandingCounters=await tx.get(ref.collection('counterReadings').where('status','==','pending_verification'));
      const masterReviewRef=db.doc('machineReviewQueue/master_'+ref.id),masterReview=await tx.get(masterReviewRef);
      if (unique?.exists && unique.get('machineId') !== ref.id) fail('already-exists', 'Machine identity already registered.');
      const before = prior.data() || {};
      if(before.isDeleted)fail('failed-precondition','Restore this machine from Trash before updating it.');
      const changes = {};
      for (const key of fields) if (typeof input[key] === 'string') changes[key] = clean(input[key], key === 'remarks' || key === 'siteAddress' ? 2000 : 200);
      const incoming = { ...changes, brand, manufacturer: brand, serialNumber: clean(input.serialNumber), serialKey: serial };
      const incomingContacts = Array.isArray(input.contactPersons) ? input.contactPersons
        .filter(person => person && typeof person === 'object')
        .map(person => ({
          name: clean(person.name, 150), phone: clean(person.phone, 40),
          email: clean(person.email, 254), source: clean(person.source || source, 60),
        })).filter(person => person.name && person.phone) : [];
      const protectedFields = ['brand','machineMake','serialKey','model','customerId','customerName','organizationName','siteAddress'];
      const conflicts = Object.entries(incoming).filter(([key, value]) => protectedFields.includes(key) && before[key] && value && before[key] !== value && !(key === 'brand' && before[key] === 'UNIDENTIFIED'));
      const adminVerifiedEdit = who.role === 'admin' && input.confirmVerifiedChange === true;
      if (conflicts.length && !adminVerifiedEdit) {
        const review = db.collection('machineReviewQueue').doc(digest([ref.id, source, sourceId || incoming]));
        tx.set(review, { machineId: ref.id, source, sourceId, proposedChanges: incoming, conflicts: conflicts.map(([field, value]) => ({ field, current: before[field], proposed: value })), status: 'pending', assignedToUsername: '', submittedByUsername: who.username, createdAt: stamp(),updatedAt:stamp() }, { merge: true });
        tx.update(ref, { needsReview: true, updatedAt: stamp() });
      } else {
        if (before.serialKey && before.serialKey !== serial) {
          if (who.role !== 'admin') fail('permission-denied', 'An administrator must change a registered machine identity.');
          const priorIdentity = db.doc('machineIdentities/' + digest(before.serialKey));
          const priorIdentitySnapshot = await tx.get(priorIdentity);
          if (priorIdentitySnapshot.exists && priorIdentitySnapshot.get('machineId') === ref.id) tx.delete(priorIdentity);
        }
        const complete = !!(incoming.machineMake || (brand !== 'UNIDENTIFIED' ? brand : '')) && !!(incoming.organizationName || incoming.customerName);
        const previousContacts = Array.isArray(before.contactPersons) ? before.contactPersons : [];
        const legacyContact = before.contactName && before.contactPhone
          ? [{ name: before.contactName, phone: before.contactPhone, email: before.contactEmail || '', source: 'existing_machine_record' }]
          : [];
        const contacts = [...previousContacts, ...legacyContact, ...incomingContacts];
        const seenContacts = new Set();
        const contactPersons = contacts.filter(person => {
          const key = person.phone.replace(/\D/g, '') || person.name.toLowerCase();
          if (!key || seenContacts.has(key)) return false;
          seenContacts.add(key); return true;
        });
        const next = { ...incoming, contactPersons, customerName: incoming.customerName || incoming.organizationName || before.customerName || '', organizationName: incoming.organizationName || incoming.customerName || before.organizationName || '', serviceMode: ['amc', 'on_call'].includes(incoming.serviceMode) ? incoming.serviceMode : before.serviceMode || 'on_call', status: incoming.status || before.status || 'installed', verificationStatus: adminVerifiedEdit && complete ? 'verified' : before.verificationStatus === 'verified' ? 'verified' : complete ? 'pending_verification' : 'incomplete', needsReview: outstandingCounters.size>0 || (!(adminVerifiedEdit && complete) && before.verificationStatus !== 'verified'), isDeleted: false, createdByUid: before.createdByUid || who.uid, createdByUsername: before.createdByUsername || who.username, historyReaderUids: [...new Set([...(before.historyReaderUids || []), ...(who.role === 'employee' ? [who.uid] : [])])], createdAt: before.createdAt || stamp(), updatedAt: stamp(), updatedByUsername: who.username, revision: Number(before.revision || 0) + 1 };
        if (adminVerifiedEdit) { next.verifiedByUsername = who.username; next.verifiedAt = stamp(); }
        tx.set(ref, next, { merge: true });
        if(next.verificationStatus!=='verified')tx.set(masterReviewRef,{machineId:ref.id,source,status:'pending',submittedByUsername:who.username,reason:'Verify the machine make and organization details. Model and serial number are optional.',createdAt:masterReview.get('createdAt')||stamp(),updatedAt:stamp()},{merge:true});
        else if(masterReview.exists&&masterReview.get('status')!=='completed')tx.update(masterReviewRef,{status:'completed',reviewReason:clean(input.reason)||'Master details verified',reviewedByUsername:who.username,updatedAt:stamp()});
        if (identity) tx.set(identity, { machineId: ref.id, brand, serialKey: serial, updatedAt: stamp() });
        const timeline = ref.collection('timeline').doc();
        tx.create(timeline, { type: prior.exists ? 'machine_updated' : 'registered', source, sourceId, actorUsername: who.username, actorUid: who.uid, previousValue: before, updatedValue: incoming, remarks: clean(input.reason || input.remarks, 2000), createdAt: stamp() });
      }
      audit(tx, who, 'machine_' + (prior.exists ? 'updated' : 'registered'), ref.path, before, incoming, clean(input.reason || source, 2000));
    });
    return ref.id;
  }
  actions.machineBulkImport = async ({auth,data})=>{
    const who=await actor(auth,{administrator:true});
    if(!/^[a-f0-9]{64}$/.test(data.batchId||'')||!Number.isInteger(data.offset)||data.offset<0||data.offset>1000000||!Array.isArray(data.rows)||!data.rows.length||data.rows.length>50)fail('invalid-argument','Upload between one and 50 machine rows per batch.');
    const results=[];
    for(const[index,row]of data.rows.entries()){
      const rowIndex=data.offset+index,key=digest([data.batchId,rowIndex]),receipt=db.doc('machineImportRows/'+key);
      try{
        const existing=await receipt.get();if(existing.exists){results.push({row:rowIndex+2,machineId:existing.get('machineId'),saved:true,reused:true});continue;}
        const input={...row,id:'import_'+key};delete input.confirmVerifiedChange;
        if(row.serviceMode)input.serviceMode=/^amc$/i.test(String(row.serviceMode).trim())?'amc':'on_call';
        const machineId=await upsert(who,input,{source:'bulk_import',sourceId:key});
        await receipt.set({batchId:data.batchId,rowIndex,machineId,originalInput:row,importedByUsername:who.username,createdAt:stamp()});
        results.push({row:rowIndex+2,machineId,saved:true});
      }catch(error){results.push({row:rowIndex+2,saved:false,code:error.code||'failed',message:error.message});}
    }
    return {results};
  };
  actions.machineUpsert = async ({ auth, data }) => {
    const who = await actor(auth);
    if (who.role !== 'admin' && data.machine?.id) await canRead(who, data.machine.id);
    const machineId = await upsert(who, data.machine || {});
    return { machineId };
  };
  actions.machineDirectory = async ({ auth, data }) => {
    const who = await actor(auth);
    if (c.relational?.status().ready) {
      const reader = who.role === 'admin' ? null : who.uid;
      return { ...c.relational.listMachines({ brand: data.brand, serviceMode: data.serviceMode, search: clean(data.search), incomplete: data.incomplete === true, uid: reader, limit: Math.min(500, Number(data.pageSize) || 100), offset: Math.max(0, Number(data.offset) || 0) }), counts: c.relational.statistics(reader) };
    }
    const query = who.role === 'admin' ? db.collection('machines') : db.collection('machines').where('historyReaderUids', 'array-contains', who.uid);
    const records = (await query.get()).docs.map(doc => ({ ...doc.data(), id: doc.id })).filter(m => !m.isDeleted && !m.mergedInto);
    const counts = { all: records.length, RICOH: 0, SHARP: 0, UNIDENTIFIED: 0, incomplete: 0, amc: 0, on_call: 0 };
    for (const row of records) { counts[brandKey(row.brand || row.manufacturer)]++; if (row.needsReview || brandKey(row.brand || row.manufacturer) === 'UNIDENTIFIED' || !row.serialNumber || !row.model || !row.customerName) counts.incomplete++; counts[row.serviceMode === 'amc' ? 'amc' : 'on_call']++; }
    const search = clean(data.search).toLowerCase();
    const rows = records.filter(m => (!data.brand || brandKey(m.brand || m.manufacturer) === data.brand) && (!data.serviceMode || m.serviceMode === data.serviceMode) && (!data.incomplete || m.needsReview || !m.model || !m.serialNumber || !m.customerName) && (!search || [m.customerName, m.organizationName, m.model, m.serialNumber, m.location, m.contactName, m.contactPhone].some(v => clean(v).toLowerCase().includes(search))));
    const sorted=rows.sort((a,b)=>clean(a.customerName).localeCompare(clean(b.customerName))||a.id.localeCompare(b.id)), offset=Math.max(0,Math.floor(Number(data.offset)||0)),limit=Math.min(500,Math.max(1,Math.floor(Number(data.pageSize)||100)));
    return wire({ counts, total:sorted.length, offset, nextOffset:offset+limit<sorted.length?offset+limit:null, rows:sorted.slice(offset,offset+limit) });
  };
  const publicServiceMachineOptions = async data => {
    const normalize = value => clean(value).toLowerCase().replace(/\s+/g, ' ');
    const phoneKey = value => { const digits = String(value || '').replace(/\D/g, ''); return digits.length >= 10 ? digits.slice(-10) : digits; };
    const organization = clean(data.organizationName, 150), address = clean(data.organizationAddress, 500);
    const contactName = clean(data.contactName, 150), contactPhone = phoneKey(data.contactNumber);
    if (!organization && (contactName.length < 2 || contactPhone.length < 7 || contactPhone.length > 15)) return { organization: '', organizations: [], machines: [] };
    const matchesContact = fields => {
      const people = [{ name: fields.contactName || fields.contactPerson || '', phone: fields.contactPhone || fields.phone || '' }, ...(Array.isArray(fields.contactPersons) ? fields.contactPersons : [])];
      return people.some(person => normalize(person.name) === normalize(contactName) && phoneKey(person.phone) === contactPhone);
    };
    if (!organization) {
      const organizations = new Map();
      const suppliedPhone = String(data.contactNumber || ''), phoneVariants = [...new Set([suppliedPhone, suppliedPhone.replace(/\D/g, ''), contactPhone, '+91' + contactPhone].filter(Boolean))];
      for (const [collection, field, valueField] of [['customers','phone','name'],['machines','contactPhone','organizationName']]) {
        for (const phone of phoneVariants) {
          const rows = await db.collection(collection).where(field, '==', phone).limit(100).get();
          for (const doc of rows.docs) {
            const fields = doc.data();
            if (fields.isDeleted || fields.mergedInto || !matchesContact(fields)) continue;
            const name = clean(fields[valueField] || fields.customerName, 150);
            if (name) organizations.set(normalize(name), name);
          }
        }
      }
      return { organization: '', organizations: [...organizations.values()].sort((a,b)=>a.localeCompare(b)).slice(0,30), machines: [] };
    }
    if (address.length < 4) return { organization: '', organizations: [], machines: [] };
    const records = [];
    for (const field of ['organizationName','customerName']) {
      const rows = await db.collection('machines').where(field, '==', organization).limit(100).get();
      records.push(...rows.docs);
    }
    const seen = new Set(), seenSerials = new Set(), machines = [];
    for (const doc of records) {
      const machine = doc.data(), storedOrganization = machine.organizationName || machine.customerName || '';
      const normalizedSerial = serialKey(machine.serialNumber);
      if (seen.has(doc.id) || (normalizedSerial && seenSerials.has(normalizedSerial)) || machine.isDeleted || machine.mergedInto || normalize(storedOrganization) !== normalize(organization) || normalize(machine.siteAddress) !== normalize(address)) continue;
      seen.add(doc.id);
      if (normalizedSerial) seenSerials.add(normalizedSerial);
      machines.push({ id: doc.id, organizationName: storedOrganization, machineMake: machine.machineMake || machine.brand || machine.manufacturer || '', machineName: machine.model || machine.machineName || '', serialNumber: machine.serialNumber || '', department: machine.department || '', address: machine.siteAddress || '', location: machine.location || '' });
    }
    machines.sort((a,b)=>(a.machineMake+' '+a.machineName+' '+a.serialNumber).localeCompare(b.machineMake+' '+b.machineName+' '+b.serialNumber));
    return { organization: machines.length ? organization : '', organizations: machines.length ? [organization] : [], machines: machines.slice(0,100) };
  };
  actions.machineDetails = async ({ auth, data }) => {
    const who = await actor(auth), doc = await canRead(who, data.machineId);
    const [counters, timeline, service, reviews] = await Promise.all(['counterReadings', 'timeline', 'serviceHistory'].map(name => doc.ref.collection(name).get()).concat(who.role === 'admin' ? db.collection('machineReviewQueue').where('machineId', '==', doc.id).get() : Promise.resolve({ docs: [] })));
    const list = q => q.docs.map(d => ({ id: d.id, ...d.data() })).sort((a, b) => (c.millis(b.createdAt) || 0) - (c.millis(a.createdAt) || 0));
    const imports=who.role==='admin'?await db.collection('machineImportRows').where('machineId','==',doc.id).limit(50).get():{docs:[]};
    return wire({ machine: { id: doc.id, ...doc.data() }, counters: list(counters), timeline: list(timeline), service: list(service), reviews: list(reviews),imports:list(imports) });
  };
  actions.counterExtract = async ({ auth, data }) => {
    await actor(auth);
    if (typeof data.text !== 'string' || data.text.length > 100000) fail('invalid-argument', 'OCR text is missing or too long.');
    const templates = await db.collection('counterOcrTemplates').where('enabled', '==', true).get();
    return c.parseCounterText(data.text, { confidence: data.confidence ?? null, lines: Array.isArray(data.lines) ? data.lines.slice(0, 1000) : [], templates: templates.docs.map(d => d.data()) });
  };
  actions.saveCounterTemplate = async ({auth,data})=>{
    const who=await actor(auth,{administrator:true}),why=reason(data.reason),name=clean(data.name,100),label=clean(data.label,100);
    if(!name||!label||!['RICOH','SHARP','ANY'].includes(data.brand)||!['total','bwTotal','colorTotal','copierBw','copierColor','printerBw','printerColor','duplex','scanner','fax','a3','a4'].includes(data.field))fail('invalid-argument','Choose a manufacturer, counter, template name and printed label.');
    const ref=db.doc('counterOcrTemplates/'+digest([data.brand,name.toLowerCase(),clean(data.model).toLowerCase()]));
    await db.runTransaction(async tx=>{const old=await tx.get(ref);const aliases=(old.get('aliases')||[]).filter(a=>a.label.toLowerCase()!==label.toLowerCase());aliases.push({label,key:data.field});if(aliases.length>100)fail('invalid-argument','A template supports up to 100 labels.');if(old.exists)tx.create(ref.collection('history').doc(),{...old.data(),supersededAt:stamp(),supersededByUsername:who.username});tx.set(ref,{name,brand:data.brand,model:clean(data.model),aliases,enabled:true,revision:Number(old.get('revision')||0)+1,updatedAt:stamp(),updatedByUsername:who.username,createdAt:old.get('createdAt')||stamp()});audit(tx,who,'counter_template_updated',ref.path,old.data()||null,{name,label,field:data.field},why);});return {id:ref.id};
  };
  actions.counterSubmit = async ({ auth, data }) => {
    const who = await actor(auth), key = id(data.idempotencyKey);
    const submission = db.doc('counterSubmissions/' + digest([who.uid, key]));
    const existing = await submission.get();
    if (existing.exists) return { submissionId: submission.id, machineId: existing.get('machineId'), status: existing.get('status'), duplicate: true };
    const extraction = c.parseCounterText(data.originalText || '', { confidence: data.confidence ?? null });
    const input = data.machine || {};
    const machineId = input.id || await upsert(who, { ...input, serialNumber: input.serialNumber || extraction.serialNumber, model: input.model || extraction.model, brand: input.brand || extraction.brand }, { source: 'counter_photo', sourceId: submission.id });
    const machine = await canRead(who, machineId);
    const counters = data.counters || extraction.counters;
    if (!counters || Array.isArray(counters) || typeof counters !== 'object' || !Object.keys(counters).length || Object.keys(counters).length > 60 || Object.entries(counters).some(([k, v]) => !/^[A-Za-z][A-Za-z0-9_]{0,50}$/.test(k) || !Number.isSafeInteger(v) || v < 0)) fail('invalid-argument', 'Enter at least one valid counter. Zero is a valid reading.');
    const attachmentIds = Array.isArray(data.attachmentIds) ? data.attachmentIds.slice(0, 10).map(id) : [];
    const attachments = await Promise.all(attachmentIds.map(a => db.doc('machineAttachments/' + a).get()));
    if (attachments.some(a => !a.exists || (who.role !== 'admin' && a.get('ownerUid') !== who.uid))) fail('permission-denied', 'A counter attachment is unavailable.');
    const hashes = attachments.map(a => a.get('sha256'));
    const observedAt = data.observedAt ? Date.parse(data.observedAt) : Date.now();
    if (!Number.isFinite(observedAt) || observedAt > Date.now() + 300000) fail('invalid-argument', 'Invalid observation time.');
    const ref = machine.ref.collection('counterReadings').doc(submission.id);
    await db.runTransaction(async tx => {
      const [prior, current] = await tx.getAll(submission, machine.ref);
      if (prior.exists) return;
      const warnings = [...new Set([...extraction.warnings, ...c.counterAnomalies(current.get('lastVerifiedCounters') || {}, counters, { maximumIncrease: current.get('maximumCounterIncrease') || 100000 })])];
      if(extraction.serialNumber&&serialKey(current.get('serialNumber'))&&extraction.serialNumber!==serialKey(current.get('serialNumber')))warnings.push('machine_identity_mismatch');
      if(extraction.brand!=='UNIDENTIFIED'&&brandKey(current.get('brand'))!=='UNIDENTIFIED'&&extraction.brand!==brandKey(current.get('brand')))warnings.push('manufacturer_mismatch');
      if (hashes.some(h => (current.get('lastImageHashes') || []).includes(h))) warnings.push('duplicate_image');
      const entry = { machineId, machineSnapshot:{brand:current.get('brand')||'UNIDENTIFIED',model:current.get('model')||'',serialNumber:current.get('serialNumber')||'',customerId:current.get('customerId')||'',customerName:current.get('customerName')||'',location:current.get('location')||''}, submittedByUid: who.uid, submittedByUsername: who.username, observedAt: new Date(observedAt).toISOString(), counters, originalCounters: extraction.counters, reportGeneratedAtLocal:extraction.reportGeneratedAtLocal, reportTimeZone:extraction.reportTimeZone, originalText: clean(data.originalText, 100000), extendedAttributes: extraction.extendedAttributes, confidence: extraction.ocrConfidence, fieldConfidence: extraction.fieldConfidence, warnings, attachmentIds, imageHashes: hashes, status: 'pending_verification', correctionReason: clean(data.correctionReason, 2000), epoch: current.get('counterEpoch') || 0, createdAt: stamp(), updatedAt: stamp() };
      tx.create(ref, entry);
      tx.create(db.doc('machineReviewQueue/counter_'+submission.id),{machineId,counterId:ref.id,source:'counter_reading',status:'pending',warnings,submittedByUsername:who.username,submittedByUid:who.uid,createdAt:stamp(),updatedAt:stamp()});
      tx.create(submission, { machineId, userId: who.uid, username: who.username, status: 'pending_verification', createdAt: stamp() });
      tx.update(machine.ref, { lastSubmissionAt: stamp(), needsReview: true, updatedAt: stamp() });
      tx.create(machine.ref.collection('timeline').doc(), { type: 'counter_submitted', counterId: ref.id, actorUsername: who.username, observedAt: entry.observedAt, warnings, createdAt: stamp() });
      audit(tx, who, 'counter_submitted', ref.path, null, { counters, machineId, warnings }, entry.correctionReason || 'Counter reading submitted for verification');
    });
    return { submissionId: submission.id, machineId, status: 'pending_verification' };
  };
  actions.counterReview = async ({ auth, data }) => {
    const who = await actor(auth, { administrator: true }), why = reason(data.reason);
    if (!['verified', 'rejected'].includes(data.decision)) fail('invalid-argument', 'Choose verify or reject.');
    const machine = db.doc('machines/' + id(data.machineId)), counter = machine.collection('counterReadings').doc(id(data.counterId));
    await db.runTransaction(async tx => {
      const queueRef=db.doc('machineReviewQueue/counter_'+counter.id);
      const [m, prior, queue] = await tx.getAll(machine, counter,queueRef);
      const pendingCounters=await tx.get(machine.collection('counterReadings').where('status','==','pending_verification'));
      const pendingReviews=await tx.get(db.collection('machineReviewQueue').where('machineId','==',machine.id));
      if (!prior.exists || prior.get('status') !== 'pending_verification') fail('failed-precondition', 'Only a pending reading can be reviewed.');
      if(data.decision==='verified'&&(prior.get('warnings')||[]).some(w=>['machine_identity_mismatch','manufacturer_mismatch'].includes(w)))fail('failed-precondition','Resolve the machine identity conflict by reassigning this reading to the correct machine before verification.');
      const counters = prior.get('counters');
      const anomalies = c.counterAnomalies(m.get('lastVerifiedCounters') || {}, counters, { maximumIncrease: m.get('maximumCounterIncrease') || 100000 });
      if (data.decision === 'verified' && anomalies.some(a => a.startsWith('counter_decreased_')) && data.newEpoch !== true) fail('failed-precondition', 'A decreasing counter requires a documented reset or board replacement and a new counter epoch.');
      if (data.decision === 'verified' && anomalies.length && data.acknowledgeAnomalies !== true) fail('failed-precondition', 'Review and explicitly acknowledge the counter anomaly before verification.');
      if (data.newEpoch === true && data.decision !== 'verified') fail('invalid-argument', 'A counter reset must be verified.');
      const epoch = Number(m.get('counterEpoch') || 0) + (data.newEpoch === true ? 1 : 0);
      const offsets = { ...(m.get('lifetimeCounterOffsets') || {}) };
      if (data.newEpoch === true) for (const [field, value] of Object.entries(m.get('lastVerifiedCounters') || {})) offsets[field] = Number(offsets[field] || 0) + value;
      const lifetimeCounters = Object.fromEntries(Object.entries(counters).map(([field, value]) => [field, Number(offsets[field] || 0) + value]));
      if(queue.exists)tx.update(queueRef,{status:'completed',reviewDecision:data.decision,reviewReason:why,reviewedByUsername:who.username,updatedAt:stamp()});
      const remainsPending=pendingCounters.docs.some(d=>d.id!==counter.id)||pendingReviews.docs.some(d=>d.id!==queueRef.id&&['pending','under_review','in_progress','clarification_required'].includes(d.get('status')));
      tx.update(machine,{needsReview:remainsPending||m.get('verificationStatus')!=='verified',updatedAt:stamp()});
      tx.update(counter, { status: data.decision, verifiedByUsername: who.username, verifiedByUid: who.uid, reviewedAt: stamp(), reviewReason: why, epoch, lifetimeCounters, updatedAt: stamp() });
      tx.set(db.doc('counterSubmissions/' + counter.id), { status: data.decision, updatedAt: stamp() }, { merge: true });
      if (data.decision === 'verified') {
        const oldTime = Date.parse(m.get('lastCounterObservedAt') || '');
        if (!Number.isFinite(oldTime) || Date.parse(prior.get('observedAt')) >= oldTime || data.newEpoch === true) tx.update(machine, { lastVerifiedCounters: counters, lifetimeCounterOffsets: offsets, lifetimeCounters, lastCounterObservedAt: prior.get('observedAt'), lastCounterAt: stamp(), lastCounterByUsername: prior.get('submittedByUsername'), lastImageHashes: prior.get('imageHashes'), counterEpoch: epoch, updatedAt: stamp() });
      }
      tx.create(machine.collection('timeline').doc(), { type: data.newEpoch === true ? 'counter_epoch_reset' : 'counter_' + data.decision, counterId: counter.id, actorUsername: who.username, reason: why, previousCounters: m.get('lastVerifiedCounters') || {}, counters, epoch, createdAt: stamp() });
      audit(tx, who, 'counter_' + data.decision, counter.path, { status: prior.get('status') }, { status: data.decision, counters, epoch }, why);
    });
    return { saved: true };
  };
  actions.machineAttachmentUpload = async ({ auth, data }) => {
    const who = await actor(auth);
    if (typeof data.base64 !== 'string' || data.base64.length > 11200000) fail('invalid-argument', 'Select an image or PDF smaller than 8 MB.');
    const bytes = Buffer.from(data.base64, 'base64');
    const mime = bytes.subarray(0, 3).equals(Buffer.from([255, 216, 255])) ? 'image/jpeg' : bytes.subarray(0, 8).equals(Buffer.from([137,80,78,71,13,10,26,10])) ? 'image/png' : bytes.subarray(0, 5).toString() === '%PDF-' ? 'application/pdf' : null;
    if (!mime || !bytes.length || bytes.length > 8 * 1024 * 1024) fail('invalid-argument', 'Only JPEG, PNG or PDF attachments up to 8 MB are accepted.');
    const sha256 = digest(bytes), key = digest([who.uid, sha256]);
    await fs.mkdir(uploadRoot, { recursive: true, mode: 0o700 });
    const destination = path.join(uploadRoot, key);
    await fs.writeFile(destination, bytes, { mode: 0o600, flag: 'wx' }).catch(error => { if (error.code !== 'EEXIST') throw error; });
    await db.doc('machineAttachments/' + key).set({ ownerUid: who.uid, ownerUsername: who.username, sha256, size: bytes.length, mime, filename: clean(data.filename, 150), createdAt: stamp(), private: true }, { merge: true });
    return { attachmentId: key, sha256, size: bytes.length, mime };
  };
  actions.counterReassign = async ({auth,data})=>{
    const who=await actor(auth,{administrator:true}),why=reason(data.reason);
    const source=db.doc('machines/'+id(data.machineId)),target=db.doc('machines/'+id(data.targetMachineId)),old=source.collection('counterReadings').doc(id(data.counterId));
    if(source.id===target.id)fail('invalid-argument','Choose another machine.');
    const next=target.collection('counterReadings').doc(old.id+'_'+digest(target.id).slice(0,8));
    await db.runTransaction(async tx=>{
      const[a,b,prior,existing]=await tx.getAll(source,target,old,next);
      if(!prior.exists||prior.get('status')!=='pending_verification'||existing.exists||!b.exists||b.get('isDeleted')||b.get('mergedInto'))fail('failed-precondition','Choose an available machine and a pending reading.');
      const extracted=c.parseCounterText(prior.get('originalText')||'');
      if(extracted.serialNumber&&serialKey(b.get('serialNumber'))!==extracted.serialNumber)fail('failed-precondition','The selected machine serial number does not match the photographed report.');
      if(extracted.brand!=='UNIDENTIFIED'&&brandKey(b.get('brand'))!==extracted.brand)fail('failed-precondition','The selected manufacturer does not match the photographed report.');
      tx.create(next,{...prior.data(),machineId:target.id,previousMachineId:source.id,originalCounterId:old.id,machineSnapshot:{brand:b.get('brand')||'UNIDENTIFIED',model:b.get('model')||'',serialNumber:b.get('serialNumber')||'',customerName:b.get('customerName')||'',customerId:b.get('customerId')||''},warnings:(prior.get('warnings')||[]).filter(w=>!['machine_identity_mismatch','manufacturer_mismatch'].includes(w)),reassignmentReason:why,reassignedByUsername:who.username,reassignedAt:stamp(),updatedAt:stamp()});
      tx.update(old,{status:'reassigned',reassignedToMachineId:target.id,reassignedCounterId:next.id,reassignedByUsername:who.username,reassignmentReason:why,updatedAt:stamp()});
      const submission=prior.get('originalCounterId')||old.id;tx.set(db.doc('counterSubmissions/'+submission),{machineId:target.id,counterId:next.id,status:'pending_verification',updatedAt:stamp()},{merge:true});
      tx.create(target.collection('timeline').doc(),{type:'counter_reassigned',actorUid:who.uid,actorUsername:who.username,sourceMachineId:source.id,counterId:next.id,reason:why,createdAt:stamp()});audit(tx,who,'counter_reassigned',next.path,{machineId:source.id},{machineId:target.id},why);
    });return {machineId:target.id,counterId:next.id};
  };
  actions.machineAttachmentDownload = async ({ auth, data }) => {
    const who = await actor(auth), key = id(data.attachmentId), ref = await db.doc('machineAttachments/' + key).get();
    if (!ref.exists) fail('not-found', 'Attachment not found.');
    if (who.role !== 'admin' && ref.get('ownerUid') !== who.uid) {
      if (!data.machineId) fail('permission-denied', 'Machine access is required.');
      const machine = await canRead(who, data.machineId);
      const linked = await machine.ref.collection('counterReadings').where('attachmentIds', 'array-contains', key).limit(1).get();
      if (linked.empty) fail('permission-denied', 'Attachment is not linked to this machine.');
    }
    return { mime: ref.get('mime'), filename: ref.get('filename'), base64: (await fs.readFile(path.join(uploadRoot, key))).toString('base64') };
  };
  actions.machineLifecycleEvent = async ({ auth, data }) => {
    const who = await actor(auth), machine = await canRead(who, data.machineId), why = reason(data.reason);
    const allowed = ['preventive_maintenance','fault_reported','part_replaced','consumable_replaced','relocated','contract_updated','customer_reassigned','deactivated','reactivated','decommissioned'];
    if (!allowed.includes(data.type)) fail('invalid-argument', 'Choose a machine lifecycle event.');
    if (['relocated','contract_updated','customer_reassigned','deactivated','reactivated','decommissioned'].includes(data.type) && who.role !== 'admin') fail('permission-denied', 'An administrator must approve this machine change.');
    const ref = machine.ref.collection('timeline').doc(digest([who.uid, id(data.idempotencyKey)]));
    const details = data.details && typeof data.details === 'object' && !Array.isArray(data.details) ? Object.fromEntries(Object.entries(data.details).slice(0,50).map(([key,value])=>[clean(key,80),clean(String(value),2000)])) : {};
    await db.runTransaction(async tx=>{
      const [prior,current] = await tx.getAll(ref,machine.ref);if(prior.exists)return;
      const changes = {};
      if(data.type==='relocated'){changes.location=clean(details.location);changes.siteAddress=clean(details.siteAddress,2000);}
      if(data.type==='contract_updated')for(const key of ['contractNumber','amcStartDate','amcEndDate','serviceMode','warrantyUntil'])if(details[key])changes[key]=details[key];
      if(data.type==='customer_reassigned'){const customer=await tx.get(db.doc('customers/'+id(details.customerId)));if(!customer.exists)fail('not-found','Choose a registered customer.');changes.customerId=customer.id;changes.customerName=customer.get('name')||customer.get('customerName')||'';}
      if(['deactivated','reactivated','decommissioned'].includes(data.type))changes.status=data.type==='reactivated'?'installed':data.type;
      tx.create(ref,{type:data.type,details,remarks:why,reason:why,actorUid:who.uid,actorUsername:who.username,previousValue:Object.fromEntries(Object.keys(changes).map(k=>[k,current.get(k)||null])),updatedValue:changes,createdAt:stamp()});
      if(Object.keys(changes).length)tx.update(machine.ref,{...changes,updatedAt:stamp(),updatedByUsername:who.username});
      audit(tx,who,data.type,ref.path,null,details,why);
    });
    return {id:ref.id};
  };
  actions.machineReviewQueue = async ({auth,data})=>{
    await actor(auth,{administrator:true});
    const queue=(await db.collection('machineReviewQueue').get()).docs.map(d=>({id:d.id,...d.data()})).filter(r=>!data.status||r.status===data.status);
    return wire({rows:queue.map(row=>({...row,daysPending:Math.max(0,Math.floor((Date.now()-c.millis(row.createdAt))/86400000))}))});
  };
  actions.reviewMachineConflict = async ({auth,data})=>{
    const who=await actor(auth,{administrator:true}),why=reason(data.reason),ref=db.doc('machineReviewQueue/'+id(data.id));
    if(!['pending','in_progress','clarification_required','rejected','completed'].includes(data.status))fail('invalid-argument','Invalid review status.');
    await db.runTransaction(async tx=>{const row=await tx.get(ref);if(!row.exists)fail('not-found','Review record not found.');if(row.get('source')==='counter_reading'&&['completed','rejected'].includes(data.status))fail('failed-precondition','Open the machine and verify or reject its counter reading.');tx.update(ref,{status:data.status,assignedToUsername:clean(data.assignedToUsername),reviewReason:why,reviewedByUsername:who.username,updatedAt:stamp()});audit(tx,who,'machine_conflict_reviewed',ref.path,{status:row.get('status')},{status:data.status},why);});
    return {saved:true};
  };
  actions.machineMerge = async ({auth,data})=>{
    const who=await actor(auth,{administrator:true}),why=reason(data.reason),sourceId=id(data.sourceId),targetId=id(data.targetId);
    if(sourceId===targetId)fail('invalid-argument','Choose two different machine records.');
    const source=db.doc('machines/'+sourceId),target=db.doc('machines/'+targetId),job=db.doc('machineMergeJobs/'+digest([sourceId,targetId]));
    await db.runTransaction(async tx=>{
      const [a,b,prior]=await tx.getAll(source,target,job);
      if(!a.exists||!b.exists||b.get('mergedInto'))fail('not-found','Choose an available source and destination.');
      if (prior.get('status') === 'completed') return;
      const sourceSerial=serialKey(a.get('serialNumber')),targetSerial=serialKey(b.get('serialNumber'));
      if(!sourceSerial||sourceSerial!==targetSerial)fail('failed-precondition','Only duplicate records with the same serial number can be merged.');
      if(a.get('mergedInto')&&a.get('mergedInto')!==targetId)fail('failed-precondition','This record was already merged elsewhere.');
      tx.set(job,{sourceId,targetId,status:'copying',reason:why,requestedByUsername:who.username,createdAt:prior.get('createdAt')||stamp(),updatedAt:stamp()},{merge:true});
      tx.set(target,{historyReaderUids:[...new Set([...(a.get('historyReaderUids')||[]),...(b.get('historyReaderUids')||[])])],updatedAt:stamp()},{merge:true});
    });
    if ((await job.get()).get('status') === 'completed') return {merged:true,machineId:targetId,alreadyCompleted:true};
    // Copy in bounded batches. Source records remain intact; retries reuse the same IDs.
    for(const collection of ['counterReadings','timeline','serviceHistory']){
      const rows=await source.collection(collection).get();
      for(let offset=0;offset<rows.size;offset+=300){const batch=db.batch();for(const row of rows.docs.slice(offset,offset+300))batch.set(target.collection(collection).doc(sourceId+'_'+row.id),{...row.data(),mergedFromMachineId:sourceId,originalRecordId:row.id},{merge:true});await batch.commit();}
    }
    for(const collection of ['serviceCalls','installations']){
      const rows=await db.collection(collection).where('machineId','==',sourceId).get();
      for(let offset=0;offset<rows.size;offset+=300){const batch=db.batch();for(const row of rows.docs.slice(offset,offset+300))batch.set(row.ref,{machineId:targetId,mergedFromMachineId:sourceId,updatedAt:stamp()},{merge:true});await batch.commit();}
    }
    await db.runTransaction(async tx=>{
      const [a,b,completed]=await tx.getAll(source,target,job);if(completed.get('status')==='completed')return;if(!a.exists||!b.exists)fail('not-found','Machine disappeared during merge.');
      const serial=serialKey(a.get('serialNumber'));if(serial)tx.set(db.doc('machineIdentities/'+digest(serial)),{machineId:targetId,aliasMachineId:sourceId,serialKey:serial,updatedAt:stamp()});
      tx.update(source,{mergedInto:targetId,mergedAt:stamp(),mergedByUsername:who.username,updatedAt:stamp()});tx.update(job,{status:'completed',completedAt:stamp(),updatedAt:stamp()});
      tx.create(target.collection('timeline').doc(),{type:'machine_merged',sourceMachineId:sourceId,actorUid:who.uid,actorUsername:who.username,reason:why,createdAt:stamp()});audit(tx,who,'machine_merged',target.path,{sourceId},{targetId},why);
    });return {merged:true,machineId:targetId};
  };
  actions.machineCounterAnalytics = async ({auth,data})=>{
    const who=await actor(auth);let readings=[];
    if(data.machineId){
      const machine=await canRead(who,data.machineId),rows=await machine.ref.collection('counterReadings').where('status','==','verified').get();
      readings=rows.docs.map(d=>({...d.data(),id:d.id,machineId:machine.id,brand:d.get('machineSnapshot.brand')&&d.get('machineSnapshot.brand')!=='UNIDENTIFIED'?d.get('machineSnapshot.brand'):machine.get('brand'),model:d.get('machineSnapshot.model')||machine.get('model'),customerName:d.get('machineSnapshot.customerName')||machine.get('customerName')}));
    }else{
      if(who.role!=='admin')fail('permission-denied','Choose an assigned machine.');
      if(c.relational?.status().ready){
        readings=c.relational.sql.prepare("SELECT r.payload,m.id machine_id,m.manufacturer_id,m.organization,mo.model_name FROM counter_readings r JOIN machines m ON m.id=r.machine_id LEFT JOIN machine_models mo ON mo.id=m.model_id WHERE r.status='verified' AND m.archived=0 AND m.merged_into IS NULL ORDER BY m.id,r.observed_at").all().map(r=>(()=>{const item=JSON.parse(r.payload);return {...item,machineId:r.machine_id,brand:item.machineSnapshot?.brand&&item.machineSnapshot.brand!=='UNIDENTIFIED'?item.machineSnapshot.brand:r.manufacturer_id,customerName:item.machineSnapshot?.customerName||r.organization,model:item.machineSnapshot?.model||r.model_name};})());
      }else{
        const machines=await db.collection('machines').get();
        for(const m of machines.docs.filter(d=>!d.get('isDeleted')&&!d.get('mergedInto'))){const rows=await m.ref.collection('counterReadings').where('status','==','verified').get();readings.push(...rows.docs.map(d=>({...d.data(),machineId:m.id,brand:m.get('brand'),model:m.get('model'),customerName:m.get('customerName')})));}
      }
    }
    if(data.brand)readings=readings.filter(r=>brandKey(r.brand)===data.brand);
    if(data.customerName)readings=readings.filter(r=>r.customerName===data.customerName);
    
    return wire(c.counterUsage(readings,data));
  };
  async function indexWorkOrder(event) {
    const work = event.data.after.data();
    if (!work || work.isDeleted) return;
    work.reportData ||= {};
    const values = work.reportData.templateValues || {}, reporter = work.reportSubmittedByUid || work.reportData.submittedBy || work.updatedByUid || work.createdByUid || work.updatedBy || work.createdBy;
    const engineer = typeof reporter === 'string' ? (await db.doc('users/' + id(reporter)).get()).data() : null;
    const username = engineer?.username || work.engineerUsername || 'system';
    const owner = { uid: typeof reporter === 'string' ? reporter : 'system', username, role: 'admin' };
    const serialNumber = work.machineSerialNumber || values.MachineSerialNumber || values.SerialNumber || values.machineSerialNumber || values.serialNumber || values.serial || values['Machine Serial Number'] || '';
    const model = work.machineModel || values.MachineModel || values.Model || values.machineModel || values.model || values['Machine Model'] || '';
    const machineMake = work.machineMake || work.machineBrand || values.MachineMake || values.machineMake || values.brand || values.Manufacturer || '';
    const department = work.department || values.Department || values.department || '';
    if(!work.customerId&&(work.customerName||work.organizationName)){
      work.customerId=await ensureCustomer({customerName:work.customerName||work.organizationName,siteAddress:work.address||work.organizationAddress||'',contactPhone:work.customerPhone||work.phone||'',contactName:work.contactPerson||'',contactEmail:work.customerEmail||''},owner);
      await event.data.after.ref.set({customerId:work.customerId},{merge:true});
    }
    const websiteMachineDetailsComplete = !!(
      (work.organizationName || work.customerName) &&
      (work.address || work.organizationAddress) && work.location &&
      (work.contactPerson || work.contactName) &&
      (work.customerPhone || work.contactPhone || work.phone) && machineMake
    );
    if (!work.machineId && work.source === 'website_service_form' && !websiteMachineDetailsComplete) return;
    if (!serialNumber && !model && !machineMake && !work.machineId) return;
    const marker = digest([event.params.id, work.reportData, work.status, work.assignedEngineerUids || [], machineMake, serialNumber, model]);
    const prior = await db.doc('machineSourceEvents/' + marker).get(); if (prior.exists) return;
    const contactName = work.contactPerson || work.contactName || '';
    const contactPhone = work.customerPhone || work.phone || work.contactPhone || '';
    const machineId = await upsert(owner, { id: work.machineId || null, machineMake, serialNumber, model, ...(department ? { department } : {}), brand: machineMake || work.machineBrand || values.brand || model, customerName: work.customerName || work.organizationName || '', organizationName: work.organizationName || work.customerName || '', customerId: work.customerId || '', siteAddress: work.address || work.organizationAddress || '', contactName, contactPhone, contactEmail: work.customerEmail || '', contactPersons: contactName && contactPhone ? [{ name: contactName, phone: contactPhone, email: work.customerEmail || '', source: work.source || work.workType || 'service' }] : [], location: work.location || '', remarks: 'Linked from ' + (work.workType || 'service') + ' work order' }, { source: work.source || work.workType || 'service', sourceId: event.params.id });
    const machine = db.doc('machines/' + machineId);
    await db.runTransaction(async tx => {
      const [markerDoc, m] = await tx.getAll(prior.ref, machine);
      if (markerDoc.exists) return;
      const parts=[];for(let index=1;index<=11;index++){const prefix='SparePart'+index,description=values[prefix+'Description'],quantity=Number(values[prefix+'QuantityUsed']);if(description&&quantity>0)parts.push({description,partNumber:values[prefix+'PartNumber']||'',serialNumber:values[prefix+'SerialNumber']||'',quantityUsed:quantity});}
      const completed=work.status==='completed'&&Object.keys(work.reportData).length>0;
      const entry = { workOrderId: event.params.id, serviceCallNumber: work.serviceCallNumber || work.callNumber || '', type: work.workType || 'service', workType:work.workType||'service', status: work.status, reportData: work.reportData, engineerName: engineer?.fullName||username, engineerUsername: username, replacementParts:parts, parts: work.reportData.parts || values.parts || [], meterReadings:Object.fromEntries(Object.entries(values).filter(([key])=>key.startsWith('Meter'))), remarks: work.reportData.workPerformed || work.reportData.engineerRemarks || work.scope || '', ...(completed?{performedAt:work.completedAt||work.reportSubmittedAt||stamp()}:{}), createdAt: stamp() };
      if(completed)tx.set(machine.collection('serviceHistory').doc(event.params.id), entry, { merge: true });
      tx.create(machine.collection('timeline').doc(marker), { ...entry, type: completed?'report_completed':'work_order_'+work.status, source: 'serviceCalls', actorUsername: username });
      tx.set(machine, { historyReaderUids: [...new Set([...(m.get('historyReaderUids') || []), ...(work.assignedEngineerUids || [])])], ...(completed?{lastServiceAt:work.completedAt||work.reportSubmittedAt||stamp()}:{}), updatedAt: stamp() }, { merge: true });
      tx.create(prior.ref, { machineId, workOrderId: event.params.id, createdAt: stamp() });
      tx.set(event.data.after.ref, { machineId }, { merge: true });
    });
  }
  return { actions, upsert, indexWorkOrder, publicServiceMachineOptions };
}
module.exports = { createMachineWorkflows };
