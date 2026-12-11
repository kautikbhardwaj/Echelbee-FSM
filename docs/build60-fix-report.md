# Build 60 implementation and deployment report

Completed 2026-12-11 (Asia/Kolkata). Version 1.1.44+60.

## Release status

Build 60 is deployed at https://echelbee.in/fsm-portal/ and published in the app update centre as the single latest Android release. Direct APK: https://echelbee.in/fsm-portal/app-updates/EchElBeeFSM_build_60.apk. Release notes remain empty as requested.

The backend runs on the existing MilesWeb Node.js hosting. Firebase remains on Spark; no additional subscription, Firebase billing upgrade, Functions deployment, Cloud Tasks or Secret Manager was enabled. Existing hosting capacity and Firebase free quotas remain service limits.

The signed APK was downloaded from the public URL and verified against its local size and SHA-256. The portal, Firestore rules/indexes, support-mail PHP endpoint and eight backend event streams are live. Production rules and indexes were backed up privately before rollout; a recoverable portal backup is outside public_html.

## Issues and local corrections

| Request | Cause and correction | Evidence or limit |
| --- | --- | --- |
| 1 | Registration schema differences rejected device sessions. The backend endpoint validates 64-character identifiers and issues a token bound to its server session. Permission denial never grants cached access. | Auth emulator |
| 2 | An app version change was treated as device ownership. Ownership now requires an installation proof or matching legacy installation during migration. | Upgrade and second-device cases |
| 3 | Old fallback IDs could contain 128 hex characters. Secure storage normalizes them and the migration matches the legacy format. New IDs use 64 lowercase hex characters. | Legacy migration case |
| 4 | Startup replaced sessions and disconnected queued events. Matching installations retain their session across upgrades. Cold sign-in requires connectivity. Offline restoration requires a matching cached session and token within the bounded lease. | Auth emulator, physical update pending |
| 5 | Sign-out controls depended on an active-session summary. The employee list and details now offer Sign out from all devices even without an active-session summary. | Source and web build |
| 6 | Deleting a database row did not revoke Firebase refresh tokens. The admin endpoint checks admin authority, revokes database access, records a revocation boundary, revokes refresh tokens and audits the operation. Employee rules require a matching session token. | Revocation and old-token cases |
| 7 | GPS time differs from attendance server time. Punch records retain exact GPS time/coordinates. Server reconciliation and the encrypted outbox produce distinct check-in/check-out history events. | Punch rules and reconciliation cases |
| 8 | A broad holiday query could fail rules before tracking became ready. Queries now request active holidays explicitly. First-upload history reads are restricted to the employee's own deterministic IDs. | Query and first-upload cases |
| 9 | Tracking waits for session, attendance, leave, holiday and exception state. Ordinary tracking begins at check-in and ends at checkout. | Policy/rules coverage, phone pending |
| 10 | Expired exceptions could prevent a later valid activation. Rules and native wall/monotonic clocks enforce expiry, expired records may be replaced, and exception work dates are retained across midnight. | Expiry/revoke cases, overnight phone check pending |
| 11 | History and latest-location writes could race. IDs are stable, history is immutable, latest timestamps advance monotonically, and records retain employee/session/date/source/accuracy/capture/sync data. | Ordering/session cases |
| 12 | The employee calendar already loads dated punches and location history. Its missing-session sign-out control is now visible. Date and range filters remain available. | Source, populated live UI pending |
| 13 | The encrypted queue drained only while tracking was alive. WorkManager now uploads existing fixes with a network constraint after tracking stops. AES-GCM uses Android Keystore. Attendance cache stays app-private and Android backup is disabled. | Android build, physical offline/reboot pending |
| 14 | Manual timeout accounting depended on an open admin browser. MilesWeb durable jobs finalize exact request IDs after the browser closes. Late or superseded responses cannot fulfill another request. | Timeout/repeated execution/checkout cases |
| 15 | A null response cannot establish disabled GPS or data. Silent timeouts store those signals as unknown. Only device-reported signals identify an off setting. | Timeout case |
| 16 | App and rules capped failures differently, potentially blocking later fetches. The protocol uses a consistent bound of 10. Server state aggregates attempts idempotently per employee/signal and resets on a later valid fix. | Counter/recovery cases |
| 17 | Daily email IDs suppressed later incidents. IDs now distinguish failure sequences. The server creates one incident at threshold and preserves attempt timestamps. | Duplicate trigger/incident cases |
| 18 | Cellular settings and generic failures were conflated. Android reports the actual cellular setting when available. Confirmed cellular recovery is separate from GPS and Wi-Fi connectivity. | Recovery case, real cellular switch pending |
| 19 | Native mail treated HTTP 200 as success without checking the body. Callers now require explicit acceptance. Retryable server tasks use a signed webhook. PHP serializes duplicate sends with a database advisory lock. | Stubbed acceptance/failure/retry and PHP parsing, actual SMTP pending |
| 20 | Profile/session mismatches blocked attendance. Null exit dates and deleted profiles are handled safely. Online punches use server time, validate the India business date and prevent duplicate slots. | Online/revoked-token cases |
| 21 | Employee rows include ID, today's punches and latest location time. Those fields remain available with the added sign-out control. | Source review, live UI pending |
| 22 | Standard-day corrections removed originals before replacement in separate transactions. Both originals are now archived and both replacements/audit written atomically. Offline times have a separate audited approval. | Atomic replacement and offline approval cases |
| 23 | Online attendance used phone time for payroll. Online event time is server-authoritative. Offline times require admin review before processing. Settings now expose IST start/weekday close/Saturday cutoff, defaulting to 09:30/17:45/14:30. | Rules and schedule coverage |
| 24 | Rules allowed processed payroll to be overwritten. Draft reconciliation refreshes inputs, approval compares current punch versions transactionally, and processed/paid amounts are protected. | Payroll immutability cases |


