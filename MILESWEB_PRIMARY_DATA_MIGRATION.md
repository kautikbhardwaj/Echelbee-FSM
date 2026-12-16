# MilesWeb primary database migration

## Target arrangement

- **MilesWeb MySQL/MariaDB:** primary store for FSM business records.
- **Firebase Authentication:** sign-in identity and token verification during the first migration stage. Firestore remains the current live record store until every app and portal screen has been moved and verified.
- **Android offline queue:** keeps attendance, leave, and location events locally only while the device has no connection; event IDs make retries idempotent.
- **Google Drive:** private recovery copy of an already encrypted database snapshot. Drive is not used as a live database.

This repository contains the MySQL schema, a restricted authenticated API foundation, encrypted Firestore export and MySQL import tools, and encrypted Drive backup upload. Exported values retain explicit Firestore type markers for timestamps, geographic points, references, and byte arrays so clients can decode them without guessing from field names. The API has scoped record reads, list queries, transactional admin record changes with audit entries, and an idempotent event endpoint for selected attendance/location events. The admin API also guards account roles and access fields from non-root admins.

The MilesWeb MySQL database and restricted database user have been configured, the schema has been applied, and the production mirror has been verified healthy. The mirror copies Firestore data into MySQL; by itself, that does **not** make MySQL the live source of truth. The production Firestore-to-MySQL mirror inventory covers the top-level collections used by the Flutter clients plus machine history subcollections. This collection inventory must be kept aligned as new features are added.

The first live write path is active: Android location captures and encrypted offline-queue replays post authenticated, idempotent events to MilesWeb. MySQL stores each capture in `locations/{eventId}` and advances `currentLocations/{uid}` only when the capture is newer. The Android admin location card reads its current-location record from MySQL. A best-effort Firestore compatibility mirror remains active for existing fetch-request controls and screens that have not yet been migrated. The backend update was deployed on 2026-12-16; the health endpoint confirmed MySQL ready, all 76 mirror streams ready, zero queued writes, and no mirror errors after restart. This is a staged transition, not a completed system-wide cutover.

## Required hosting setup

1. Create a dedicated MySQL/MariaDB database and a database user limited to that database. Use the database host/port shown in MilesWeb; prefer a private/local connection from the backend where the plan supports it. Do not put database credentials in the website's public directory, Git, or chat.
2. Confirm the account supports the backend's Node runtime and outbound database connections. The schema uses InnoDB, JSON columns, and `utf8mb4_unicode_ci` for MySQL/MariaDB compatibility.
3. The restricted MySQL configuration is already stored outside the public web root. `mysql.enabled` allows the mirror and `primary*` endpoints to run; it does not switch existing screens or workflows to MySQL.
4. Place the Firebase service account only in the private migration directory for the one-time export. Keep the encryption key separately in a password manager. Generate a random 32-byte key and encode it as base64; never save it beside the encrypted snapshot or upload it to Drive.
5. For Drive backup, authorize a dedicated OAuth client with the Drive file scope needed to create/access the backup folder. The existing Analytics/Search Console authorization does not automatically grant Drive access. Store its refresh token only in the private runtime file.

## One-time migration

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
- Implement the full MilesWeb API operations for employees, sessions, admin edits, attendance correction/regularization, leave approvals, payroll, work orders, machine history, attachments, sales, trash/restore, and settings. The current API only provides scoped document reads, list queries, and a small idempotent sync-event set.
- Move portal pages to the same API and remove direct Firestore access for business records. Keep role and record access checks on the server; never connect a mobile app directly to MySQL.
- Make every offline event queue persist until the API confirms its idempotent event. The location queue now follows this rule; attendance and leave still require the same migration. Preserve captured timestamps and server receive timestamps separately.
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
- Firestore-to-MySQL mirror: running and health-checked; the mirror uses the expanded application collection inventory. Confirm `relational.mysqlMirror.caughtUp` and zero queued writes after deployment before using it as the migration baseline.
- Encrypted point-in-time Firestore snapshot/export: not run. The live mirror is not a substitute for the encrypted, immutable cutover snapshot.
- Google Drive backup authorization: not configured in this code's private runtime.
- Flutter and portal fully migrated: not done; most screens and all remaining web business workflows still use Firestore. Location capture writes are now acknowledged by MySQL, with temporary Firestore compatibility writes still active.
- Production deployment: the mirror expansion and first MySQL location read/write path are deployed. Full business-data cutover is not done.
