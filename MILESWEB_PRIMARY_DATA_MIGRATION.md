# MilesWeb primary database migration

## Target arrangement

- **MilesWeb MySQL/MariaDB:** primary store for each business workflow as it is individually cut over. The whole application is not yet switched.
- **Firebase Authentication:** sign-in identity and token verification during this migration. Firestore remains a compatibility store for workflows and screens not yet moved.
- **Android offline queue:** location events use the durable queue; attendance and leave still have Firestore compatibility/fallback behavior and are not yet fully offline-migrated.
- **Google Drive:** private recovery copy of an already encrypted database snapshot. Drive is not used as a live database.

This repository contains the MySQL schema, a restricted authenticated API foundation, encrypted Firestore export and MySQL import tools, and encrypted Drive backup upload. Exported values retain explicit Firestore type markers for timestamps, geographic points, references, and byte arrays so clients can decode them without guessing from field names. The API has scoped record reads, list queries, transactional admin record changes with audit entries, and an idempotent event endpoint for selected attendance/location events. The admin API also guards account roles and access fields from non-root admins.

The MilesWeb MySQL database and restricted database user have been configured and the schema has been applied. The Firestore compatibility copy is still blocked: Firestore currently returns `RESOURCE_EXHAUSTED: Quota exceeded` on the first collection (`users`), so no collection has completed its initial copy. Build 72 uses bounded pages (10 documents at a time, three MySQL writes concurrently), a private persistent per-collection cursor, retry backoff, and staggered event-listener startup. A project-wide quota error pauses the inventory at the blocked collection and resumes from its saved point rather than issuing reads across the remaining collections. Quota-limited sweeps back off from five minutes to at most one hour; other incomplete sweeps retry every minute and complete passes are revisited every five minutes. Firestore listener retries also back off on quota errors rather than reconnecting every 30 seconds. Health reports the sweep phase, attempt count, last attempt and completion times, duration, and next retry time. This is a compatibility/reconciliation bridge, not a claim that every application workflow has been cut over or that Firestore can be retired. Keep the collection inventory aligned as new features are added.

Business workflows are being cut over in stages. Android location captures post authenticated, idempotent events to MilesWeb; MySQL stores each capture in `locations/{eventId}` and advances `currentLocations/{uid}` only when the capture is newer. The Android admin location card reads its current-location record from MySQL. Attendance punch status and punch writes use MilesWeb/MySQL first, with a best-effort Firestore compatibility mirror and legacy fallback retained. Leave requests and admin review/cancel actions use MilesWeb/MySQL first; employee leave lists and admin leave/calendar views read MySQL, while compatibility writes remain for older screens. The field-work dashboard, report archive, employee activity view, assigned-work list, machine directory, and machine service-history screen now read from MilesWeb/MySQL. New field work orders, engineer progress/hold/completion reports, admin assignment, turnaround timing, closure, and auto-assignment settings are also MySQL-first; the API mirrors selected work-order writes back to Firestore for existing notification and legacy screens. Admin customer directory listing, manual edits, and spreadsheet/document imports now use MySQL first and mirror successful changes back to Firestore. The admin dashboard metrics and employee directory now read from MySQL. Employee profile creation and editable profile fields are committed to MySQL first; indexed username and employee-code uniqueness checks run in the same database transaction. Firebase Authentication remains the identity provider, and a narrowly scoped self-profile endpoint allows a signed-in employee to load their own profile before claiming the required device session. Account access changes, session management, service-report customer upserts, machine import/index repair, customer trash/restore, payroll, sales, marketing, attachments, and other HR/settings workflows still include Firestore-backed paths. The paged compatibility sweep is a bounded reconciliation mechanism; its five-minute interval means Firestore-only writes can be delayed before they appear in MySQL. Do not disable Firestore until remaining workflows are migrated and the production health endpoint reports all inventoried collections complete, zero pending page writes, no sync errors, and a successful full encrypted snapshot comparison.

## Required hosting setup

1. Create a dedicated MySQL/MariaDB database and a database user limited to that database. Use the database host/port shown in MilesWeb; prefer a private/local connection from the backend where the plan supports it. Do not put database credentials in the website's public directory, Git, or chat.
2. Confirm the account supports the backend's Node runtime and outbound database connections. The schema uses InnoDB, JSON columns, and `utf8mb4_unicode_ci` for MySQL/MariaDB compatibility.
3. The restricted MySQL configuration is already stored outside the public web root. `mysql.enabled` allows the mirror and `primary*` endpoints to run; it does not switch existing screens or workflows to MySQL.
4. Place the Firebase service account only in the private migration directory for the one-time export. Keep the encryption key separately in a password manager. Generate a random 32-byte key and encode it as base64; never save it beside the encrypted snapshot or upload it to Drive.
5. For Drive backup, authorize a dedicated OAuth client with the Drive file scope needed to create/access the backup folder. The existing Analytics/Search Console authorization does not automatically grant Drive access. Store its refresh token only in the private runtime file.