## Backend adaptation and additional deployment fixes

- Replaced the three Firebase Functions client calls with authenticated HTTPS calls to the MilesWeb backend: claimEmployeeDevice, endEmployeeDevices and adminSetEmployeePassword. Firebase verifies ID tokens and the server checks current profile roles.
- Moved session proof handling, request timeouts, failure aggregation, attendance location reconciliation and email retries to MilesWeb. Durable jobs and checkpoints remain server-private in Firestore and survive process restarts.
- Kept the runtime service-account key and HMAC configuration outside the public web root and outside the APK/web archives. Runtime roles are datastore.user and firebaseauth.admin; no Owner/Editor grant was added.
- Corrected the hosting panel's proxy/working-directory coupling. Automatic startup uses an absolute server path and the fsm-api proxy.
- Removed two invalid single-field entries from the composite-index file. Firestore manages those single-field indexes automatically. The remaining index deployment completed successfully.
- Corrected the static portal version manifest from build 58 to build 60.
- Fixed a live mail acceptance bug: WordPress/theme output was adding HTML around a successful JSON result. An API response buffer now excludes bootstrap/shutdown output; production tests confirmed the server records explicit acceptance after the third failure. The endpoint also passed the hosting PHP syntax check.
- Replaced the unpublished Functions-based local candidate with the deployed MilesWeb build. The earlier candidate is retained in a clearly marked private workspace archive for recovery.

## Passwords, sessions and web access

No authentication PIN setup/login/reset flow is present. Passwords are managed through Firebase Auth. The remaining postal-address import alias pin means postal code.

Employee web access is restricted by the UI. Employee data additionally requires a server-issued session claim and a matching live session. The declared Android platform and installation proof are validated; hardware attestation has not been added. Admin users retain web access. The live Employees view visibly includes Sign out from all devices for each employee, including employees without an active session summary. The admin overview now loads its HRM, field-work and sales sections without the previous permission error.

## Verification

- All 48 Flutter tests passed after the backend client adaptation.
- All 15 Firestore allow/deny regression cases passed against the demo emulator; production rules and indexes then deployed successfully.
- All seven MilesWeb backend integration tests passed, including authenticated HTTP routes, durable restart recovery, session migration, timeout accounting, signal recovery, retry acceptance and punch reconciliation.
- Five native Kotlin policy checks passed earlier for the unchanged Build 60 native policy source. Physical Android testing remains separate.
- Targeted Dart analysis found zero errors and 67 existing warning/info findings.
- Both Android and web release builds compiled. The APK signature matches Build 59 using the existing machine's debug signing configuration. A production signing-key migration is a separate compatibility task.
- The live backend health endpoint reports build 60 and all eight streams ready.
- Twelve production checks passed using a disposable synthetic employee: unauthenticated rejection; password/device sign-in; update continuity; second-installation rejection; bound/unbound token permissions; employee rejection from admin operations; check-in and location reconciliation; three silent requests and one email incident; checkout location/recovery; no monitoring/count after checkout; direct admin password reset; forced sign-out and subsequent password login.
- Synthetic coordinates were used only under that named test employee. These were not real GPS measurements. Test account and test records were removed afterwards; real employee punches and locations were not changed.
- A final queue check found no recent pending or failed support emails needing recovery. Mail-server acceptance is confirmed; recipient Inbox receipt has not been independently checked.

## Release identity

- Package: in.echelbee.fsm
- Version: 1.1.44; code: 60
- APK bytes: 148823602
- APK SHA-256: effe1960bda7659c4c12d2aa65ef40922417d991717c1853c556df0c7eaf3db6
- App-update record: appReleases/android, enabled, build 60, empty releaseNotes
- Web ZIP SHA-256: 0809d28a7810686d45db0191c55fc4411f17933a54973c2a0e98b78f48f5ee6d

## Remaining physical-device acceptance

Real Android checks remain for GPS/provider availability, permission dialogs, screen-off execution, update over the installed app, notification removal after checkout, offline reconnect, reboot, WorkManager delivery and overnight exception expiry. Automated backend checks do not establish those outcomes. Android-required tracking notices remain during actual collection; the upload worker does not start a GPS provider.

Offline event times cannot be independently established while disconnected. Offline attendance requires administrator review before payroll; location events use the Android Keystore-backed encrypted outbox. Events from a different or unprovable session are quarantined rather than replayed under another identity.

Firebase Spark quotas and the included hosting resources still apply. The deployment adds no paid capacity and cannot promise unlimited scale or uptime. This workspace has no Git metadata, so no baseline Git diff/history was available.

## Artifacts and operations

- [APK](../outputs/android-release/EchElBeeFSM_build_60.apk)
- [Android release manifest](../outputs/android-release/android-release-60.json)
- [Web bundle](../outputs/web-release/EchElBeeFSM_web_build_60.zip)
- [Live verification results](../outputs/deploy/build60-live-verification.json)
- [Publication verification](../outputs/deploy/build60-publication.json)
- [MilesWeb backend operations](../milesweb-backend/README.md)
