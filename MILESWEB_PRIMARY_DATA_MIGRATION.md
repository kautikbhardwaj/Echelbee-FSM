# MilesWeb primary database migration

## Full Firebase retirement target

The owner intends to keep Firebase on the current paid plan for one month only, then downgrade. The target is to remove all live application dependencies on Firebase before the downgrade in January 2027. Do not downgrade based on the Firestore-to-MySQL document import alone.

This is a full service migration, not only a database copy. The current build still uses Firebase Authentication for sign-in and API authorization, Firestore in Flutter screens and backend workflows, Firebase Cloud Messaging on Android, and Firebase Functions/Firestore triggers for session and monitoring work. The Android project still applies Google Services and bundles `google-services.json`. The Firebase storage bucket is configured, but no `FirebaseStorage` SDK call was found in the scanned source; its contents still need an inventory before the bucket can be retired.

### Retirement gates

- [x] Inventory and export all Firestore root collections and nested collections. The recursive 2026-12-17 snapshot contains 4,200 documents from 40 root collections, including 17 user profiles; the manifest declares nested collections and the importer verified the encrypted snapshot hash and record count.
- [x] Reconcile the five differing monitoring/location records without overwriting newer MilesWeb state. Their destination timestamps were later than the source snapshot; the destination versions were retained and all five conflict records marked resolved. Encrypted recovery snapshots exist before and after the import.
- [ ] Migrate sign-in and account lifecycle to a MilesWeb identity service. The 17 Firebase password-provider accounts and modified-SCRYPT parameters are in an AES-256-GCM encrypted private export on MilesWeb; the temporary hash-config IAM permission has been removed. Seven nondeleted accounts (two admins and five employees) are imported into MySQL. Ten deleted employee profiles remain archived and cannot sign in. Password verification is implemented; the app now attempts a MilesWeb session after successful Firebase sign-in, stores the opaque session securely, and uses it for compatible API calls. Account lifecycle, password-change hash replacement, and production identity activation remain incomplete; never store raw passwords or PINs.
- [ ] Replace Firebase token verification and custom-token/device-session flows in the MilesWeb API, Android client, admin web portal, and admin-phone application with MilesWeb-issued, revocable sessions.
- [ ] Move all business reads/writes and background jobs to MySQL/MilesWeb. Remove Firestore compatibility mirrors and fallback paths only after every client is cut over.
- [ ] Replace Firebase push and callable/background functions with the selected MilesWeb notification and scheduled-worker design. Confirm employee alerts, admin alerts, and location-inactivity email still work without FCM or Firebase Functions.
- [ ] Verify Firebase Storage retirement. The configured bucket lookup returned HTTP 404 for `ech-el-bee-fsm.firebasestorage.app`; this does not prove that all referenced files are absent. Confirm bucket configuration and enumerate objects before retiring Storage.
- [ ] Remove Firebase SDKs, Google Services plugin/configuration, Firebase Admin/Functions packages, Firebase rules/indexes, and Firebase-only release/configuration code from production builds after the cutover is stable.
- [ ] Verify the website, admin portal, employee app, and separate admin-phone app against MilesWeb only. Keep encrypted source and MySQL recovery exports until the owner confirms the post-cutover data checks.

The source inventory already shows Firebase references across `main.dart`, `admin_features.dart`, `field_operations.dart`, sales, payroll, communications, login, employee lifecycle, location requests, visitor analytics, and other screens. This list is not evidence that those workflows have been migrated. Each must be switched and verified before Firebase is considered retired.

## Target arrangement

- **MilesWeb MySQL/MariaDB:** primary store for each business workflow as it is individually cut over. The whole application is not yet switched.
- **Firebase Authentication:** sign-in identity and token verification during this migration. Firestore remains a compatibility store for workflows and screens not yet moved.
- **Android offline queue:** location events use the durable queue; attendance and leave still have Firestore compatibility/fallback behavior and are not yet fully offline-migrated.
- **Google Drive:** private recovery copy of an already encrypted database snapshot. Drive is not used as a live database.

This repository contains the MySQL schema, a restricted authenticated API foundation, encrypted Firestore export and MySQL import tools, and encrypted Drive backup upload. Exported values retain explicit Firestore type markers for timestamps, geographic points, references, and byte arrays so clients can decode them without guessing from field names. The API has scoped record reads, list queries, transactional admin record changes with audit entries, and an idempotent event endpoint for selected attendance/location events. The admin API also guards account roles and access fields from non-root admins.

