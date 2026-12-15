# Build 61 upgrade verification register

Updated 15 December 2026 (IST). This register distinguishes implementation, observed tests and remaining acceptance limits.

## Release boundary

Portal, MilesWeb backend and Firestore rules are deployed as **1.1.45+61**. The Android ARM release is signed with the existing installed-app certificate: 155,912,037 bytes, SHA-256 `56aedef15f78dfd87b747321a71e37f3769aa2ae7aacddbf364797fe06effb00`. Update-center publication is the final step and must be supported by `outputs/deploy/build61-publication.json`.

Private backup: `backup-2026-12-15T01-06-23-632Z`, 2,048 Firestore records, 17 authentication accounts. Additive migration applied 1,329 changes with zero active identity conflicts. All original records and protected salary/location/identity values were verified afterwards. No real payroll was finalized for testing.

## Observed verification

- 58 Flutter tests and 34 backend tests passed, including approval gates, immutable payroll, carry/waiver/negative-leave settlement, imports, review queues and overlap handling.
- 18 Firestore security tests passed; production rules compiled and published. Dart analysis has zero errors, seven existing warnings and style notices.
- Three Android instrumentation tests passed: real bundled OCR, encrypted queue and location lifecycle. The three supplied photos matched 4/4, 8/8 and 3/3 identifier/counter checks using generic extraction.
- Twelve production checks passed: authenticated sign-in, session continuity, second-device denial, revoked/unbound token denial, attendance location reconciliation, three failures producing one transport-accepted support mail, recovery reset, checkout scope, direct password reset and administrator sign-out/recovery.
- Isolated browsers verified admin/employee access separation, web enable/revoke, calendar navigation, dark mode, machine details, employee finalized deduction download and administrator payroll-query response.
- Finalized deduction PDF was rendered and visually checked. Synthetic October payroll is 27,000 for full attendance and 23,000 for eight leave days with four paid/four unpaid.
- Firestore backup hash/count and authentication archive verified. Thirty-six representative typed records restored in a dedicated local emulator. Production relational reporting initialized all 42 expected streams without an error and made its daily backup.
- Live portal loaded in an existing administrator session and displayed the new Machines/Attendance approval navigation. Existing archived machine/service records remain archived; zero active rows is consistent with the pre-upgrade backup.

## Primary specification register

