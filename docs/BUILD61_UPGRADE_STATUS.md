# Build 61 upgrade — working status

Updated 14 December 2026 (IST). This is a working verification register, not a deployment certificate.

## Release boundary

Production portal/backend/APK remain build 60 until the coordinated cutover is verified. Local candidate is 1.1.45+61. The public WordPress front controller has been restored and the root and www addresses currently return 200 through the canonical root. Firebase Cloud Messaging API and the existing runtime service account's messaging role have been configured. No paid plan has been enabled.

A private Firestore backup contains 1,985 documents. The additive migration dry run identifies 1,267 field/default additions and zero normalized machine identity conflicts. The migration has **not** been applied. Hosting source files have a private rollback archive. Credentials, employee data, precise location records, original counter photos and QA evidence are excluded from Git.

## Evidence already obtained

- 51 Flutter tests passed, including finalized-ledger payslip consistency; rerun after the final source changes.
- 18 Firestore emulator security tests passed, including locked attendance, native/web session isolation, draft payroll privacy and tracking-window enforcement; rerun after final rule changes.
- Backend tests exercise session continuity, three failed fetches, accurate unknown signal states, recovery reset, durable task retry, immutable approved payroll, organization/machine identity, counter resets and relational constraints.
- Android emulator tests passed for bundled ML Kit recognition and encrypted per-user counter queue retention.
- Actual OCR output from the three supplied camera images was compared against their expected identifiers and counters: 4/4, 8/8 and 3/3 checks match. The comparison uses generic parsing and geometric row matching, not hardcoded machine values.
- Browser: synthetic administrator sign-in and machine directory/detail pages load. A duplicate Hero tag found during navigation has been fixed in source; browser retest is pending.
- Android instrumentation: all three tests now pass. Actual bundled OCR, encrypted per-user queue, fresh GPS server acknowledgement, required foreground notice, three GPS-off attempts, support incident/mail receiver acceptance, successful recovery reset, and checkout stopping new captures/removing the notice were verified. Already captured offline records may still upload after checkout. This emulator result does not certify physical handset battery restrictions or real SMTP inbox delivery.

## Primary specification register

| Section | Scope | Current state / remaining verification |
|---|---|---|
| 1 | Extend the existing ecosystem | Integrated source candidate; final regression and coordinated deployment pending. |
| 2 | Public website 404 | Restored live; root/www HTTP checks passed. Missing-entry recovery guard added to backend, awaiting deployment. |
| 3 | Corporate alerts and notification categories | Branded PHP templates, HMAC delivery, retry history, acknowledgement/resolution and delivery UI implemented. Real SMTP acceptance/inbox and category coverage require final verification. |
| 4 | Username display | New workflows/audits/payslips use username. Additive historical backfill prepared; remaining legacy UI/export review pending. |
| 5 | Per-employee web permission | API, separate web session, native continuity, UI and rule tests implemented; browser enable/revoke regression pending. |
| 6 | Timing, late arrivals and leave approval | Versioned policy, independent grace, exemption, monthly/carry counting, review/reversal and approval UI implemented. Carry and boundary regression additions require execution. |
| 7 | Negative leave/payroll decisions | Explicit decisions, preview hash, locked-snapshot finalization and later-period leave settlement ledger implemented; new settlement cases require verification. |
| 8 | Central machine master | Brand, identity, technical/customer/commercial fields, lifecycle and contract UI implemented; production import/backfill validation pending. |
| 9 | Automatic machine integration | Shared service/installation/customer indexing and manual registration implemented; old and new report flows and large imports need final regression. |
| 10 | Counter camera/OCR | Camera/gallery, multi-photo, crop/rotate, bundled offline Android OCR, web OCR, aliases and layout parsing implemented. Actual reference-photo extraction verified. |
| 11 | Provisional machines | Unknown brand/serial-only/incomplete records accepted and queued for review; integration tests passed. |
| 12 | Incomplete-data review | Dashboard banner, queue, assignment and decision history implemented; reminder/closure workflow verification pending. |
| 13 | Counter usage analytics | Day/week/month/year/customer/brand/model/engineer views and exports implemented; dataset and browser boundary verification pending. |
| 14 | Counter anomalies/reset | Duplicate image/reading, identity mismatch, lower/high counters, explicit reset epochs and reassignment implemented; core integration tests passed, full UI regression pending. |
| 15 | Lifecycle history | Immutable counter/timeline entries, service parts and administrative event UI implemented; all report attachment links require final review. |
| 16 | Machine dashboard and exports | Search, brand/contract/review filters, SQL pagination, charts and CSV/XLSX/PDF implemented; large-dataset/responsive verification pending. |
| 17 | Customer 360 | Linked serial-sorted machines and calls implemented; complete document/report navigation and import regression pending. |
| 18 | Relational database | SQLite schema with FKs, identity indexes, transactional projection, typed source revisions, reporting and private backups implemented and tested locally. Private backup hash/count verified; 40 representative records restored/read back in a local emulator. Production SQL bootstrap and a complete recovery rehearsal remain pending. |
| 19 | Location integrity | Fresh provider attempts and acknowledged-sync state implemented; duplicate native save race fixed. Full device lifecycle test remains in progress. |
| 20 | APK/offline queue | Encrypted Android counter queue and existing location outbox retained until server acknowledgement. Queue device test passed; release APK and update/session test pending. |
| 21 | Security | Authenticated APIs, ownership/session checks, private MIME-checked attachments, rate limits and locked financial writes implemented; final security regression pending. |
| 22 | Zero additional cost | Existing MilesWeb, Firebase Spark, on-device OCR and SQLite retained; no paid API or billing upgrade. |
| 23 | Verification | Automated suites and isolated browser/device testing in progress; no real payroll records used for tests. |
| 24 | Backup/deploy sequence | Rollback tag, private Firestore backup, hosting archive and additive dry run prepared. Migration, full release build, cutover and post-deploy verification pending. |
| 25 | Deliverables | Source and this status register saved and automatically backed up to GitHub. Final architecture/operations documents, signed release artifacts and deployment report remain pending. |