## One-time migration

### Account-only bootstrap (current scope)

The user confirmed that only existing accounts need to be retained; old attendance, leave, payroll, service, machine, sales, marketing, and other business records may be recreated. Use a collection-scoped encrypted snapshot so this first transfer does not read the other collections:

1. Keep Firebase Authentication as the sign-in provider. Firebase does not expose users' existing passwords for export. This migration moves profile and username-index documents; it does not reset credentials or delete Firebase identities.
2. In the private migration shell, set `FSM_MIGRATION_COLLECTIONS=users,loginDirectory,employeeCodes` and run the exporter below. Collection-scoped exports include top-level documents only. The exporter removes legacy password, PIN, biometric-secret, and session-token fields from user profiles before encryption.
3. Review the encrypted snapshot manifest: it must list exactly `users`, `loginDirectory`, and `employeeCodes`, indicate that subcollections were excluded, and report the record count. If Firestore returns a quota error on `users`, leave production unchanged and retry after the quota window resets.
4. Run the importer without `--apply` first. Confirm that every account profile UID has a corresponding Firebase Authentication identity and inspect any username or employee-code conflicts. Then apply the same snapshot to the configured MilesWeb database. The importer validates that every record stays inside the manifest's declared scope.
5. Compare account counts, UIDs, roles, active/deleted status, usernames, and employee codes between the source manifest and the MySQL import report. Do not disable Firebase Authentication or Firestore. Other business collections remain available to legacy workflows and can be populated again as the MySQL-first modules are used.

When hosting stores Firebase project metadata and MySQL credentials in separate private files, set `FSM_RUNTIME_CONFIG` to the private `runtime.json` and `FSM_MYSQL_CONFIG` to the private `mysql-primary.json`. Both paths must remain inside `FSM_PRIVATE_DIR`; do not combine or copy their secrets into the public site directory.

This account bootstrap is not a full Firebase retirement. Remaining workflows still read or write Firestore, and changes must stay synchronized until their clients are fully moved to the MilesWeb API.

Use a private directory outside `public_html` for the service-account file, encrypted snapshots, manifests, and temporary keys.

1. Export the current Firestore documents to an AES-256-GCM encrypted JSONL snapshot. Set `FSM_PRIVATE_DIR`, `FSM_MIGRATION_OUTPUT`, and `FSM_MIGRATION_ENCRYPTION_KEY`, then run:

   ```text
   node scripts/export_firestore_snapshot.cjs
   ```

   The exporter walks root collections and nested subcollections. It does not export Firebase Authentication accounts or Firebase Storage objects; the initial plan intentionally keeps Firebase Authentication. Existing file attachments must remain available or be migrated separately before removing Firebase Storage dependencies.

2. Install the schema on the new database. The backend can also initialize it at startup after MySQL is configured, but do this only against the new, empty database.
3. First run a dry import with `FSM_RUNTIME_CONFIG` pointing to the private runtime file:

   ```text
   node scripts/import_mysql_snapshot.cjs --snapshot <private-encrypted-snapshot>
   ```

4. Review the dry-run count. Only then import into the empty MySQL database:

   ```text
   node scripts/import_mysql_snapshot.cjs --snapshot <private-encrypted-snapshot> --apply
   ```

   Conflicting records are reported and preserved for review; the importer never overwrites a different existing record. For a clean first import, start with an empty database and resolve any reported conflicts before cutover.

## App and portal work still required before switching

- Replace the remaining direct Firestore reads, queries, streams, and writes in both Flutter clients with API-backed repositories. The current app has many direct Firestore touchpoints; the added `PrimaryDataStore` and the location-card migration are starting points, not a completed screen migration.
- Implement the full MilesWeb API operations for employees, sessions, admin edits, attendance correction/regularization, payroll, work orders, machine history, attachments, sales, trash/restore, and settings. Attendance punches and leave request/review are now additional MySQL-first paths, but adjacent settings, corrections, payroll, and many admin screens remain on Firestore.
- Move portal pages to the same API and remove direct Firestore access for business records. Keep role and record access checks on the server; never connect a mobile app directly to MySQL.
- Make every offline event queue persist until the API confirms its idempotent event. The location queue follows this rule; attendance and leave still need a unified MySQL-backed offline outbox and verified replay. Preserve captured timestamps and server receive timestamps separately.
- Migrate or replace Firebase Storage attachments before disabling Storage. Keep Firebase Auth for the first stage unless a separate identity migration is explicitly planned.
- Validate all active employee/admin roles, current sessions, employee device claims, assignment readers, retention/trash, and date/time handling against an imported staging copy.
- Prepare rollback: freeze writes, take encrypted snapshots, compare document counts and hashes, switch all clients together, and keep Firestore read-only until the agreed verification period ends.

Do not point only one client at MySQL while the other continues writing Firestore. That creates two competing business-record stores and can lose updates.

## Encrypted MySQL recovery snapshot