| Section | Scope | Current state / remaining verification |
|---|---|---|
| 1 | Extend the existing ecosystem | Portal, backend and rules deployed as 1.1.45+61; signed APK staging and update-center publication are the final release step. |
| 2 | Public website 404 | Root entry restored and recovery guard deployed. Root/www checks passed; original deletion cause remains unproven. |
| 3 | Corporate alerts and notification categories | Branded PHP templates, signed delivery, retries, acknowledgement/resolution and history deployed. Live three-failure support mail accepted by transport; Inbox placement and all-category rendering are not certified. |
| 4 | Username display | Username snapshots and archived-name recovery backfilled additively. Original IDs remain intact. New workflow, audit and statement screens use username. |
| 5 | Per-employee web permission | Default-off employee web access, independent web/native sessions and audited admin enable/revoke deployed. Isolated browser enable/revoke and production native upgrade continuity checks passed. |
| 6 | Timing, late arrivals and leave approval | Versioned IST policy, separate grace periods, exemptions, monthly/carry groups, waivers, reversals and approval UI deployed. Carry, half-day and overlapping-leave gates passed backend regression. |
| 7 | Negative leave/payroll decisions | Explicit negative-leave decisions and immutable settlement ledger deployed. Waiver/LOP settlement and next-month non-duplication cases passed. |
| 8 | Central machine master | Master, lifecycle and contract UI deployed. Migration found zero active identity conflicts. Two pre-existing machine records remain in Trash; no machine was deleted by this upgrade. |
| 9 | Automatic machine integration | Service/installation/customer indexing and CSV/XLSX machine imports deployed. Import retry, raw columns, missing serials and contract normalization passed backend tests; high-volume browser acceptance remains open. |
| 10 | Counter camera/OCR | Camera/gallery, multi-photo, crop/rotate, bundled offline Android OCR, web OCR, aliases and layout parsing implemented. Actual reference-photo extraction verified. |
| 11 | Provisional machines | Unknown/incomplete records accepted and queued; integration tests passed. |
| 12 | Incomplete-data review | Master and counter review queues, reminders, assignment and decision history deployed. Counter verification completes its queue and cannot be bypassed by editing queue status; integration passed. |
| 13 | Counter usage analytics | Usage views, filters and exports deployed. Domain aggregation tested; all combinations and large-dataset browser acceptance are not certified. |
| 14 | Counter anomalies/reset | Duplicate image/reading, identity mismatch, lower/high counters, explicit reset epochs and reassignment implemented; core integration tests passed, full UI regression pending. |
| 15 | Lifecycle history | Immutable counter/timeline entries, service parts and administrative event UI implemented; all report attachment links require final review. |
| 16 | Machine dashboard and exports | Search, brand/contract/review filters, SQL pagination, charts and CSV/XLSX/PDF implemented; large-dataset/responsive verification pending. |
| 17 | Customer 360 | Linked serial-sorted machines and calls implemented; complete document/report navigation and import regression pending. |
| 18 | Relational database | SQLite schema with FKs, identity indexes, transactional projection, typed source revisions, reporting and private backups implemented and tested locally. Fresh private backup contains 2,048 Firestore records and 17 authentication accounts. Earlier type-preserving rehearsal restored 36 representative records. Production SQL is ready across 42 streams with daily backup enabled. Full disaster recovery remains unexercised. |
| 19 | Location integrity | Fresh provider recovery, server acknowledgement and race prevention deployed. Native GPS/three-failure/recovery/checkout tests passed; live synthetic timeout, mail and checkout-policy checks passed. |
| 20 | APK/offline queue | Encrypted queues retain captured events until acknowledgement. Device queue test and live same-installation upgrade continuity passed. ARM release built and signer matched; final public APK hash/publication is recorded separately. |
| 21 | Security | Authenticated APIs, ownership checks, private attachments and financial write gates deployed. 18 rules tests and production unauthorized/unbound/second-device checks passed. |
| 22 | Zero additional cost | Existing MilesWeb, Firebase Spark, on-device OCR and SQLite retained; no paid API or billing upgrade. |
| 23 | Verification | 58 Flutter, 34 backend, 18 rules and three native instrumentation tests passed; 12 live deployment checks passed. Synthetic payroll only. Remaining acceptance limits are listed below. |
| 24 | Backup/deploy sequence | Rollback archives and fresh database/auth backup preserved. 1,329 additive changes applied. Post-check found all 2,048 original records and protected source values unchanged. Portal/backend/rules cutover passed readiness checks. |
| 25 | Deliverables | Source, operations guide, signed release artifact and verification register saved. GitHub backup is configured. APK publication receipt and final release report are updated after final distribution. |

## Supplementary attendance/payroll register

