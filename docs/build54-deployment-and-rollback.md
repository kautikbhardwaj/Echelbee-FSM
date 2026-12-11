# Build 54 deployment and rollback guide

This workspace contains Build 54 outputs. **This guide does not mean Build 54 has been published**: no APK, portal bundle, PHP endpoint, rules, indexes, or migration was uploaded during this work. Publish the APK only after the owner explicitly requests `PUSH APK`.

## Before production deployment

1. Preserve a copy of the current MilesWeb `/public_html/fsm-portal/` tree, especially `api/`, `app-updates/`, and the current web assets.
2. Export the current Firebase Firestore rules and indexes. Keep the copies beside the deployment record.
3. Review `appSettings/organization` and record current values; Build 54 preserves them.
4. Run the schema migration in dry-run mode, inspect the missing-field list, then use `--apply` only if the listed defaults are wanted:

   ```powershell
   node scripts/migrate_build54_schema.js --project=ech-el-bee-fsm
   node scripts/migrate_build54_schema.js --project=ech-el-bee-fsm --apply
   ```

   The script uses Application Default Credentials and never includes a service-account key. Its `--apply` mode only adds missing organization settings.

## Recommended deployment order

1. Deploy Firestore indexes and wait until they show **Enabled**:

   ```powershell
   firebase deploy --project ech-el-bee-fsm --only firestore:indexes
   ```

2. Deploy the updated rules:

   ```powershell
   firebase deploy --project ech-el-bee-fsm --only firestore:rules
   ```

3. Upload `api/support-alert.php` to the existing portal's `api/support-alert.php` location. Keep WordPress's `wp-load.php` path and existing mail configuration intact. Confirm the endpoint using the site's existing authenticated test flow; do not send raw credentials in chat.
4. Upload and extract the Build 54 web bundle at the portal's current `/fsm-portal/` destination. Keep the API directory and app-update directory intact.
5. Install the Build 54 APK manually for device acceptance testing. The APK is not on Firebase's update document or MilesWeb from this work.
6. Verify sign-in after upgrading on the same device; a genuinely different device should still be rejected while the original session lease is active.
7. Verify one successful capture, one unchanged-coordinate capture, a manual fetch, one timeout, the configured threshold escalation, recovery/reset, location history paging/export, and a late-penalty request/approval/rejection using a designated test account.

## Rollback

- Restore the saved portal files, including the previous API endpoint, without deleting `wp-load.php`, media, or unrelated site files.
- Redeploy the saved prior Firestore rules and indexes. Do not delete any Build 54 data fields or records; they are additive and older clients can ignore them.
- The settings migration does not overwrite existing values; if it added fields, leaving those defaults in place is safe. If rollback requires removing them, review each field against current live usage first.
- Android does not allow installing a lower version code as an in-place update. Do not uninstall the app to force a downgrade unless employee data is backed up and a reinstall/recovery procedure is ready. Prefer a forward-fix release with a higher version code.

## Current limitations

- Firebase production rules/indexes and MilesWeb were not deployed in this run.
- The Migration script is provided but was not run against production data.
- PHP CLI is not installed in the workspace; the changed endpoint still needs a PHP lint/test on the hosting runtime.
- Physical-device behavior (Android background scheduling, permission prompts, encryption queue, mail delivery, and install-over-build-53) must be confirmed on Android hardware. Unit tests and a successful package build cannot establish those environment-dependent outcomes.