## Supplementary attendance/payroll register

| Section | Scope | Current state / remaining verification |
|---|---|---|
| 1 | Integrated precedence | Approval-first workflow implemented across existing payroll and attendance modules. |
| 2 | Versioned timing/grace | Effective policy revisions, independent arrival/departure grace, weekly offs and dated exemptions implemented. |
| 3 | Employee timing visibility | Official schedule, current policy and monthly count/remaining threshold implemented; mobile review pending. |
| 4 | Immediate violation notice | Separate late/early records and in-app/push/email jobs implemented; actual-device push and mail verification pending. |
| 5 | Monthly approval dashboard | Per-employee monthly dashboard and consolidated day-1-to-5 reminders implemented; department filter and multi-employee approval controls added. Bulk approval regression passed; browser consolidation verification pending. |
| 6 | Interactive attendance calendar | Day status, original timestamps/location and administrative review implemented; regularization/supporting-document links require final UI review. |
| 7 | Attendance decisions and bulk | Individual/bulk date review, exemptions, clarification and legacy audited punch correction supported; bulk employee-month approval UI and authenticated API added; independent transaction/stale-record gate regression passed. |
| 8 | Late grouping/reversal | Monthly/carry grouping, date uniqueness, explicit review and immutable reversal implemented; new carry regression tests added. |
| 9 | Mandatory approval gate | Salary preview/finalization require locked attendance; API and client-write rejection tests passed. |
| 10 | Snapshot/reopening | Immutable approval revisions, source-change detection and pre-finalization reopening implemented; stale salary preview hashes also blocked. |
| 11 | Own deduction statements | Finalized-only own records, detailed reasons/dates/rates/references and per-deduction queries implemented; standalone finalized deduction PDF download added; visual export verification pending. |
| 12 | Dynamic example amounts | Dynamic payroll engine used; no illustrative salary hardcoded in application logic. |
| 13 | Consistent calculation | Calendar/working/fixed divisors, approved LOP, credits/debits and ledger-backed payslips implemented; all fractional/settlement edge cases require final tests. |
| 14 | Finalize versus paid | Finalization and payment recording remain separate; server-side immutable ledger and confirmation gate implemented. |
| 15 | Payslip integration | Branding, watermark, username, designation, LOP, payroll reference and final totals implemented; final PDF rendering and allowed download window need regression. |
| 16 | Payroll clarification | Own queries, private PDF/image attachments, statuses, responses and notifications implemented; full admin/employee browser round-trip pending. |
| 17 | Database/audit | Policy/snapshot/decision/reversal/settlement/financial/query audit structures implemented; migration and relational restore validation pending. |
| 18 | Role/security enforcement | Backend and rules protect approval/finalization and employee scopes; final expanded suite pending. |
| 19 | Mandatory test matrix | Existing suites passed at recorded checkpoints; additional boundary/carry/native/browser cases are actively being completed. |
| 20 | Complete integrated delivery | Not yet certified complete or deployed. All remaining items above must be resolved or explicitly reported before a final release claim. |

## Additional verified work in this continuation

- Backend suites passed after half-day combination, carry waiver, independent bulk approval, and new notification job changes.
- Offline Dart OCR now matches skewed label baselines and avoids borrowing unrelated numbers; three targeted parser tests passed.
- Website health recovery, missing-punch reminders, service escalations, overdue counter reminders and held-leave notification support are in source. Scheduler integration coverage still needs completion.
- Database rules now route machine identity/counter changes and employee web/exemption settings through audited APIs while preserving assignment and recoverable Trash operations; expanded security rerun required.
- Release APK and standalone QA web builds are running. No build 61 publication or APK update record has been written.
