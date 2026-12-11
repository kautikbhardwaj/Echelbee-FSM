# Ech El Bee FSM — Enhancement Implementation Plan

**Status:** Audit, local Android trial, release APK, and Firebase Admin role/rules migration are complete. The remaining items are production-scope work and the Spark-plan backend limitation.  
**Active application recommendation:** Flutter Android app with Firebase Authentication/Firestore. Keep the standalone SQLite web preview separate; do not merge its empty database into Firebase.  
**Cost constraint:** Keep the current Firebase Spark plan unless a separate paid-service decision is made.

## Approved migration approach

Proceed with the following, preserving identity and history:

1. Convert the existing `echelbee` Firebase profile from `super_admin` to `admin`, retaining its Firebase UID, support mailbox identity, account association and authentication credentials. Do not create a duplicate account.
2. Remove the `super_admin` role from app code and published Firestore rules. Transfer the current root authority to active Admin accounts and keep Employee access limited to the employee’s own records and assigned work. Confirm that every Admin is intended to have the same broad management authority.
3. Use the clarified operating rules: Monday–Friday 9:00 AM–6:00 PM, Asia/Kolkata; Saturday full-day classification only when punch-out is strictly after 2:30 PM; Sunday weekly off. Compute the Saturday classification outside the employee-facing UI. Use actual calendar days for payroll.
4. Treat employee email as optional and accounts as Admin-created, following the user’s later account instruction.
5. Keep call-log monitoring behind a feasibility/policy gate. Do not add restricted permissions unless the distribution path and eligibility are established.

## Phase plan

### Phase 1 — System audit

**Complete:** Read-only source/database/account review, capability matrix, role conflicts, Android feasibility findings, and this plan are documented in `SYSTEM_AUDIT.md` and this file. The user approved proceeding with the role conversion and clarified the Saturday cutoff and weekday schedule.

### Phase 2 — Admin role and employee management

- **Local trial complete:** Android UI exposes Admin/Employee roles and supports employee account creation, status changes, Admin overview, attendance review, and leave approvals. Existing `super_admin` records display as Administrator for backward compatibility.
- **Firebase migration complete:** The existing root profile was changed in place to `admin`, preserving its UID and Auth record. Final Admin-only rules are published; no duplicate identity or catch-all wildcard was added.
- Extend employee profiles and account administration with search, filters, status actions, employment information, designations, departments, leave entitlements, salary configuration and tracking settings.
- Use soft deactivation for business history; do not delete accounts or historical records by default.
- Resolve trusted account provisioning/password administration within the Spark/no-cost constraint before enabling privileged actions broadly.

### Phase 3 — Attendance

- **Local trial complete:** Added Asia/Kolkata date helpers, Monday–Friday 9:00 AM–6:00 PM boundaries, and tests for exact schedule cutoffs.
- **Backend source complete but not deployed:** A Firestore-triggered function derives Admin-only attendance summaries and flags incomplete check-outs. It is not active on Spark; Cloud Functions deployment requires Blaze.
- Remaining production work includes complete attendance sequencing and Admin correction with a mandatory reason and append-only audit history.
- Apply the clarified Saturday rule exactly: punch-out at or before 14:30 is not a full day; punch-out strictly after 14:30 is a full day. Keep the rule out of employee-facing text and data views.
- Add Admin review/correction with mandatory reason and append-only audit history.

### Phase 4 — Leave management

- Add employee/designation leave policies, entitlements, accrual, carry-forward and paid/unpaid categories as data, not hardcoded values.
- Add request attachments only after a secure storage and retention plan exists.
- Add employee cancellation, Admin approval/rejection/cancellation, overlap prevention, balance ledger and notifications.

### Phase 5 — Holiday management

- Add annual holiday calendar, department/employee applicability, optional/mandatory type and modification history.
- Notify affected employees once per actual change; track delivery status and retries.

### Phase 6 — Payroll

- Add effective-dated salary structures/revisions and authorized adjustment history.
- Calculate daily salary using actual calendar days in the payroll month; preserve approved paid holidays/weekly offs/paid leave and apply the configured unpaid half-day policy.
- Add preview, independent calculation checks, Admin approval, finalization/lock, audited reopen, PDF payslips and payroll summaries.
- Never recalculate finalized payroll from current mutable employee data; store the inputs/calculation snapshot for each run.

### Phase 7 — Location monitoring

- Design employee notice/permission onboarding and policy schedule for 9:00 AM–6:00 PM.
- Prototype a user-visible Android location foreground service with status, accuracy, missed-update reason and offline queue; test on target Android versions and OEM devices.
- Treat seven minutes as a best-effort target, not a guarantee. Implement last-known/stale states and violation escalation only when permission state is actually confirmed.
- Add Admin access, history, retention/deletion, authorization logs and email only after backend/cost and privacy decisions.

### Phase 8 — Call-log tracking feasibility

- Confirm private distribution versus Google Play, corporate-login model, policy eligibility, installer allowlisting and user-facing disclosure.
- If not approved and technically available, do not add `READ_CALL_LOG`; document an alternative that does not infer call history through other APIs.
- If approved, limit data to the minimum fields/time window and enforce Admin-only access, retention, incident status and duplicate-safe escalation.

### Phase 9 — Application authentication

- Keep Firebase server identity as the authorization source; biometric/PIN only unlock the local session.
- Add PIN retry limits/lockout and secure password fallback using the existing authentication system.
- Add session expiry/logout behavior and safe PIN reset without bypassing Firebase identity.

### Phase 10 — Notifications, reports, exports and audit

- Add centralized in-app notifications and delivery state. Add push/email only after a provider and cost plan is confirmed.
- Add access-controlled PDF/XLSX reports for attendance, leave, payroll, locations and approved call records.
- Add append-only audit records for sensitive actions and report access, with actor, target, timestamp, reason and before/after values where appropriate.

### Phase 11 — Testing and release

- Add automated tests for authorization, user lifecycle, employee isolation, attendance sequencing/classification, leave arithmetic, payroll calendar-day calculation, snapshots/locking and notification idempotency.
- Test Android permissions/background execution on real devices and supported OS versions; distinguish user denial, OS throttling, lost network and app termination.
- Verify migration forward/rollback on non-production data; verify backup and restore before production rollout.
- **Trial build complete:** Flutter analysis passes with no issues, seven Flutter tests pass, the TypeScript backend builds, and five backend attendance tests pass. A release-mode trial APK is available for direct phone testing.
- Build a release APK only after the required production phases pass; use a company-owned signing key for production distribution.

## Data migration strategy

- Preserve the existing Firebase Auth UID and current profile; update role metadata only after approval.
- Make Firestore data additions compatible with the current client first; deploy rules that accept the intended read/write operations before deploying clients that use them.
- Avoid destructive renames/removals. For any renamed field, use a transition period where readers accept both forms, migrate records, verify, then remove the legacy form in a later reviewed change.
- Add explicit schema/version notes for Firestore. If the local SQLite preview is ever enhanced, add numbered SQLite migrations and rollback procedures before changing its inline schema.
- The currently inspected SQLite business tables are empty; do not import its settings or schema automatically into Firebase.

## Dependencies and remaining decisions

- The seven-minute background tracking target and call-log access remain subject to Android/device/policy feasibility.
- Firebase Spark-compatible trusted account provisioning, email escalation and notification architecture; no billing upgrade is included.
- Approved retention, privacy notice/consent, legal review and access policy for employee location/call data.
- Call-log distribution-policy decision before implementation.
- Salary component, paid/unpaid half-day, leave accrual/carry-forward, payroll adjustment and report details must be defined before their calculations are finalized.