| Section | Scope | Current state / remaining verification |
|---|---|---|
| 1 | Integrated precedence | Approval-first workflow implemented across existing payroll and attendance modules. |
| 2 | Versioned timing/grace | Effective policy revisions, independent arrival/departure grace, weekly offs and dated exemptions implemented. |
| 3 | Employee timing visibility | Official schedule, current policy and monthly count/remaining threshold implemented; mobile review pending. |
| 4 | Immediate violation notice | Separate late/early records and in-app/push/email jobs implemented; actual-device push and mail verification pending. |
| 5 | Monthly approval dashboard | Per-employee monthly dashboard and consolidated day-1-to-5 reminders implemented; department filter and multi-employee approval controls added. Bulk per-employee approval regression passed; department filter and calendar navigation browser checks passed. |
| 6 | Interactive attendance calendar | Day status, original timestamps/location and administrative review implemented; regularization/supporting-document links require final UI review. |
| 7 | Attendance decisions and bulk | Individual/bulk date review, exemptions, clarification and legacy audited punch correction supported; bulk employee-month approval UI and authenticated API added; independent transaction/stale-record gate regression passed. |
| 8 | Late grouping/reversal | Monthly/carry grouping, date uniqueness, explicit review and immutable reversal implemented; carry and waiver regression tests passed. |
| 9 | Mandatory approval gate | Salary preview/finalization require locked attendance; API and client-write rejection tests passed. |
| 10 | Snapshot/reopening | Immutable approval revisions, source-change detection and pre-finalization reopening implemented; stale salary preview hashes also blocked. |
| 11 | Own deduction statements | Finalized-only own records, detailed reasons/dates/rates/references and per-deduction queries implemented; finalized deduction PDF downloaded through employee UI and visually checked; gross, net and leave balances match ledger. |
| 12 | Dynamic example amounts | Dynamic payroll engine used; no illustrative salary hardcoded in application logic. |
| 13 | Consistent calculation | Calendar/working/fixed divisors, approved LOP, credits/debits and ledger-backed payslips implemented; half-day, overlap, month-end joining and settlement regression cases passed. Synthetic October salaries were 27000 and 23000 for four unpaid days. |
| 14 | Finalize versus paid | Finalization and payment recording remain separate; server-side immutable ledger and confirmation gate implemented. |
| 15 | Payslip integration | Branding, watermark, username, designation, LOP, payroll reference and final totals implemented; final PDF rendering and allowed download window need regression. |
| 16 | Payroll clarification | Own queries, private PDF/image attachments, statuses, responses and notifications implemented; employee query submission and admin response verified in isolated browser sessions; final employee response-reading browser step remains open. |
| 17 | Database/audit | Policy/snapshot/decision/reversal/settlement/financial/query audit structures implemented; additive migration and protected-value verification passed; SQL projection ready. Full host/attachment disaster recovery remains open. |
| 18 | Role/security enforcement | Backend and rules protect approval/finalization and employee scopes; final expanded suite pending. |
| 19 | Mandatory test matrix | Existing suites passed at recorded checkpoints; additional boundary/carry/native/browser cases are actively being completed. |
| 20 | Complete integrated delivery | Not yet certified complete or deployed. All remaining items above must be resolved or explicitly reported before a final release claim. |

## Additional verified work in this continuation

- Backend suites passed after half-day combination, carry waiver, independent bulk approval, and new notification job changes.
- Offline Dart OCR now matches skewed label baselines and avoids borrowing unrelated numbers; three targeted parser tests passed.
- Website health recovery, missing-punch reminders, service escalations, overdue counter reminders and held-leave notification support are in source. Scheduler integration coverage still needs completion.
- Database rules now route machine identity/counter changes and employee web/exemption settings through audited APIs while preserving assignment and recoverable Trash operations; expanded security rerun required.
- Release APK and standalone QA web builds are running. No build 61 publication or APK update record has been written.

## Explicit precedence and unresolved acceptance register

1. The supplementary approval-first requirement takes precedence over the earlier request for a salary estimate before negative-leave approval. Negative-leave decisions use units before the attendance lock; monetary salary preview is available only after the lock. This ordering is intentional and is not a claim that both incompatible orders are implemented.
2. Firestore remains the authoritative transaction store. SQLite is a normalized relational reporting projection with transactions, foreign keys and backups. A full replacement of Firestore with SQL has not been performed.
3. Physical-handset GPS, OEM battery restrictions, real push display and SMTP Inbox placement cannot be certified by emulator/server acceptance tests. Android must display its required foreground location notice while actively tracking; it stops after checkout unless the valid pre-enabled exception applies.
4. Browser acceptance for every export/filter combination, maximum-size imports, the complete attachment/query round-trip and all mail categories remains open. Automated coverage is not a claim that every possible UI path was exercised.
5. The public entry recovery guard repairs a missing WordPress index; the original external cause of repeated index deletion remains unknown.
6. Recovery rehearsal covered representative Firestore types and archive integrity, not a full production disaster recovery with attachment/authentication restoration.
7. No additional paid API, paid Firebase plan or transcription service was enabled. The independent admin phone application is outside this FSM APK.