After a verified MySQL cutover, set `FSM_PRIVATE_DIR`, `FSM_RUNTIME_CONFIG`, `FSM_MIGRATION_OUTPUT`, and the same separately secured 32-byte encryption key, then run:

```text
node scripts/export_mysql_snapshot.cjs
```

The output is encrypted before it leaves the backend process. It includes MySQL document rows, soft-delete flags, idempotent sync events, audit events, and open/resolved migration-conflict records. The export does not include a binary dump of the database engine's internal metadata. Upload an encrypted snapshot to the configured private Drive folder with:

```text
node scripts/upload_encrypted_backup_to_drive.cjs <private-encrypted-snapshot>
```

Drive upload verifies the encrypted file hash and records the private Drive file ID in a local sidecar. The backup scripts do not delete older backups. Set backup retention only after deciding how many recovery points to keep.

## Current readiness

- Local implementation foundation: present.
- MySQL schema and restricted connection: configured and verified in MilesWeb.
- Firestore-to-MySQL reconciliation: build 72 is live and adds resumable cursors, quota-aware backoff for reconciliation and Firestore listeners, and health diagnostics for unattended retry status. On 2026-12-16 the Firebase Console showed the project on Spark ($0/month), a no-cost-limit warning, about 717k reads and 1.3k writes in the current quota period, and a quota period ending 2026-12-17 13:30 Asia/Kolkata. MilesWeb health reported Firestore `RESOURCE_EXHAUSTED` on the first collection (`users`), zero completed collections, and an automatic next retry. The worker now backs off from five minutes to at most one hour and will resume from the saved collection when reads are accepted. No records have been copied yet; observe a full successful inventory sweep before treating it as a migration baseline.
- Encrypted point-in-time Firestore snapshot/export: not run. The live mirror is not a substitute for the encrypted, immutable cutover snapshot.
- Google Drive backup authorization: not configured in this code's private runtime.
- Flutter and portal fully migrated: not done; payroll, sales/marketing, trash/restore, attachments, account access/session management, and several HR/settings screens still use Firestore-backed paths.
- Production deployment: the web portal `version.json` reports build 68 and backend health reports build 72. The MySQL-first location, attendance, leave, work-order, customer, dashboard, and employee-profile paths remain in place. The production database copy has not completed verification. Full business-data cutover is not done; do not disable Firestore yet.

## Verification update — 2026-12-17

- The latest health check at 01:22 Asia/Kolkata confirms backend build 72 is ready and the MySQL primary connection is ready.
- The automatic retry ran at 01:21 Asia/Kolkata. Firestore still returned `RESOURCE_EXHAUSTED` on `users`; zero of 70 collections are complete, no MySQL mirror checkpoint exists, and no data-copy success has been recorded. The next retry is scheduled for 02:21 Asia/Kolkata.
- The Firebase project remains on Spark at $0/month. Its current quota window is expected to end at 13:30 Asia/Kolkata. Do not enable billing as part of this zero-additional-cost deployment.
- The portal's live `version.json` reports build 68. This page/API status is independent of the APK release registry; do not describe the APK as current based only on the existence of an APK download URL.
- Query Insights showed relatively low counts for the top ordinary queries during the observed day. This does not account for every realtime listener read, so investigate stream fan-out and client listener volume before the next quota window if the mirror continues to fail after reset.
- Follow-up at 09:23 Asia/Kolkata: the 09:22 retry again received `RESOURCE_EXHAUSTED` on `users`; still 0/70 collections complete. Backend build 72 and the MySQL primary remain ready. The worker scheduled its next retry for 10:22 Asia/Kolkata. The Firebase quota window has not yet reset.

## Account-only migration check — 2026-12-17

- A fresh Firestore export was attempted from the private MilesWeb shell with only `users`, `loginDirectory`, and `employeeCodes` selected. Firestore returned `RESOURCE_EXHAUSTED: Quota exceeded` before returning any collection data. No snapshot was produced and this attempt imported no new records.
- Read-only comparison of the live MySQL account documents with the server's private relational Firestore projection found 17 MySQL user profiles (2 active admins, 5 active employees, 10 disabled employees), 6 login-directory records, and 6 employee-code records. The 17 matching profile records agree on username, role, account status, employee code, deletion status, and auth-login email; all 6 username and employee-code references resolve to MySQL profiles.
- The private projection also contains three additional active employee profile records that are not keyed to an existing MySQL profile UID. They have no usable matching login-directory or employee-code index in the projection, and one employee code is duplicated among the three. No active/private session or session-event records refer to them in that cache. A live Firebase Authentication enumeration timed out from the hosting environment, so these three records are not safe to add automatically.
- This verifies the 17 indexed account profiles already present in MySQL against the available cache; it does not prove that all current Firebase documents have been exported. After the free Firestore quota resets, rerun the scoped encrypted export and compare the source UIDs and indexes. Keep Firebase Authentication enabled, and do not import the three unindexed profiles until their Firebase identities and duplicate employee code are resolved.
