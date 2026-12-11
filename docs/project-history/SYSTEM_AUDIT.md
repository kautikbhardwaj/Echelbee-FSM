# Ech El Bee FSM — Existing System Audit

> **Post-audit update (2026-11-15):** The user approved implementation and the in-place Firebase migration. The existing `echelbee` Firestore profile is now `admin`; its Firebase Auth identity and UID were preserved. Transitional rules were published for the migration, followed by the final Admin/Employee rules. The final rules are published with explicit collection matches and no catch-all wildcard. The Android trial and release APK are built; Firebase remains on Spark, so Cloud Functions are not deployed.

**Audit date:** 15 November 2026  
**Scope:** Read-only review of the checked-in project files, local SQLite preview database, Firebase configuration and rules, and the latest Master Application Enhancement Prompt. No application code, live records, roles, rules, or database structures were changed in this audit.

## Executive summary

There are two separate runnable prototypes in the project folder:

1. **Android trial:** Flutter/Dart app connected directly to Firebase Authentication and Cloud Firestore in project `ech-el-bee-fsm`. This is the phone app the user has been using.
2. **Local web preview:** Python standard-library server, HTML/JavaScript UI, and a standalone SQLite file. It is not connected to the Android app or Firebase.

The architecture and database design Markdown documents describe a larger proposed PostgreSQL/NestJS system. There is no PostgreSQL database or NestJS backend in the current source tree. The SQLite preview database has 14 tables, no user, employee, attendance, leave, customer, call, salary, or payroll rows, and six configuration settings. It has no versioned migration files or SQLite `user_version` migration history.

At the last confirmed Firebase setup, there was one Authentication account and one matching active Firestore profile: username `echelbee`, role `super_admin`, using the support mailbox. There was no separate standard `admin` account in that confirmed state. No password, PIN, token, or other login secret is included in this report.

The latest prompt requires only `admin` and `employee` roles and says to transfer all Super Admin authority to Admin. Applying it would change the current root profile’s role and alter published Firestore authorization. The prompt itself requires review before coding or database changes, so that migration has not been applied.

## 1. Existing project architecture

| Component | Current implementation | Data source |
|---|---|---|
| Android employee/admin trial | Flutter/Dart; Android native shell; Firebase client SDKs | Firebase Authentication and Firestore |
| Local admin preview | Python standard-library HTTP server; HTML/CSS/JavaScript | Local SQLite at `outputs/EchElBeeFSM/data/fsm.sqlite3` |
| Proposed production architecture | Architecture/API/database design documents | PostgreSQL/NestJS are recommendations in documents, not running code |

The Android app has no application-owned REST API. It performs authentication and Firestore reads/writes from the client. The Python preview has JSON endpoints under `/api/*`, but those endpoints and its SQLite records do not serve the Android app. Do not treat those databases as synchronized or interchangeable.

The original `MASTER_PROJECT_PROMPT.md` is not present in this source tree. The 43-section requirements are represented in `PROJECT_ARCHITECTURE.md` and `BUSINESS_RULES.md`; those documents can be used for this audit, but the original file would be needed for line-by-line source traceability.

## 2. Technology stack

- **Android:** Flutter/Dart, Firebase Core/Auth/Cloud Firestore, `geolocator`, `local_auth`, and `flutter_secure_storage`; Android build uses Gradle Kotlin DSL.
- **Local preview:** Python standard library, SQLite, and browser-side JavaScript/HTML/CSS.
- **Firebase plan:** Spark/free plan, based on the current handoff notes. No paid backend or Cloud Function is deployed.
- **Existing document stack proposal:** NestJS, PostgreSQL, web admin portal, Android/iOS clients. This is design material, not an implementation found in the code tree.
- **Tests:** A Flutter widget-test scaffold exists. No integration, authorization, payroll, attendance, location, call-log, or migration test suite was found. Tests were not run during this read-only audit.

## 3. Existing database structures and records

### Live Android/Firebase data model

Firestore is schema-flexible; the current security rules define behavior for these collections:

- `users`
- `attendance`
- `leaveRequests`
- `serviceCalls`
- `salaryRecords`

The Android client writes check-in/out events, leave requests, and reads assigned service calls and user profiles. The current app does not implement the complete set of logical entities in the enhancement prompt. The last verified live setup had the Super Admin profile; other live collection contents were not re-read during this code audit.

