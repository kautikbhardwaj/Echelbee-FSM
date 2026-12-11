#!/usr/bin/env node
'use strict';

const path = require('node:path');

function loadFirebaseAdmin() {
  const candidates = [
    'firebase-admin',
    path.resolve(
      __dirname,
      '../outputs/functions_build28_source/node_modules/firebase-admin',
    ),
  ];
  for (const candidate of candidates) {
    try {
      return require(candidate);
    } catch (error) {
      if (error.code !== 'MODULE_NOT_FOUND') throw error;
    }
  }
  throw new Error(
    'firebase-admin is not installed. Run this script from a Node environment with firebase-admin installed.',
  );
}

async function main() {
  const admin = loadFirebaseAdmin();
  const projectArg = process.argv.find((arg) => arg.startsWith('--project='));
  const projectId = projectArg?.slice('--project='.length) || 'ech-el-bee-fsm';
  const apply = process.argv.includes('--apply');

  if (admin.apps.length === 0) {
    admin.initializeApp({
      credential: admin.credential.applicationDefault(),
      projectId,
    });
  }

  const db = admin.firestore();
  const reference = db.collection('appSettings').doc('organization');
  const snapshot = await reference.get();
  const existing = snapshot.data() || {};
  const defaults = {
    locationFetchIntervalMinutes: 7,
    locationFailureThreshold: 3,
    locationRequestTimeoutSeconds: 45,
    minimumLocationAccuracyMeters: 300,
    locationMovementThresholdMeters: 25,
    locationHistoryReviewDays: 0,
    locationHistoryAutoDelete: false,
    locationHistoryRetentionMode: 'manual_review_only',
    lateArrivalGraceMinutes: 0,
    latePenaltyEvery: 3,
    latePenaltyLeaveType: 'Casual Leave',
    latePenaltyApprovalRequired: true,
    latePenaltyExcessPayrollPolicy: 'automatic_lop',
  };
  const missing = Object.fromEntries(
    Object.entries(defaults).filter(([key]) => !(key in existing)),
  );

  console.log(`Firebase project: ${projectId}`);
  console.log(`Organization settings document exists: ${snapshot.exists}`);
  console.log(`Missing additive fields: ${Object.keys(missing).join(', ') || '(none)'}`);
  console.log(`Mode: ${apply ? 'APPLY' : 'DRY RUN'}`);

  if (apply && Object.keys(missing).length > 0) {
    await reference.set(missing, { merge: true });
    console.log('Added missing Build 54 defaults without changing existing values.');
  } else if (!apply) {
    console.log('No data was changed. Pass --apply to add only the missing fields.');
  } else {
    console.log('Settings already contain all Build 54 fields; no change was needed.');
  }

  await admin.app().delete();
}

main().catch((error) => {
  console.error(error.message || error);
  process.exitCode = 1;
});
