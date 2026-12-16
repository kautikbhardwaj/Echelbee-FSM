# FSM backend on existing MilesWeb hosting

Firebase Authentication remains the identity provider. MilesWeb Node.js and MySQL are being rolled out as the primary data path by feature, with a compatibility mirror to Firestore while older screens are migrated. Location, attendance, leave, field work, customer directory, dashboard metrics, and employee profile workflows use MySQL-first paths. Payroll, sales/marketing, attachments, trash/restore, session/access administration, and several HR/settings workflows remain on Firestore or use mixed paths; Firestore must not be disabled yet. No Firebase Functions, Cloud Tasks, Secret Manager, paid API or new hosting subscription is required.

## Deployment

1. Upload the backend source files, including `firestore-json.js`, `relational-store.js`, `mysql-store.js` and `server.js`, plus `package.json` and `package-lock.json` into `fsm-backend` outside `public_html`. Run `npm ci --omit=dev --ignore-scripts --no-audit --no-fund` there using the hosting Node runtime.
2. Keep `private/runtime.json` and its referenced service-account key outside the web root, with directory permission 700 and file permission 600. Never include them in a web ZIP or APK. The service account requires `roles/datastore.user` and `roles/firebaseauth.admin` in `ech-el-bee-fsm`; it has no Owner/Editor role.
3. Runtime configuration has `projectId`, `serviceAccountFile`, `mailSecret`, `port`, `publicBase` and `mailEndpoint`. `serviceAccountFile` is relative to the private configuration file. Keep the same private `mailSecret` available to `api/support-alert.php` through the host's private runtime file. MySQL connection details belong in `private/mysql-primary.json` (copy the example, set `enabled:true`, and enter the restricted app user there); keep this file outside Git and the public web root.
4. In MilesWeb Node.js manager, use automatic startup, port 3000, proxy path `fsm-api`, and an absolute startup command `node <hosting-home>/fsm-backend/server.js`. Leave the working-directory field empty: the panel can otherwise replace the proxy path with the working directory. Source/configuration paths resolve relative to `server.js`.
5. Confirm `https://echelbee.in/fsm-api/health` reports build 67, `primaryStore.ready:true`, and inspect `relational.mysqlMirror` for the active collection, page queue, latest successful sync, and errors. The reconciliation worker scans collections sequentially in pages of 10 documents and uses at most three concurrent MySQL writes to stay within shared-host memory limits. A full reconciliation runs at startup and then every five minutes. Worker event-stream setup retries independently when Firestore temporarily returns resource exhaustion, so one failed compatibility checkpoint does not take the MilesWeb API offline. This is not a real-time change feed; do not retire Firestore based on this mirror alone.

## HTTP interface and security

`claimEmployeeDevice`, `endEmployeeDevices` and `adminSetEmployeePassword` are authenticated POST endpoints. The Firebase ID token is verified, including revocation. Role checks are read from Firestore; client-supplied roles are ignored. Device session ownership uses an installation secret whose SHA-256 digest is server-private. Updated apps retain the same session when the installation proof matches. A second installation is rejected while the prior session is active. Admin sign-out revokes database access and refresh tokens.

Firestore rules deny client access to private session proofs, backend job state and event checkpoints. Requests have bounded body sizes, origin restrictions and per-user rate limits. The health response includes status only, without employee data or credentials.

## Durable event handling

The MySQL compatibility copy uses a bounded paged reconciliation over the curated Firestore inventory (70 root collections plus machine history). It pages 10 documents at a time, applies no more than three concurrent MySQL writes, and repeats a completed inventory pass every five minutes. Identical payloads are treated idempotently to avoid needless revision churn. The path-preserving `fsm_documents` copy encodes Firestore timestamps, GeoPoints, references, and byte arrays with explicit JSON markers. Health reports current collection, page queue depth, completed writes, last success, and sync errors. Firestore-only changes can take up to one sweep interval to appear in MySQL; migrate application writes to the MySQL API before treating this compatibility copy as authoritative. New app collections must be added to the inventory before they are reconciled.

Eight snapshot streams observe pending/running jobs, pending location requests, pending support email, immutable location attempts, location history, device connectivity health and attendance. Timed jobs live in `backendTasks`; event cursors live in `backendState`. A process restart reattaches listeners, resumes pending work and recovers expired two-minute execution leases. Failed jobs retry up to nine times with increasing delay. Duplicate executions are handled idempotently.

The server times out silent admin requests independently of an open browser. Three consecutive location failures produce one support incident with attempt timestamps. A successful later location resets the counter. Unknown device status remains unknown; a timeout alone does not prove GPS or cellular data was switched off. Checkout closes the normal collection window; only a valid pre-checkout time-limited exception can extend it.

Monitoring email uses a timestamped HMAC to the existing WordPress mail endpoint. The PHP endpoint suppresses theme/plugin/shutdown HTML and returns strict JSON. It locks and deduplicates sends by incident ID. Mail-server acceptance is recorded separately from failure; it does not establish recipient Inbox delivery. `scripts/retry-pending-monitoring-mail.cjs` can recover recent failed queue items after a delivery fault is repaired.

## Cost and limits

The deployment uses the existing paid MilesWeb plan without an additional subscription and leaves Firebase billing unchanged. Firebase Spark quotas and the hosting account's CPU/memory/process limits still apply. The worker does not enable paid scaling or buy capacity. Exceeding available quotas can interrupt service; zero additional cost does not mean unlimited capacity or uptime.

## Verification

Run the seven backend tests against the dedicated demo Auth/Firestore emulators. The production smoke script creates one disposable synthetic employee and cleans up only its records. It verifies sign-in, upgrade continuity, second-device rejection, rules, punches, location reconciliation, three failures/email acceptance, checkout, password reset and forced sign-out. This does not replace physical Android checks of GPS, permissions, notification removal, background restrictions and offline synchronisation.