There is no Firestore migration framework or SQL schema migration history in this source tree. New Firestore fields/collections would need additive, versioned rollout documentation and coordinated security-rule updates.

### Local preview/SQLite

The SQLite schema is created inline in `outputs/EchElBeeFSM/server.py` using `CREATE TABLE IF NOT EXISTS`; there is no separate migration directory or schema version. Tables are:

`aliases`, `attendance`, `audit`, `call_history`, `calls`, `customers`, `employees`, `leave_ledger`, `leave_requests`, `payroll`, `salaries`, `sessions`, `settings`, and `users`.

The inspected database has zero rows in all business/account tables and six rows in `settings`. SQLite `user_version` is 0. No records should be deleted or copied as part of this enhancement.

The local preview already has basic employee/customer/service-call/attendance/leave/salary/payroll-preview/settings/audit workflows. Those are useful reference behavior, but they are not current Firebase data or Android features.

## 4. Accounts and role model

### Last confirmed live Firebase account

- Username: `echelbee` (the app normalizes usernames to lowercase).
- Firebase sign-in identity: the support mailbox.
- Firestore profile: active, role `super_admin`.
- Separate standard `admin` account: none in the last confirmed Firebase state.
- SQLite preview accounts: none; the local preview awaits its own first-use setup.

The enhancement prompt calls for an existing newly created Admin account to be retained. The account currently known in Firebase is instead the earlier user-requested Super Admin. The lowest-risk interpretation is to retain this same Firebase UID and authentication identity, convert its Firestore role to `admin`, and not create a duplicate account. This is a proposed migration only, not performed.

### Current Android role behavior

The app recognizes `employee`, `admin`, and `super_admin`:

- Both `admin` and `super_admin` open the current account-management page.
- The Super Admin can edit profiles and grant/remove Admin role; an Admin can activate/disable accounts and create employee accounts.
- Firestore’s `admin()` helper covers active `admin` and `super_admin` users for specified operational collections.
- A final wildcard rule currently gives the active `super_admin` unrestricted Firestore read/write access across all collections and documents.
- Employee reads are generally restricted to their own attendance/leave data and assigned service calls.

The enhancement’s two-role model would remove the `super_admin` code paths and move the current wildcard authority to the `admin` role. That means every active Admin would receive the same root data access unless the authorization model is changed. This must be explicit in the reviewed rules proposal.

## 5. Existing authentication and account flow

- Firebase Email/Password authentication is used.
- The Android sign-in form lowercases usernames and maps them to an internal email-shaped Firebase identity.
- The Super Admin username maps to the support mailbox; employee accounts do not need a real email field.
- The Admin creates employee accounts through a secondary Firebase Auth client and writes a matching Firestore profile. The UI stores username, temporary password during creation, role and basic staff fields; username/password changes are not supported in this trial.
- First sign-in asks the user to create a six-digit local PIN. The PIN is stored via secure device storage, not Firestore. Biometrics use Android’s biometric API when available. The PIN recovery path clears local PIN/biometric settings and signs the user out; password fallback directly on the PIN screen is not implemented.
- Employee self-registration is not offered, matching the user’s later account-creation instruction. Employees are told to contact an administrator for password recovery. The Super Admin reset action sends Firebase’s reset email to the support mailbox.

## 6. Current modules and implementation status

