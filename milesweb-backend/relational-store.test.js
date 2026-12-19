"use strict";
const {test}=require('node:test');const assert=require('node:assert/strict');
const {openRelationalStore}=require('./relational-store');
test('relational migrations enforce identities and foreign keys while preserving source revisions',()=>{
  const store=openRelationalStore(':memory:');
  try{
    store.project('users/test-1',{username:'engineer',role:'employee',webAccessEnabled:false});
    store.project('customers/org-1',{name:'Synthetic Organization'});
    const machine={brand:'RICOH',model:'IM C3010',serialNumber:'TEST-001',customerName:'Synthetic Organization',customerId:'org-1',historyReaderUids:['test-1'],needsReview:false};
    assert.equal(store.project('machines/m-1',machine),true);assert.equal(store.project('machines/m-1',machine),false);
    store.project('machines/m-2',{...machine,brand:'SHARP'});
    assert.equal(store.integrity().conflicts,1);
    assert.equal(store.listMachines({uid:'test-1'}).total,2);
    assert.equal(store.listMachines({uid:'test-1',brand:'SHARP'}).total,1);
    assert.equal(store.listMachines({uid:'another-engineer'}).total,0);
    store.project('machines/m-1/counterReadings/r-1',{submittedByUid:'test-1',observedAt:'2026-10-01T12:00:00Z',status:'pending_verification',counters:{total:100,printerColor:0},originalText:'Total 100'});
    store.project('machines/m-1/counterReadings/r-1',{submittedByUid:'test-1',observedAt:'2026-10-01T12:00:00Z',status:'verified',counters:{total:100,printerColor:0},originalText:'Total 100'});
    assert.equal(store.sql.prepare('SELECT COUNT(*) n FROM counter_values').get().n,2);
    store.project('machines/m-1/serviceHistory/service-1',{replacementParts:[{name:'Drum assembly'},{name:'Toner cartridge'}],workType:'installation'});
    store.project('machines/m-1/serviceHistory/service-1',{replacementParts:[{name:'Drum assembly'},{name:'Toner cartridge'}],workType:'installation',remarks:'Verified'});
    assert.equal(store.sql.prepare('SELECT COUNT(*) n FROM parts_replacements').get().n,1);
    assert.equal(store.sql.prepare('SELECT COUNT(*) n FROM consumables_history').get().n,1);
    assert.equal(store.sql.prepare('SELECT COUNT(*) n FROM installation_records').get().n,1);
    store.project('machineAttachments/attachment-1',{ownerUid:'test-1',sha256:'a'.repeat(64),mime:'image/jpeg',size:123});
    store.project('monthlyAttendance/test-1_2026-10',{userId:'test-1',period:'2026-10',revision:1,locked:true});
    store.project('payrollEntries/test-1_2026-10',{userId:'test-1',period:'2026-10',status:'processed',netPay:27000,attendanceApprovalId:'test-1_2026-10'});
    assert.deepEqual(store.integrity().foreignKeyErrors,[]);
    assert.throws(()=>store.sql.prepare('INSERT INTO counter_values VALUES(?,?,?)').run('missing','total',1),/FOREIGN KEY/);
    assert.equal(store.sql.prepare("SELECT COUNT(*) n FROM source_revisions WHERE path='machines/m-1/counterReadings/r-1'").get().n,2);
  }finally{store.close();}
});