The MilesWeb MySQL database, restricted database user, and schema are configured. The complete recursive Firestore snapshot has been imported/reconciled; the application still has Firebase dependencies. The Firebase Console showed the project on Blaze on 2026-12-17 for the user's one-month migration window. Do not downgrade until all application dependencies are removed and final data, auth, storage, notification, and billing checks pass.

### Live checkpoint — 2026-12-17 22:33 IST

Backend build 73 (`1.1.57`) was deployed to MilesWeb and verified through the live health endpoint. The Node worker is healthy (`workerReady:true`), the MySQL primary is ready, and the Firestore compatibility mirror reports all 70 of 70 monitored collections ready and caught up, with no recorded mirror error. This verifies the running backend and current data mirror only; it does not mean application-wide Firebase retirement is complete. The MilesWeb identity flag is still off, and the mobile app, web portal, admin-phone app, background services, and business workflows still contain Firebase dependencies. Keep Firebase available until those dependencies are individually migrated and the end-to-end retirement gates pass.

Business workflows are being cut over in stages. Android location captures post authenticated, idempotent events to MilesWeb; MySQL stores each capture in `locations/{eventId}` and advances `currentLocations/{uid}` only when the capture is newer. The Android admin location card reads its current-location record from MySQL. Attendance punch status and punch writes use MilesWeb/MySQL first, with a best-effort Firestore compatibility mirror and legacy fallback retained. Leave requests and admin review/cancel actions use MilesWeb/MySQL first; employee leave lists and admin leave/calendar views read MySQL, while compatibility writes remain for older screens. The field-work dashboard, report archive, employee activity view, assigned-work list, machine directory, and machine service-history screen now read from MilesWeb/MySQL. New field work orders, engineer progress/hold/completion reports, admin assignment, turnaround timing, closure, and auto-assignment settings are also MySQL-first; the API mirrors selected work-order writes back to Firestore for existing notification and legacy screens. Admin customer directory listing, manual edits, and spreadsheet/document imports now use MySQL first and mirror successful changes back to Firestore. The admin dashboard metrics and employee directory now read from MySQL. Employee profile creation and editable profile fields are committed to MySQL first; indexed username and employee-code uniqueness checks run in the same database transaction. Firebase Authentication remains the identity provider, and a narrowly scoped self-profile endpoint allows a signed-in employee to load their own profile before claiming the required device session. Account access changes, session management, service-report customer upserts, machine import/index repair, customer trash/restore, payroll, sales, marketing, attachments, and other HR/settings workflows still include Firestore-backed paths. The paged compatibility sweep is a bounded reconciliation mechanism; its five-minute interval means Firestore-only writes can be delayed before they appear in MySQL. Do not disable Firestore until remaining workflows are migrated and the production health endpoint reports all inventoried collections complete, zero pending page writes, no sync errors, and a successful full encrypted snapshot comparison.

## Required hosting setup

1. Create a dedicated MySQL/MariaDB database and a database user limited to that database. Use the database host/port shown in MilesWeb; prefer a private/local connection from the backend where the plan supports it. Do not put database credentials in the website's public directory, Git, or chat.
2. Confirm the account supports the backend's Node runtime and outbound database connections. The schema uses InnoDB, JSON columns, and `utf8mb4_unicode_ci` for MySQL/MariaDB compatibility.
3. The restricted MySQL configuration is already stored outside the public web root. `mysql.enabled` allows the mirror and `primary*` endpoints to run; it does not switch existing screens or workflows to MySQL.
4. Place the Firebase service account only in the private migration directory for the one-time export. Keep the encryption key separately in a password manager. Generate a random 32-byte key and encode it as base64; never save it beside the encrypted snapshot or upload it to Drive.
5. For Drive backup, authorize a dedicated OAuth client with the Drive file scope needed to create/access the backup folder. The existing Analytics/Search Console authorization does not automatically grant Drive access. Store its refresh token only in the private runtime file.

## One-time migration

### Snapshot import status — 2026-12-17

Encrypted snapshots are stored in MilesWeb's private directory, outside the web root and Git. The complete recursive Firestore export at `private/firestore-full-recursive-20261217.enc` passed hash, decryption, scope, and record-count validation before import. Its manifest reports 4,200 documents from 40 root collections, including nested collections and 17 user profiles.