| Capability | Android/Firebase trial | Local SQLite preview | Enhancement target |
|---|---|---|---|
| Login, username normalization, PIN, biometrics | Implemented in trial | Separate local Admin login | Add password fallback, lockout/session rules and complete account lifecycle |
| Admin account management | Basic create/list/edit/status/role controls | First-use single Admin | Standardize on Admin/Employee and define how Admin accounts are provisioned |
| Employee profiles | Basic identity/contact/department/designation fields | Basic CRUD/status | Comprehensive personal/employment/tracking/salary/leave profile and safeguards |
| Dashboard | Employee dashboard with a few live cards | Admin workflow overview with dynamic data | Workforce dashboard, filters, charts, pending actions, no hardcoded metrics |
| Attendance | Employee check-in/out events with foreground location | Admin record/correction form | Schedules, exact classifications, incomplete events, correction approval, reports |
| Saturday threshold | No full-day/half-day calculation in Android | Configurable setting exists | New prompt says `>= 2:30 PM` is full day |
| Leave | Employee can submit and view own requests | Admin can approve/reject and credit leave | Per-employee/designation policy, accrual, balances, cancellation, notifications |
| Holidays | Not implemented | Not implemented in UI/schema | Annual calendar, history, employee notices |
| Salary/payroll | Not implemented in Android | Salary entry and basic preview/lock | Calendar-day calculation, revisions, adjustments, finalization, payslips/reports |
| Customer/equipment/service calls | Employee can view assigned calls | Customers, call assignment and status transitions | Full call workflow, evidence, reassignment, reports and notifications |
| Location tracking | Foreground location only when employee taps attendance | Not implemented | Working-hours background monitoring, history, compliance and alerts |
| Call-log tracking | Not implemented | Not implemented | Feasibility/policy gate required before any implementation |
| Notifications/reports/exports | Not implemented (aside from Firebase password reset) | Activity log only; no real push/email/PDF/XLSX | Central delivery, delivery states, audit, PDF/Excel outputs |
| Offline sync, backup, monitoring | Not implemented | Local SQLite persistence only | Offline queue, recovery, operational monitoring and deployment |

## 7. Gaps against the enhancement prompt

The largest missing areas are the Admin dashboard, full employee CRUD and salary/leave configuration, holiday management, complete attendance classifications and correction workflow, payroll and payslips, location tracking/history/escalation, call-log collection, centralized notifications, PDF/XLSX exports, immutable audit records, and production backup/retention/monitoring.

Current Firestore rules and screens are not a complete implementation of every feature. In particular, employee location is collected only for a user-initiated attendance event, and the current Android manifest has no background-location, call-log, notification, or foreground-service permissions. The Android app has no call-log, payroll, PDF, Excel, background-work, or push-notification dependency.

## 8. Conflicts and decisions to preserve visibly

1. **Root role:** Earlier instruction established a Super Admin root. The new prompt explicitly removes Super Admin and transfers that authority to Admin. Recommendation: convert the existing account in place to `admin`, retain its UID/auth identity, and create no duplicate. Review the resulting all-Admin authority.
2. **Saturday cutoff:** The enhancement prompt says at or after 2:30 PM, but the user has now clarified the final rule: punch-out strictly after 2:30 PM qualifies as full day; exactly 2:30 PM does not. Keep this classification backend-only and do not show the threshold to employees. This latest clarification controls.
3. **Workday:** The user has clarified Monday–Friday standard timing is 9:00 AM–6:00 PM. Saturday follows its separate cutoff rule; Sunday remains the weekly off specified by the enhancement prompt. Use Asia/Kolkata for business-time interpretation.
4. **Payroll divisor:** Earlier architecture leaves divisor choice unresolved; the new prompt finalizes actual calendar days. This becomes the new payroll rule, including 28/29-day February.
5. **Tracking interval:** Earlier design describes a 10-minute default; the new prompt requests 7 minutes. Android can delay or throttle background execution, so this is a target rather than a guaranteed cadence.
6. **Role set:** Earlier business rules include Super Admin, Admin, HR/Payroll Admin and Field Employee; the new prompt says only Admin and Employee. The newer prompt supersedes those role distinctions if approved.
7. **Source of truth:** Firebase Android and local SQLite are separate. Recommendation: keep Firebase as the active phone-app backend, leave SQLite as a standalone preview, and do not merge data. PostgreSQL/NestJS remains a design-only alternative unless separately chosen.

## 9. Proposed database and authorization changes — review required

No database or live account changes have been made. Subject to review, use a non-destructive rollout:

1. Preserve the current Firebase Authentication account and UID. Change only its Firestore profile role from `super_admin` to `admin`; retain username, support email, active status and account association. The user has said to proceed with this in-place conversion. Do not create a second root account.
2. Update Firestore rules to support exactly `admin` and `employee`. Remove `superAdmin()` and `super_admin` role literals. Give active Admin the intended administrative access; retain explicit employee ownership checks. Avoid accidental access expansion through overlapping wildcard rules, and review each collection’s rules before publishing.
3. Update Android role routing/account controls and local documentation to remove the separate Super Admin role. Admin account creation and recovery must remain consistent with the chosen Spark/no-cost constraint.
4. Add only the required Firestore collections/fields for leave policy/entitlements, holidays/history, salary structures/revisions, payroll snapshots, attendance corrections, location points/incidents, call-permission incidents, notifications/device tokens, and audit records. Reuse the existing `users`, `attendance`, `leaveRequests`, `serviceCalls`, and `salaryRecords` structures where they fit. Define ownership, indexes, retention and rules before writing data.
5. Add schema/version metadata and migration/release notes for Firestore. For the local preview, introduce numbered SQLite migrations before modifying its inline schema. No migration should delete records.

