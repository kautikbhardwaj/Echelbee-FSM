# MilesWeb primary database migration

## Full Firebase retirement target

The owner intends to keep Firebase on the current paid plan for one month only, then downgrade. The target is to remove all live application dependencies on Firebase before the downgrade in January 2027. Do not downgrade based on the Firestore-to-MySQL document import alone.

This is a full service migration, not only a database copy. The current build still uses Firebase Authentication for sign-in and API authorization, Firestore in Flutter screens and backend workflows, Firebase Cloud Messaging on Android, and Firebase Functions/Firestore triggers for session and monitoring work. The Android project still applies Google Services and bundles `google-services.json`. The Firebase storage bucket is configured, but no `FirebaseStorage` SDK call was found in the scanned source; its contents still need an inventory before the bucket can be retired.

### Retirement gates

- [ ] Inventory every live Firestore root collection and nested collection; export current data and verify document counts and hashes against MySQL. The application source references collections beyond the nine snapshot groups captured so far. A manifest named `full-firestore-02-nested` currently declares `includesSubcollections: false`; it cannot be treated as the complete recursive attendance/leave export.
- [ ] Reconcile the existing three customer/machine conflicts against the current Firebase source without overwriting destination records silently. Take an encrypted MySQL recovery snapshot before any conflict resolution or bulk import.
- [ ] Migrate sign-in and account lifecycle to the MilesWeb identity service. Firebase does not provide plaintext passwords for export. Preserve usernames and roles, then use a controlled password-reset/re-enrollment flow for each account unless a supported hash-verification migration is implemented. Do not store raw passwords or PINs.
- [ ] Replace Firebase token verification and custom-token/device-session flows in the MilesWeb API, Android client, admin web portal, and admin-phone application with MilesWeb-issued, revocable sessions.
- [ ] Move all business reads/writes and background jobs to MySQL/MilesWeb. Remove Firestore compatibility mirrors and fallback paths only after every client is cut over.
- [ ] Replace Firebase push and callable/background functions with the selected MilesWeb notification and scheduled-worker design. Confirm employee alerts, admin alerts, and location-inactivity email still work without FCM or Firebase Functions.
- [ ] Inventory the configured Firebase Storage bucket; copy required objects to private MilesWeb storage, update attachment/report URLs and access control, then verify downloads and retention.
- [ ] Remove Firebase SDKs, Google Services plugin/configuration, Firebase Admin/Functions packages, Firebase rules/indexes, and Firebase-only release/configuration code from production builds after the cutover is stable.
- [ ] Verify the website, admin portal, employee app, and separate admin-phone app against MilesWeb only. Keep encrypted source and MySQL recovery exports until the owner confirms the post-cutover data checks.

The source inventory already shows Firebase references across `main.dart`, `admin_features.dart`, `field_operations.dart`, sales, payroll, communications, login, employee lifecycle, location requests, visitor analytics, and other screens. This list is not evidence that those workflows have been migrated. Each must be switched and verified before Firebase is considered retired.

## Target arrangement

- **MilesWeb MySQL/MariaDB:** primary store for each business workflow as it is individually cut over. The whole application is not yet switched.
- **Firebase Authentication:** sign-in identity and token verification during this migration. Firestore remains a compatibility store for workflows and screens not yet moved.
- **Android offline queue:** location events use the durable queue; attendance and leave still have Firestore compatibility/fallback behavior and are not yet fully offline-migrated.
- **Google Drive:** private recovery copy of an already encrypted database snapshot. Drive is not used as a live database.

This repository contains the MySQL schema, a restricted authenticated API foundation, encrypted Firestore export and MySQL import tools, and encrypted Drive backup upload. Exported values retain explicit Firestore type markers for timestamps, geographic points, references, and byte arrays so clients can decode them without guessing from field names. The API has scoped record reads, list queries, transactional admin record changes with audit entries, and an idempotent event endpoint for selected attendance/location events. The admin API also guards account roles and access fields from non-root admins.

The MilesWeb MySQL database, restricted database user, and schema are configured. An encrypted point-in-time snapshot pass has now been imported to MySQL, but it is not the completed migration: most snapshots covered top-level collections only, the source remained live during transfer, and the application still has Firebase dependencies. The Firebase Console showed the project on Blaze on 2026-12-17 for the user's one-month migration window. Do not downgrade until all application dependencies are removed and final data, auth, storage, notification, and billing checks pass.

