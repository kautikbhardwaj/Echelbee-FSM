"use strict";
// Uses the existing Firebase CLI sign-in without writing or printing tokens.
const fs = require('node:fs');
const path = require('node:path');
async function main() {
  const auth = require(path.join(process.env.FIREBASE_TOOLS_ROOT, 'lib/auth'));
  const account = auth.getGlobalDefaultAccount();
  if (!account) throw Error('Firebase CLI sign-in required');
  const token = await auth.getAccessToken(account.tokens.refresh_token, ['https://www.googleapis.com/auth/cloud-platform', 'https://www.googleapis.com/auth/firebase']);
  const headers = { Authorization: 'Bearer ' + token.access_token };
  const base = 'https://firebaserules.googleapis.com/v1/projects/ech-el-bee-fsm/';
  async function get(url) {
    const response = await fetch(url, { headers });
    if (!response.ok) throw Error('Backup HTTP ' + response.status);
    return response.json();
  }
  const release = await get(base + 'releases/cloud.firestore');
  const ruleset = await get('https://firebaserules.googleapis.com/v1/' + release.rulesetName);
  const indexes = await get('https://firestore.googleapis.com/v1/projects/ech-el-bee-fsm/databases/(default)/collectionGroups/-/indexes');
  const build=process.env.FSM_BACKUP_BUILD||'60';if(!/^\d+$/.test(build))throw Error('Invalid backup build');
  const folder = path.join(process.env.FSM_PRIVATE_DIR, 'backup-before-build'+build);
  fs.mkdirSync(folder, { recursive: true, mode: 0o700 });
  for (const [name, data] of Object.entries({release, ruleset, indexes})) {
    const destination = path.join(folder, name + '.json');
    if (!fs.existsSync(destination)) fs.writeFileSync(destination, JSON.stringify(data, null, 2), {flag:'wx',mode:0o600});
  }
  console.log('Production Firestore rules and indexes backed up privately.');
}
main().catch(e=>{console.error(e.message);process.exitCode=1;});