The apply report processed all 4,200 source documents: 4,195 destination records were already identical and five differed. No source records were missing from MySQL. The five differences were `backendState`, `currentLocations`, `locationFailureStates`, `locationRequests`, and `monitoringHealth` records. The destination timestamps were newer, so the MilesWeb versions were kept; the conflict ledger now has zero open conflicts and five resolved entries. MySQL currently contains 4,206 document records, including six MilesWeb-only records. A post-import encrypted recovery snapshot contains 4,206 documents plus the five resolved conflict ledger entries.

An encrypted pre-import MySQL recovery snapshot and a separate post-import recovery snapshot are stored privately. The post-import SQL count and snapshot agree on 4,206 documents; the current source snapshot and importer counts above are the verified import figures.

The importer's `--snapshot` dry-run validates decryption, manifest integrity, and record shape; it does not query MySQL for conflicts. The apply report and explicit source/destination comparison above were used for reconciliation. The source remained live during the export, so the existing compatibility mirror must continue until the final write freeze and cutover comparison.

The recursive document snapshot does not migrate Firebase Authentication credentials or binary Storage files. Profile exports redact legacy password, PIN, biometric-secret, and session-token fields. The first Firebase account listing did not include hashes; the later scoped export retrieved password hashes, salts, and project SCRYPT settings for all 17 password-provider accounts, as documented below. The configured Storage bucket lookup returned 404; object inventory is still unverified.

### Authentication credential export — 2026-12-17

Firebase returned all 17 password-provider accounts with password hashes and salts after a temporary project role containing only `firebaseauth.configs.getHashConfig` was granted to the MilesWeb runtime service account. The project hash configuration and account records were encrypted with AES-256-GCM using a separate key file in the same restricted MilesWeb migration directory. The encrypted file has mode `0600`, and the containing directory has mode `0700`. The export command reported 17 accounts and a 6,184-byte encrypted envelope. No hashes, salts, signer key, salt separator, or encryption key were printed. The temporary role binding was removed and IAM visibly confirmed it was absent; the runtime service account's pre-existing roles remain unchanged. The encrypted file and key are outside the public web root; this protects them from public HTTP access but does not protect against compromise of the hosting account. The export is not yet imported or used to authenticate a production password. Do not remove it or downgrade Firebase until MilesWeb sign-in and cutover are verified.

The migration branch contains a Firebase modified-SCRYPT verifier, an encrypted-export reader that enforces private-file permissions, a fail-closed/idempotent MySQL credential importer, SQL credential/session tables, and feature-gated `/v1/auth/sign-in`, `/v1/auth/session`, and `/v1/auth/sign-out` endpoints. The verifier matches Firebase's published known-answer sample and accepts Firebase's URL-safe Base64 representation. A privacy-safe aggregate check found 17 exported accounts and matching profile documents. Seven nondeleted accounts—two admins and five employees—were imported; ten deleted employee profiles remain archived and were excluded from active sign-in. Login-directory documents are optional because older accounts use the username fallback. Firebase UID-to-profile identity is authoritative. The SQL database stores per-account hashes and salts; project SCRYPT parameters remain in the encrypted private export. The current app can use MilesWeb bearer sessions for compatible API calls but still uses Firebase authentication and direct Firebase services. Password changes invalidate and remove the old MySQL-imported hash until the new Firebase hash is re-exported and imported. The production identity flag remains off.

From the deployed backend directory, run `node import-firebase-auth.cjs` to validate active account/profile/username mappings without inserting credentials. The production import completed with seven accounts mapped and imported (two admins, five employees), ten deleted profiles skipped, and zero blocking identity conflicts. The importer prints aggregate counts only and is idempotent for identical credential rows; a conflicting row aborts the entire transaction without overwriting it. Keep `FSM_MILESWEB_IDENTITY_ENABLED` off until password/session verification and client cutover work are ready.

When hosting stores Firebase project metadata and MySQL credentials in separate private files, set `FSM_RUNTIME_CONFIG` to the private `runtime.json` and `FSM_MYSQL_CONFIG` to the private `mysql-primary.json`. Both paths must remain inside `FSM_PRIVATE_DIR`; do not combine or copy their secrets into the public site directory.