Business workflows are being cut over in stages. Android location captures post authenticated, idempotent events to MilesWeb; MySQL stores each capture in `locations/{eventId}` and advances `currentLocations/{uid}` only when the capture is newer. The Android admin location card reads its current-location record from MySQL. Attendance punch status and punch writes use MilesWeb/MySQL first, with a best-effort Firestore compatibility mirror and legacy fallback retained. Leave requests and admin review/cancel actions use MilesWeb/MySQL first; employee leave lists and admin leave/calendar views read MySQL, while compatibility writes remain for older screens. The field-work dashboard, report archive, employee activity view, assigned-work list, machine directory, and machine service-history screen now read from MilesWeb/MySQL. New field work orders, engineer progress/hold/completion reports, admin assignment, turnaround timing, closure, and auto-assignment settings are also MySQL-first; the API mirrors selected work-order writes back to Firestore for existing notification and legacy screens. Admin customer directory listing, manual edits, and spreadsheet/document imports now use MySQL first and mirror successful changes back to Firestore. The admin dashboard metrics and employee directory now read from MySQL. Employee profile creation and editable profile fields are committed to MySQL first; indexed username and employee-code uniqueness checks run in the same database transaction. Firebase Authentication remains the identity provider, and a narrowly scoped self-profile endpoint allows a signed-in employee to load their own profile before claiming the required device session. Account access changes, session management, service-report customer upserts, machine import/index repair, customer trash/restore, payroll, sales, marketing, attachments, and other HR/settings workflows still include Firestore-backed paths. The paged compatibility sweep is a bounded reconciliation mechanism; its five-minute interval means Firestore-only writes can be delayed before they appear in MySQL. Do not disable Firestore until remaining workflows are migrated and the production health endpoint reports all inventoried collections complete, zero pending page writes, no sync errors, and a successful full encrypted snapshot comparison.

## Required hosting setup

1. Create a dedicated MySQL/MariaDB database and a database user limited to that database. Use the database host/port shown in MilesWeb; prefer a private/local connection from the backend where the plan supports it. Do not put database credentials in the website's public directory, Git, or chat.
2. Confirm the account supports the backend's Node runtime and outbound database connections. The schema uses InnoDB, JSON columns, and `utf8mb4_unicode_ci` for MySQL/MariaDB compatibility.
3. The restricted MySQL configuration is already stored outside the public web root. `mysql.enabled` allows the mirror and `primary*` endpoints to run; it does not switch existing screens or workflows to MySQL.
4. Place the Firebase service account only in the private migration directory for the one-time export. Keep the encryption key separately in a password manager. Generate a random 32-byte key and encode it as base64; never save it beside the encrypted snapshot or upload it to Drive.
5. For Drive backup, authorize a dedicated OAuth client with the Drive file scope needed to create/access the backup folder. The existing Analytics/Search Console authorization does not automatically grant Drive access. Store its refresh token only in the private runtime file.

## One-time migration

### Snapshot import status — 2026-12-17

Encrypted snapshot artifacts are stored in MilesWeb's private directory, outside the web root and Git. Every selected snapshot passed a dry-run before import. The applied groups contained 4,076 snapshot rows: 203 were newly inserted, 3,870 were already identical, and 3 differing rows were preserved as conflicts. These are importer row totals and include overlapping collection scopes, so they are not a deduplicated source-document count.

The 200-row `customers`, `machines`, `serviceCalls`, `salesLeads`, and `salesTenders` snapshot declared and included subcollections. The other applied groups covered the remaining root collection batches but declared `includesSubcollections:false`. Nested subcollections outside those five roots are therefore not yet proven migrated. The three conflicts are in customer/machine records; the importer recorded them and did not overwrite any conflicting destination record. A fresh recursive export is required to resolve them against current source data.

The exporter was fixed so `FSM_MIGRATION_INCLUDE_SUBCOLLECTIONS=1` both traverses nested collections and declares recursive scope in the manifest. The importer was fixed to find the MySQL module when run from a private staging directory through `FSM_APP_ROOT`. A new encrypted recursive export set was captured on 2026-12-17, including 2,145 location records, 542 location-monitoring records, 496 sales records, and 247 audit/backend/trash records. The account and service-related exports also completed. These new exports have not yet been imported or reconciled, and their aggregate coverage is not yet proven complete because the source collection inventory identified additional roots and one candidate attendance snapshot still declares nonrecursive scope.

The importer’s current `--snapshot` dry-run validates decryption, manifest integrity, and record shape, but it does not query MySQL to detect record conflicts. Never treat that command alone as a source/destination parity check. Before applying a recursive snapshot, create an encrypted MySQL recovery snapshot, then use the importer’s non-overwriting apply behavior and review its conflict ledger. Reconcile the final source-to-destination counts and hashes separately.

This snapshot pass does not migrate Firebase Authentication credentials or Firebase Storage files. User profile exports redact legacy password, PIN, biometric-secret, and session-token fields. Firebase Authentication needs a replacement sign-in and password re-enrollment plan; attachments require a separate Storage inventory and transfer.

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

## Current readiness — 2026-12-17

- Firebase is on Blaze for the user's one-month migration window. Do not downgrade yet.
- MySQL is primary for selected location, attendance, leave, field work, machine/customer, dashboard, and employee-profile workflows, but Firebase remains active as an identity provider, compatibility store, and backend dependency.
- The snapshot import is applied as detailed above; three logged conflicts remain and recursive export coverage is incomplete.
- Flutter still has many direct Firebase Auth and Firestore accesses across login, admin, payroll, sales/marketing, machine history, settings, trash, employee communications, and app updates. The backend still uses Firebase Admin for authentication verification, compatibility Firestore operations, jobs, and Firebase Cloud Messaging.
- Firebase Auth credentials, Firebase Storage attachments, and push-notification delivery have not been migrated. The current importer does not export those assets.
- Live app and portal traffic have not been cut over exclusively to MilesWeb. Do not disable Firebase services or downgrade until data parity and all replacements are verified.
- The exporter scope fix and private-host importer root fix are in the local repository; private snapshots and configuration are excluded from Git.
