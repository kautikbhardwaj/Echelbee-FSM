# Upgrade 61 operations and recovery

## Storage and trust boundaries

Firebase Authentication remains the credential authority. Firestore remains the authoritative application transaction store. Credentials, private mail configuration and service-account JSON remain outside the public website and Git repository on MilesWeb. No new billing plan is required.

The MilesWeb Node process maintains a normalized SQLite reporting projection with foreign keys, identity indexes, source revisions and integrity-conflict quarantine. Firestore writes trigger projection updates; SQL is eventually consistent and is not a replacement for the authoritative financial approval transactions. An unavailable projection must not invent missing data or approve payroll.

Machine attachments stay in the private hosting attachment directory and are returned only by authenticated, ownership-checked APIs. Android locations/counters use encrypted per-user queues. Queue deletion requires acknowledged upload. An old captured event may sync after checkout; a new capture after checkout requires the valid, pre-enabled tracking exception.

## Attendance and financial control

Official policy is versioned by effective date in IST. Actual original punches remain separate from administrative review decisions. Half-day leaves combine by portion; contradictory paid/unpaid overlap requires correction.

The administrator reviews discrepancies, regularizations, leave proposals and negative balances, then locks the employee month. Each lock has an input hash and immutable revision snapshot. Bulk approval executes those checks separately for each selected employee and returns individual failures.

Salary preview requires the locked snapshot. Finalization rechecks inputs and a calculation hash to reject a stale preview. Payment recording is separate. A finalized ledger cannot be silently edited or reopened; subsequent corrections require explicit, audited adjustments. Employees see only their own finalized statements and may raise a clarification without changing payroll.

## Notification delivery

Firestore notification records are durable. Backend tasks acquire a lease, retry with backoff and preserve delivery attempts. HMAC-signed PHP endpoints deliver branded mail through existing WordPress SMTP. Successful transport acceptance does not prove Inbox placement. Missing employee email cannot be fabricated; operational alerts can instead reach the support mailbox and administrator notification center.

The Android foreground location notification is required while tracking. It disappears when tracking ends. Permission requests, operating-system indicators and notifications must remain truthful.

## Before deployment

1. Freeze source and record the Git commit and release manifest.
2. Verify the private Firestore archive hash/count and retain the hosting rollback archive. Preserve the existing signed APK for upgrade compatibility.
3. Run the final Flutter, backend, rules and native regressions; finish browser admin/employee tests and PDF rendering checks.
4. Prepare a web build with `/fsm-portal/` base path. Never publish a QA build or private test assets.
5. Back up deployed rules and private configuration. Apply only the reviewed additive migration, stopping if a source record changed concurrently.
6. Deploy authenticated backend APIs/PHP templates and rules before the new frontend. Bootstrap and check SQL integrity before relying on its reports.
7. Verify root/www, portal, API health, authorized and denied requests, notification delivery and old/new APK session continuity.
8. Publish the single latest APK only after version, hash, size and signing certificate verification. Keep release notes empty as requested.

## Recovery

The pre-upgrade Git tag is `before-upgrade-20261214-build60`. The private Firestore archive includes Timestamp, GeoPoint, document-reference and byte encodings. `scripts/verify-upgrade61-backup.cjs` verifies hash/count by default; `--rehearse` writes only to the explicitly guarded local demo emulator.

The hosting archive `fsm-backend/backups/upgrade-20261214/pre-build61-files-v2.tar.gz` is the successful rollback file archive. The earlier archive may be incomplete and must not be used. This archive excludes private attachments and existing APK downloads, which need separate preservation.

Do not restore a production database by blindly replacing collections. Stop writes or arrange a maintenance window, snapshot the current state, compare changes since the backup, restore selected records with type preservation, and validate relationships and application access. Authentication accounts and hosting attachment files require their own recovery procedure; a Firestore archive alone does not contain their content.

## Known verification limits

The working requirement register is `BUILD61_UPGRADE_STATUS.md`. A passed isolated GPS test is not a physical-phone/OEM battery test. A local mock mail receipt is not live SMTP delivery. The portal, rules and backend were deployed on 15 December 2026. Consult the publication receipt for the final APK distribution state.

## Requirement precedence

The supplementary approval-first specification controls the financial workflow: negative-leave decisions are recorded in units before locking; money preview follows the attendance lock. The earlier request for a pre-lock monetary preview conflicts with this ordering and is not silently treated as satisfied.