**Backend constraint:** The phone app currently calls Firebase directly and uses the Spark plan. Admin-controlled credential changes, scheduled work, reliable email escalation, and other privileged operations need a trusted backend. A billable backend has not been approved or deployed; do not upgrade billing as part of this work without a separate cost decision.

## 10. Android location and call-log feasibility

- **Seven-minute background location:** Android background location is throttled on Android 8.0+ to only a few updates per hour. WorkManager periodic jobs have a 15-minute minimum and may run later. Android foreground location services require ongoing user-visible notification and must be started under current permission/service restrictions. Therefore the requested seven-minute interval cannot be promised across devices; implementation needs a foreground-service design, transparent onboarding, missed-update states and device testing. Sources: [Android background location limits](https://developer.android.com/develop/sensors-and-location/location/background), [WorkManager periodic work](https://developer.android.com/develop/background-work/background-tasks/persistent/getting-started/define-work), [Android foreground service location requirements](https://developer.android.com/about/versions/14/changes/fgs-types-required).
- **Call logs:** Current app has no call-log implementation. `READ_CALL_LOG` is a hard-restricted Android permission requiring installer allowlisting. Google Play restricts access; its current policy includes a possible business/enterprise CRM use case with corporate login for specified permissions, subject to declaration/review. A private APK does not by itself bypass Android’s OS restriction. Confirm distribution method and eligibility before implementing; if unavailable, remove call-log scope or obtain an approved alternative. Sources: [Android READ_CALL_LOG permission](https://developer.android.com/reference/android/Manifest.permission#READ_CALL_LOG), [Google Play Call Log permissions policy](https://support.google.com/googleplay/android-developer/answer/10208820).
- **Privacy:** Location and call history are sensitive employee information. Before collection, define purpose, working-hour boundaries, prominent notice/consent, authorized access, retention/deletion, incident handling, and applicable legal review. This audit does not claim legal compliance.

## 11. Security and compatibility risks

- The live wildcard Super Admin rule currently gives one role all Firestore rights. Converting it to Admin transfers that broad authority to every account assigned the Admin role; the role-creation policy must be explicit.
- Direct client account provisioning and username-alias mapping are trial-specific. Privileged user/password operations are safer behind a trusted backend; the current no-cost project has no such backend.
- Salary, location, call data, and audit events are not present in the Android implementation. Add rules before UI and data writes; never rely on hidden controls for authorization.
- Android background location, Android 12+ foreground-service start rules, Android 14+ service-type permissions, device battery management and OEM restrictions can interrupt tracking.
- Call-log permission availability depends on Android installer restrictions and distribution/policy eligibility; it must not be represented as guaranteed.
- The account/PIN/biometric flow is local PIN plus Firebase identity. PIN reset signs out; no in-app password fallback currently exists on the PIN gate.
- The local SQLite preview is unencrypted at rest and is explicitly not a production system. Its records are currently empty, but its schema is not synchronized with Firebase.
- No functional/security test suite was found for these business rules. Payroll, attendance threshold, role rules and platform behavior need explicit tests before release.

## 12. Required implementation phases

The proposed phase order is in [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md). Work should begin with the reviewed Admin-role migration and Firestore authorization design, then employee management, attendance, leave, holidays, payroll, location, call-log feasibility, authentication, notifications/reports/audit, and release/security testing. Do not begin the implementation phase until the account/rules migration and the listed policy conflicts are reviewed.

## 13. Audit limitation

This is a repository and last-confirmed-state audit, not a fresh production penetration test or a new Firebase data export. The user has approved proceeding with the in-place Admin conversion and clarified the schedule. The live Firebase account/rules migration still needs to be applied in the Firebase project. No migration or deployment was performed as part of this audit.