This account bootstrap is not a full Firebase retirement. Remaining workflows still read or write Firestore, and changes must stay synchronized until their clients are fully moved to the MilesWeb API.

Use a private directory outside `public_html` for the service-account file, encrypted snapshots, manifests, and temporary keys.

1. Export the current Firestore documents to an AES-256-GCM encrypted JSONL snapshot. Set `FSM_PRIVATE_DIR`, `FSM_MIGRATION_OUTPUT`, and `FSM_MIGRATION_ENCRYPTION_KEY`, then run:

   ```text
   node scripts/export_firestore_snapshot.cjs
   ```

   The exporter walks root collections and nested subcollections. It does not export Firebase Authentication accounts or Firebase Storage objects. Existing file attachments and identity credentials must be migrated separately before removing those Firebase dependencies.

2. Install the schema on the new database. The backend can also initialize it at startup after MySQL is configured, but do this only against the new, empty database.
3. First run a dry import with `FSM_RUNTIME_CONFIG` pointing to the private runtime file:

   ```text
   node scripts/import_mysql_snapshot.cjs --snapshot <private-encrypted-snapshot>
   ```

4. Review the dry-run integrity and record-shape result. The existing database is not empty; the importer is idempotent for identical records and preserves differing destination records as conflicts. Take an encrypted MySQL recovery snapshot before applying new groups, then import:

   ```text
   node scripts/import_mysql_snapshot.cjs --snapshot <private-encrypted-snapshot> --apply
   ```

   Conflicting records are reported and preserved for review; the importer never overwrites a different existing record. The current dry-run does not query MySQL for conflicts, so review the apply report and conflict ledger after the recovery snapshot.

## App and portal work still required before switching

- Replace the remaining direct Firestore reads, queries, streams, and writes in both Flutter clients with API-backed repositories. The current app has many direct Firestore touchpoints; the added `PrimaryDataStore` and the location-card migration are starting points, not a completed screen migration.
- Implement the full MilesWeb API operations for employees, sessions, admin edits, attendance correction/regularization, payroll, work orders, machine history, attachments, sales, trash/restore, and settings. Attendance punches and leave request/review are now additional MySQL-first paths, but adjacent settings, corrections, payroll, and many admin screens remain on Firestore.
- Move portal pages to the same API and remove direct Firestore access for business records. Keep role and record access checks on the server; never connect a mobile app directly to MySQL.
- Make every offline event queue persist until the API confirms its idempotent event. The location queue follows this rule; attendance and leave still need a unified MySQL-backed offline outbox and verified replay. Preserve captured timestamps and server receive timestamps separately.
- Migrate or replace Firebase Storage attachments before disabling Storage. For the owner's full-retirement target, Firebase Auth must also be replaced before downgrade; the original “keep Firebase Auth” staging assumption is superseded.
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

## Current readiness — 2026-12-17 (updated after build 73 deployment)

- Firebase is on Blaze for the user's one-month migration window. Do not downgrade yet.
- The complete recursive Firestore snapshot was imported and reconciled as described above. Five newer MilesWeb monitoring/location states were retained; there are no open migration conflicts.
- Build 73 is live. A production health request reports MySQL ready, `workerReady:true`, and the compatibility mirror caught up across all 70 monitored collections with no sync error. This verifies the bridge is running, not the final MilesWeb-only cutover.
- Flutter still directly depends on Firebase Auth and Firestore for login and many business screens. The backend still verifies Firebase ID tokens and uses Firebase Admin/Firestore listeners and Firebase Cloud Messaging. These systems have not been cut over to MilesWeb-only operation.
- The 17 Firebase password accounts and modified-SCRYPT parameters are available in a private AES-256-GCM export on MilesWeb; the temporary hash-config IAM grant has been removed. Seven nondeleted accounts (two admins and five employees) are now in MySQL; ten deleted employee profiles are excluded from active sign-in and remain in the archive. The production identity feature flag stays off pending client cutover and end-to-end session verification. The configured Storage bucket returned 404; its object inventory is still not proven empty.
- Live employee app, admin web portal, separate admin-phone app, and website traffic have not been cut over exclusively to MilesWeb. Do not disable Firebase services or downgrade until every client and background job is migrated and verified.
- The exporter scope fix and private-host importer root fix are in the local repository; private snapshots and configuration are excluded from Git.
