# Ech El Bee Field Management System
## Project Architecture

**Company:** Ech El Bee Pixel 2 Paper  
**Source of truth:** MASTER_PROJECT_PROMPT.md, the 43-section master specification supplied in D:/FSM  
**Document status:** Architecture proposal; policy decisions listed in the unresolved-decisions register remain open  
**Scope:** Architecture and delivery plan only. This document does not start application implementation.

## 1. Purpose and source authority

This document translates the complete 43-section master specification into a system design for the Ech El Bee Field Management System (FMS), an integrated field-service and employee-management platform. It covers the responsive administration portal, employee mobile applications, centralized backend, relational data, integrations, security, operations, development costs, and phased delivery.

The master specification remains authoritative. Where it defines a value or rule, this architecture preserves it. Where requirements depend on a policy choice, conflict with another requirement, or depend on an external provider, the decision is recorded below instead of being silently resolved. The final section maps all 43 source sections to this design.

The official company website named by the specification could not be retrieved during this review. The company name and support email below are taken from the specification; visual assets, brand colours, company description, address, and other site-derived details remain to be verified before UI and salary-slip branding is finalized.

## 2. Architectural decisions

| Area | Proposed baseline | Reason and boundary |
|---|---|---|
| Overall shape | Modular monolith with separately deployable API and background worker processes | Keeps one authoritative business system and transaction boundary while allowing modules to evolve independently. Begin with modules, not distributed microservices. |
| Admin portal | Next.js, React, TypeScript, and a professional component library such as Material UI | Matches the requested responsive browser portal and recommended stack. The portal talks to the backend API; it never connects directly to PostgreSQL. |
| Employee app | Flutter for Android and iOS | Matches the preferred mobile stack and supports offline-first workflows. Device operating-system limits still govern background location and push delivery. |
| Backend | NestJS and Node.js with TypeScript; REST API | Matches the preferred backend and centralizes authentication, authorization, validation, business rules, and integration orchestration. |
| Database | PostgreSQL as the sole authoritative business store | Stores employee, customer, service, attendance, leave, payroll, location, settings, and audit records with relational constraints and transactions. |
| Background work | Worker process, PostgreSQL-backed transactional outbox, and Redis/BullMQ for dispatch and retry | Notifications, exports, document processing, and scheduled policy jobs must not be lost between a database commit and queue publish. PostgreSQL remains the record of intent; Redis is not a source of truth. |
| File content | Private object-storage interface; local filesystem or local object-storage emulator during development | Documents, photos, videos, and generated salary-slip PDFs are not stored as large database blobs. Provider choice and production retention remain open. |
| Authentication | JWT-based access with refresh-token rotation, plus RBAC and record ownership checks | Preserves the specified authentication model and supports browser and mobile clients with different secure token storage. |
| Integrations | Adapters for maps, email, push notifications, and file storage | Google Maps, Firebase Cloud Messaging, SMTP/transactional email, and S3-compatible storage are named or suggested by the source, but the adapter boundary allows alternatives and prevents a provider choice from becoming a core-domain dependency. |
| Deployment | Dockerized services behind an HTTPS reverse proxy such as NGINX | Matches the deployment direction while keeping the deployment target selectable. |

### 2.1 System context

~~~mermaid
flowchart LR
  Admin[Admin / HR browser] -->|HTTPS REST| Edge[Reverse proxy / TLS]
  Employee[Flutter employee app] -->|HTTPS REST + sync| Edge
  Edge --> Web[Next.js admin portal]
  Edge --> API[NestJS modular API]
  API --> DB[(PostgreSQL: system of record)]
  API --> Outbox[Transactional outbox]
  Outbox --> Worker[Background worker]
  Worker --> Queue[(Redis: jobs / cache)]
  Worker --> Mail[Email adapter]
  Worker --> Push[Push adapter]
  Worker --> Files[Private file storage adapter]
  API --> Files
  API --> Maps[Map provider adapter]
  Employee --> Local[(Encrypted mobile store + sync queue)]
  Local -->|reconnect / retry| Employee
~~~

The web portal and mobile app are separate clients of the same API. The API owns all business decisions and writes. The mobile device stores only the minimum cached and queued data needed for approved offline tasks. A map renders location data returned by authorized API queries; it does not become the source of GPS records.

### 2.2 Request and data ownership rules

- Every business write is authenticated, authorized, validated, timestamped, and handled by the backend.
- The backend enforces both role permissions and record-level ownership. A field employee is scoped to their own profile, assignments, attendance, leave, location status, and salary slips.
- PostgreSQL is authoritative for employee identity, approved attendance, leave balances, salary structures, payroll, service-call state, notification intent, settings, and audit history.
- Redis caches or dispatches work only. Loss of Redis must not erase committed business data or payroll results.
- Integrations are invoked through adapters. A provider outage must not corrupt the business transaction; work is durably queued and retried or shown as failed.
- The client submits commands and events; it cannot declare its own payroll amount, approved leave, or final service-call state.

## 3. Module boundaries

The NestJS backend is organized by business capability. Each module owns its rules and data access, exposes explicit application services, and avoids direct writes by unrelated modules. Modules may share one PostgreSQL deployment initially, but ownership boundaries still apply.

| Module | Owns | Main dependencies and restrictions |
|---|---|---|
| Identity and access | User accounts, role and permission assignments, authentication, refresh sessions, device sessions, password reset requests | Issues identity and authorization context. Employee aliases for Admin, Pramod Sharma, and Pramod resolve to one authorized administrator identity, not separate accounts. Passwords, reset tokens, and refresh secrets never appear in logs. |
| Employee management | Employee profile, registration, verification, activation, employment status, department, designation, employee-device association | Account registration, account activation, and payroll activation are separate states. Salary configuration is owned by Compensation. |
| Customer and equipment | Customer company/contact/address, installed machines, serial numbers, warranty, AMC, customer notes, documents | Referenced by service calls and customer-history reports. Customer personal and contact data is access-controlled. |
| Field operations | Service-call creation, assignment, reassignment, status transitions, service reports, remarks, customer confirmation/signature references | Owns the permitted status transition graph and assignment history. Completed work is not silently edited; authorized corrections preserve history. |
| Location and tracking | Location observations, synchronization state, tracking policy references, location incidents, incident notifications, last confirmed location | Stores device-reported facts and timestamps. Distinguishes confirmed GPS disablement from stale or missing updates, permission denial, network outage, and app termination. |
| Attendance | Check-in/out events, daily attendance result, attendance correction history, working-time policy evaluation | Consumes validated device events and effective-dated settings. Only authorized corrections can change approved records and require a reason. |
| Leave | Leave types, applications, approvals, balance ledger, accrual jobs, balance corrections | Owns leave balance as a ledger, not a mutable number alone. Casual and sick leave policies are distinct and configurable. |
| Holiday calendar | Holiday definitions, publication state, branch/department applicability, historical calendar versions | Supplies effective holiday rules to attendance and payroll. Publishing a new calendar does not rewrite past periods. |
| Compensation | Employee-specific salary structure, components, salary revisions, effective dates, payroll activation eligibility | Owns configured component formulae and validation. Never inherits another employee's salary structure implicitly. |
| Payroll | Payroll run, immutable input snapshot, earnings, deductions, adjustments, approval, lock, authorized reopening, salary-slip generation | Reads approved attendance, approved leave, holidays, salary revision, and adjustments through defined interfaces. A finalized run is not recalculated because source data later changes. |
| Notifications and communications | Notification templates, delivery intent, delivery attempts, email logs, push receipts where available | Dispatches through adapters. Critical support email destination is Support@echelbee.in. Delivery failure is visible and retryable; secrets are redacted. |
| Documents | File metadata, authorization, upload/download lifecycle, retention metadata, salary-slip artifact references | Binary content lives in private storage. The API issues short-lived authorized access links or streams content after checking access. |
| Reports and analytics | Authorized report queries, aggregates, export jobs, generated report artifacts | Uses read services or reporting views; cannot change operational records. Exports re-check permissions and record sensitive export activity. |
| Settings and policy | Company settings, effective-dated attendance, leave, GPS, payroll, holiday, and notification configuration | Validates configuration and records who changed it. Policies are versioned/effective-dated so historical calculations can be explained. |
| Audit | Security and business audit events, actor, action, target, before/after values, timestamp and available request/device context | Append-only application interface. Sensitive values, credentials, tokens, and unnecessary location details are redacted from audit payloads. Access is limited to authorized administrators. |

### 3.1 Dependency direction

Identity and access is used by all protected modules. Employee management provides employee identity to field operations, attendance, leave, tracking, compensation, payroll, and reporting. Customer and equipment data feeds field operations. Attendance consumes location evidence only where policy permits; location tracking does not approve attendance. Leave and holiday policy feed attendance and payroll. Compensation and approved payroll inputs feed payroll. Notifications, documents, audit, and settings are shared infrastructure modules behind stable interfaces.

Circular dependencies are prohibited. For example, payroll reads finalized attendance and leave results, while attendance and leave do not call payroll to decide their own state. Cross-module operations use application services or domain events and are committed in explicit transactions.

## 4. Data architecture

### 4.1 Relational model

The normalized PostgreSQL model includes the 30 entity groups explicitly required by the master specification. Names below describe logical entities; final table naming and migrations belong to the later database-design deliverable.

1. Users
2. Employees
3. Roles
4. Permissions
5. Employee devices
6. Customers
7. Customer machines
8. Service calls
9. Service-call assignments
10. Service-call reports
11. Attendance
12. Attendance corrections
13. Leave types
14. Leave transactions
15. Leave applications
16. Holiday calendar
17. Salary structures
18. Salary components
19. Salary revisions
20. Payroll records
21. Payroll earnings
22. Payroll deductions
23. Payroll adjustments
24. Salary slips
25. GPS location history
26. Location alerts
27. Notifications
28. Email logs
29. Audit logs
30. Application settings

Supporting tables are expected for role-permission joins, refresh sessions, password-reset requests, branches/departments, machine history, service status history, attachment metadata, notification delivery attempts, payroll run inputs, sync idempotency receipts, and outbox events. These support traceability and integrity; they do not replace the required entities.

~~~mermaid
erDiagram
  USERS ||--o| EMPLOYEES : authenticates
  ROLES }o--o{ PERMISSIONS : grants
  USERS }o--o{ ROLES : assigned
  EMPLOYEES ||--o{ EMPLOYEE_DEVICES : uses
  CUSTOMERS ||--o{ CUSTOMER_MACHINES : owns
  CUSTOMERS ||--o{ SERVICE_CALLS : requests
  CUSTOMER_MACHINES ||--o{ SERVICE_CALLS : concerns
  EMPLOYEES ||--o{ SERVICE_CALL_ASSIGNMENTS : receives
  SERVICE_CALLS ||--o{ SERVICE_CALL_ASSIGNMENTS : history
  SERVICE_CALLS ||--o{ SERVICE_CALL_REPORTS : documents
  EMPLOYEES ||--o{ ATTENDANCE : records
  ATTENDANCE ||--o{ ATTENDANCE_CORRECTIONS : corrected_by
  EMPLOYEES ||--o{ LEAVE_APPLICATIONS : requests
  LEAVE_TYPES ||--o{ LEAVE_APPLICATIONS : classifies
  EMPLOYEES ||--o{ LEAVE_TRANSACTIONS : balance_ledger
  EMPLOYEES ||--o{ SALARY_STRUCTURES : assigned
  SALARY_STRUCTURES ||--o{ SALARY_COMPONENTS : contains
  EMPLOYEES ||--o{ PAYROLL_RECORDS : paid
  PAYROLL_RECORDS ||--o{ PAYROLL_EARNINGS : includes
  PAYROLL_RECORDS ||--o{ PAYROLL_DEDUCTIONS : includes
  PAYROLL_RECORDS ||--o{ PAYROLL_ADJUSTMENTS : adjusts
  PAYROLL_RECORDS ||--o| SALARY_SLIPS : produces
  EMPLOYEES ||--o{ GPS_LOCATION_HISTORY : reports
  EMPLOYEES ||--o{ LOCATION_ALERTS : triggers
  USERS ||--o{ AUDIT_LOGS : acts
~~~

### 4.2 Integrity, history, and precision

- Use foreign keys, unique constraints, check constraints, and transactions for state changes. Examples include unique employee identifiers, unique employee attendance per policy-defined work date, valid component values, and a single active payroll record per employee and pay period.
- Use exact decimal arithmetic for money. Do not use binary floating-point values for salary, leave balances, or payroll deductions.
- Store salary structures with effective dates and revision history. Store the inputs and policy version used by each payroll run so an approved run can be explained and reproduced without recomputing it from changed live data.
- Store attendance corrections and salary adjustments as attributable history. Reopening a payroll does not erase the previous approved state.
- Maintain leave balances from a transaction ledger covering accrual, usage, reversal, expiry where enabled, encashment where enabled, and administrator correction. Every manual correction has a reason and actor.
- For Casual Leave, calculate accrual from the annual entitlement ratio (13/12 per month) with sufficient precision and do not round monthly credits to the two-decimal display value. The specification's displayed example conflicts with that instruction; see the open decisions.
- Store event timestamps with timezone information and derive business dates from an approved company timezone. The authoritative timezone is not stated and must be selected before attendance/payroll implementation.
- Index common access paths: employee plus date/period, service-call status and due date, employee plus GPS timestamp, payroll period/status, and customer/machine lookup. Consider time partitioning for GPS history only after volume and retention are known.
- Preserve historical holiday, attendance, leave, salary, payroll, and service-call status changes. A newly published policy affects future periods according to its effective date; it does not rewrite finalized history.

### 4.3 Data classification and storage

| Class | Examples | Handling |
|---|---|---|
| Authentication secrets | Password hashes, reset tokens, refresh tokens | Never return or log secrets. Store hashes or protected session material; expire and revoke through server-side session state. |
| Personal and employment data | Name, email, phone, address, date of birth, employment status | Restrict by role and record ownership; expose only fields required by the current workflow. |
| Financial and payroll data | Bank information, CTC, salary components, payroll, PAN/UAN when configured | Restrict to authorized payroll roles and the employee's own records; encrypt sensitive fields and exclude bank details from salary slips unless specifically authorized. |
| Precise location | GPS coordinates, routes, customer-visit history | Collect only under the declared company tracking policy and authorized tracking periods; restrict access; define retention before production. |
| Customer and machine records | Contacts, GST number, address, warranty, AMC, machine identifiers | Restrict access to operational roles; authorize each export and attachment access. |
| Audit and delivery metadata | Actor, changes, timestamps, IP/device when available, delivery status | Limit access, redact secrets, and set retention based on approved operational and legal needs. |

## 5. Core data flows

### 5.1 Authentication and employee lifecycle

1. The admin portal or employee app submits credentials to the API over HTTPS.
2. The API validates the identity, account state, password, and permissions, then issues a short-lived access token and rotating refresh session.
3. The browser stores session material in secure, HTTP-only cookies with appropriate SameSite and CSRF protections. The mobile app stores refresh material in operating-system-protected storage and keeps access tokens short-lived.
4. Registration creates a pending employee account after input validation and email verification. It does not grant active access to assignments or payroll.
5. An authorized administrator verifies and approves or rejects the registration. Account activation and payroll activation remain independent transitions. Salary configuration is an explicit administrator action before payroll eligibility.
6. Password reset requests are generic in their public response to avoid account enumeration. Employee reset links are single-use and expire after 15 minutes. Admin reset requests notify Support@echelbee.in; the exact admin-token expiry must be decided.
7. Admin, Pramod Sharma, and Pramod are required login aliases for one authorized administrator account. The implementation must normalize and resolve those aliases without creating duplicate identities or weakening account verification.

### 5.2 Service-call lifecycle

1. An authorized administrator creates a service call linked to a customer and, where applicable, a customer machine; required fields and attachments are validated.
2. Assignment or reassignment creates a history record and notification intent in the same database transaction.
3. The employee app receives or later synchronizes the assignment, then submits accept/reject with a reason, travel, arrival, work-start, progress, and completion commands.
4. The server checks the current assignment and permitted state transition for each command. It records actor, time, state transition, remarks, and references to uploaded photos, videos, documents, and customer signature.
5. Completion requires all configured mandatory report fields. An authorized administrator verifies the report and closes the call. Reassignment, overdue reminders, cancellation, and post-completion edits are authorized and auditable.
6. Employees cannot read another employee's assignment unless an explicit permission grants that access.

### 5.3 Location capture, synchronization, and alerts

1. During configured company-authorized tracking periods, the mobile app requests the permitted location sample, including employee, coordinates, accuracy, device, timestamp, battery, network, location-service, movement, and speed fields where available.
2. The app displays tracking status transparently and stores unsent records in an encrypted local queue when offline. Records retain the capture timestamp and receive an idempotency key before retry.
3. The API validates employee/device binding and payload limits, stores accepted samples, and updates last-successful-location status. The portal labels a point live only while it meets a configured freshness threshold; otherwise it shows last known and stale status.
4. Tracking status is modeled distinctly as confirmed location disabled, permission revoked, network unavailable, no recent update/OS suspension, app/device unavailable, or current update. A missing sample alone is never proof that GPS was disabled.
5. When the device provides reliable confirmation that location services are disabled, the location module opens an incident. It sends the specified first, second, and final employee push reminders, with no more than three for that continuous incident, then sends one support email after the third notification. Reminder spacing is configurable pending a decision. Restoration closes the incident; a later disablement opens a new incident.
6. Android and iOS background scheduling can defer or suspend updates. The product must communicate actual observation time and platform limits, not promise an exact ten-minute background delivery guarantee.

### 5.4 Attendance, leave, and holiday processing

1. Check-in and check-out commands originate in the employee app and include device information and location evidence where available. Offline submissions retain original event time and synchronization time separately.
2. The attendance service applies the effective working calendar, configured office times (default 9:30 AM–5:45 PM), Monday–Saturday workweek, Sunday weekly off, holiday calendar, late/early/half-day rules, and approved corrections.
3. Saturday is evaluated using an independent policy. The default full-day condition is checkout strictly later than 2:30 PM; exactly 2:30 PM is not full day under that default. Earlier checkout classification is configurable among half day, short attendance, leave deduction, or approved exception.
4. Leave applications are reviewed against the appropriate leave type and available balance. Approval/rejection/cancellation notifies the employee, creates leave-ledger changes, and feeds attendance and payroll. Approved leave and published holidays are not silently overwritten.
5. Casual Leave accrues monthly at 13/12 days and carries forward month to month and year to year with no automatic expiry under the initial policy. Sick Leave starts at seven days annually, with its own configurable credit, carry-forward, cap, expiry, and encashment policy.
6. A leave balance correction, attendance correction, and policy change are attributable and auditable. The leave application workflow supports the requested supporting document, date range, reason, status, and administrator actions.

### 5.5 Payroll calculation, approval, and slip

1. An authorized payroll user selects employee and month. The API loads that employee's effective salary revision, approved attendance, approved leave, holiday calendar, configured payroll policy, statutory settings if enabled, and draft adjustments.
2. A payroll run snapshots source record IDs, effective policy versions, calendar-day/working-day counts, attendance categories, leave balances/usage, salary components, adjustments, and calculation outputs.
3. The calculation engine applies the configured divisor (calendar days in month, fixed 30, or actual working days), paid-leave rules, LWP, half-day treatment, optional statutory components, and manual earnings/deductions. It explains each line in the admin salary calculator.
4. A payroll administrator reviews and approves the result. Approval locks the record; subsequent change requires authorized reopening with audit history. Salary revisions do not recalculate earlier payrolls automatically.
5. The PDF salary slip is created from the approved snapshot, branded with verified company assets, stored in private storage, and exposed only to authorized administrators and that employee. Bank details are excluded unless specifically needed and authorized.
6. A salary-slip notification and optional email share are sent through the notification adapter. Delivery state is recorded separately from the approved payroll.

### 5.6 Offline synchronization

- The mobile app caches previously downloaded assigned calls and supports offline remarks, queued media, attendance events, GPS records, leave drafts, and service reports.
- Each queued command has a stable client-generated idempotency key, original event time, device/session reference, and sync state. The server keeps a receipt so retransmission cannot create duplicate attendance or service reports.
- The server remains authoritative. A stale assignment, conflicting attendance event, revoked employee account, or invalid state transition returns a clear conflict requiring review; the client does not silently overwrite server state.
- Uploads are resumable or retryable, and the app shows pending, syncing, synced, and failed states. Offline drafts are not treated as approved leave or completed service calls until server validation succeeds.
- Local records are encrypted and cleared or revoked when access is removed, subject to a documented recovery policy.

## 6. API and integration boundaries

The API is versioned and organized by capability: authentication, employees, customers/equipment, service calls, location, attendance, leave, holidays, compensation, payroll, notifications, settings, documents, and reports. The later API-design document will define concrete routes and payload schemas.

- Use REST request validation, consistent error envelopes, pagination/filter limits, and explicit authorization on every endpoint.
- Use idempotency keys for mobile synchronization, payroll generation, and retried commands that must not create duplicate effects.
- Use transactions for state transitions and the associated audit/outbox event. Use the outbox worker to deliver notifications, email, export jobs, and file-processing work after commit.
- Use signed, short-lived or API-mediated access for private files. The API checks object ownership and role before granting access.
- Keep integrations behind interfaces: map display/geocoding, email delivery, push delivery, file storage, and export/PDF generation. A failed provider call becomes a delivery failure with retry/backoff and operator visibility.
- Support push notifications through the selected mobile provider. Critical system events use email. All support-related email uses Support@echelbee.in, with delivery logs and professional branded templates.
- Use separate provider credentials per environment. Secrets belong in environment-specific secret storage and are never checked into source control.
- Map tiles, route calculations, geocoding, push, transactional email, and cloud storage may require provider accounts, usage limits, or payment. No production provider or cost is assumed by this architecture.

## 7. Security, privacy, and audit

### 7.1 Identity and authorization

- Enforce RBAC for Super Admin, Admin, HR/Payroll Administrator, and Field Employee; define granular permissions for sensitive actions such as payroll approval/reopening, salary viewing, attendance correction, employee activation, exports, and audit access.
- Apply record-level ownership in the backend on every read and write. Employees may access only their own profile, leave, attendance, location-related settings/status, assignments, and salary slips unless a documented permission grants additional access.
- Model account lifecycle separately from employment status, role, device session, and payroll activation. Deactivation or suspension revokes refresh sessions and blocks future protected operations.
- Require first-login password change for the initial administrator. Bootstrap identity and password from a one-time deployment secret; never place the initial password in frontend code, repository history, logs, or API responses.
- Use secure password hashing, short-lived access tokens, refresh-token rotation and revocation, session expiry, rate limits, generic password-reset responses, single-use reset tokens, and audit records for authentication changes.
- Admin identity aliases resolve to the same authorized account as required by the source. The login implementation must not treat a display-name match as proof of identity.
- Keep MFA-ready account and authorization design; the exact enforcement policy is unresolved.

### 7.2 Application and infrastructure controls

- HTTPS for all client and provider traffic; secure cookies for browser sessions; CORS allowlists; CSRF controls for cookie-authenticated mutations; XSS defenses and output encoding.
- Parameterized database access and schema validation prevent SQL injection and malformed payloads. Apply API throttling and upload quotas.
- Validate uploaded file type, size, and ownership; store files privately; use expiring access links and malware scanning where a suitable service is available.
- Encrypt transport and sensitive stored data, including sensitive personal, salary, and bank fields. Separate production credentials, minimize database privileges, and restrict administrative access.
- Run database migrations with a separate deployment identity. Back up the database and file metadata/content, encrypt backups, and verify restore procedures before production.
- Avoid putting access tokens, passwords, reset links, full salary payloads, or unnecessary precise-location samples in application logs.
- Record login success/failure, password changes, employee/profile and salary changes, attendance corrections, leave decisions, GPS alerts, service-call changes, payroll calculations/adjustments/approvals, and salary-slip generation. Include actor, action, previous/new value where appropriate, time, and available IP/device context.
- Audit access is restricted to authorized administrators. Sensitive fields are redacted from before/after values. Audit records are append-only through application interfaces and retained according to a policy still to be decided.

### 7.3 Location and employee transparency

Location collection follows the declared employee tracking policy and company-authorized time windows. The app explains why background access is requested, provides visible tracking state, and handles platform permission requirements. The portal differentiates live, last-known, stale, disabled-confirmed, permission-revoked, network-failed, and unavailable states.

The design does not infer GPS disablement from a missing update and does not claim the operating system will run a background task every ten minutes. Location history, routes, customer-visit duration, and distance are sensitive records; access, collection windows, display, exports, and retention require explicit policy.

## 8. Deployment and operations

### 8.1 Development environment

Use a local, reproducible Docker Compose environment where practical:

- Next.js admin portal
- NestJS API
- NestJS background worker
- PostgreSQL
- Redis for jobs and non-authoritative cache
- Local private file-storage adapter or local S3-compatible emulator
- Local email sink for template and delivery-flow checks
- Reverse proxy for local HTTPS behavior where practical

Flutter development uses Android emulator/device tooling; iOS builds require the appropriate Apple development environment. The API and database remain local during core development. Provider adapters allow integration tests to use local substitutes without building production behavior around mock business data.

### 8.2 Production topology

Deploy the web portal, API, and worker as separate containers behind an HTTPS reverse proxy. Use PostgreSQL with automated encrypted backups, a protected Redis deployment if required, private object storage, managed secrets, centralized logs/metrics, and environment-specific provider credentials. The hosting provider, network layout, high-availability level, backup retention, and recovery targets are not selected.

Production configuration must include TLS, database migrations, readiness/liveness checks, structured redacted logs, error monitoring, queue depth and retry monitoring, notification delivery monitoring, database backup status, and a documented restore procedure. A release must not be marked complete while required modules are nonfunctional or untested.

### 8.3 Zero-cost development approach

The development baseline is designed to avoid paid AI/API usage and paid mandatory development services:

- Use local PostgreSQL, Redis, Docker, Git, Flutter tooling, Node.js tooling, and freely available editors and libraries.
- Keep core business rules executable locally without requiring Google Maps, AWS, hosted email, paid geocoding, or paid AI APIs.
- Use a local email sink and local file storage while developing. Use provider interfaces for push, production email, map rendering, and object storage.
- Avoid depending on a vendor free tier for correctness; free quotas can change, expire, or require a payment method.
- Use hosted source control or CI only if an available free plan is adequate; local builds remain possible.
- Do not incur a paid service or subscription as a prerequisite for architecture and local development.

Zero-cost development does not guarantee zero-cost production. Public hosting, domain/TLS operations, map services, email volume, push delivery, storage, backups, monitoring, and support can create recurring costs. Before production, select providers and approve a budget or explicitly choose a self-hosted arrangement with its own operational costs. The source's Google Maps, Firebase Cloud Messaging, AWS S3/equivalent, SMTP/transactional email, Docker, NGINX, and GitHub Actions references are preserved as recommendations/options, not silently treated as free commitments.

## 9. Delivery roadmap

The roadmap preserves the seven source phases. It is an architecture-level sequence, not authorization to begin coding in this task.

| Phase | Source scope | Required architectural outputs and exit gate |
|---|---|---|
| 1 — Foundation | Architecture, database, admin authentication, employee registration/management, RBAC, company settings | Approve the unresolved identity, role, timezone, employee approval, security, hosting, and data-retention decisions. Produce detailed schema and API contracts before implementation. Verify lifecycle separation: registration, account activation, payroll activation. |
| 2 — Field management | Customers, machines, service calls, assignment, mobile app, completion and reports | Approve service-call fields, transition rules, offline conflict handling, file policy, notification provider, and customer-data access. Validate full assignment-to-admin-verification workflow. |
| 3 — GPS tracking | Background location, sync, map, disabled detection, alerts | Approve tracking policy/windows, freshness threshold, reminder cadence, retention, provider/cost, and user notice. Validate distinct disabled/permission/network/stale/app-unavailable cases on target devices. |
| 4 — Attendance and leave | Attendance, Saturday policy, CL accrual, SL, carry-forward, applications, holidays | Approve timezone, grace/half-day/early-exit/holiday behavior, leave cycles and accrual arithmetic, and the conflicting CL example. Validate effective-dated rules and corrections. |
| 5 — Payroll | Employee salary configuration, component formulas, calculator, attendance/leave deductions, adjustments, approvals, PDF slips | Resolve CTC/gross and component bases, default salary mismatch handling, divisor, rounding, statutory configuration, approval/reopen authority, and salary-slip fields. Independently verify calculations before enabling payroll. |
| 6 — Analytics and reporting | Employee, attendance, leave, payroll, service, GPS reports; PDF/Excel/CSV exports | Approve report permissions, filters, aggregation definitions, data-retention limits, and export controls. Reconcile reports against source records and locked payroll snapshots. |
| 7 — Testing and deployment | Functional/security/API/mobile/GPS/payroll/backup testing and production rollout | Define supported device/OS matrix, operational budget, provider accounts, RPO/RTO, monitoring, restore drills, release gates, and user/admin documentation. Production launch requires passing approved validation scenarios. |

Each phase includes design review, implementation in small modules, validation of database/API behavior and business rules, regression checks, error correction, and documentation. Critical features are not marked complete while they remain placeholders.

## 10. Validation plan carried forward

The master specification's section 41 remains the acceptance-test source. The later test plan must cover:

- Registration, email verification, approval/rejection, activation, salary configuration, and employee app access.
- GPS enabled/disabled, permission revoked, internet loss/restoration, device restart, app termination, and background resumption where supported.
- Check-in at 9:30 AM and check-out at 5:45 PM; early checkout; Saturday checkout including exactly 2:30 PM and 2:31 PM; absence, approved leave, and public-holiday attendance.
- Casual Leave monthly credit at 13/12, partial use, month/year carry-forward, and repeated transactions without loss of precision.
- Sick Leave annual credit of seven days, application, approval/rejection, and configured balance effects.
- Payroll with full attendance, paid CL/SL, exhausted leave, LWP, manual earnings/deductions, changed salary structure, salary-slip generation, approval, and lock.
- Independent expected-value checks for all monetary and leave calculations, plus authorization, idempotent retries, audit records, delivery failures, data isolation, and backup restore.

These are planned acceptance checks; this architecture task does not run or claim to pass them.

## 11. Unresolved-decisions register

The source requirements are retained while the decisions below await an explicit company policy or provider choice. Values marked as defaults remain as specified in the master document; this register identifies items that cannot safely be inferred.

| ID | Decision required | Why it remains open / affected areas |
|---|---|---|
| D-01 | Verify official website, logo, brand colours, registered address, business description, contact details, and salary-slip branding | The source requires website review, but echelbee.in was not accessible during this review. Do not invent brand assets or company details. |
| D-02 | Choose production hosting, database/Redis topology, storage, backup location, domain, operational owner, and approved recurring budget | Zero-cost development is feasible locally; zero-cost production availability is not established. |
| D-03 | Select map provider and permitted map features (tiles, geocoding, directions, geofencing), including keys, quotas, privacy, and cost | Google Maps is recommended by the source, but the provider is adjustable and no pricing/account decision was given. |
| D-04 | Select production email/SMTP and push-delivery providers, sender identity, credentials, retry policy, and support mailbox ownership | Support@echelbee.in is specified; sending infrastructure and operational access are not. |
| D-05 | Select production file storage, upload limits, allowed formats, video limits, malware scanning, retention, deletion, and backup behavior | AWS S3 or equivalent is suggested, not chosen. Service-call media and salary-slip storage depend on these rules. |
| D-06 | Confirm business timezone, locale, currency, payroll month cut-off, financial/calendar year, and date/number display | Rupee values and India statutory fields suggest INR and Indian operations, but the authoritative timezone and payroll calendar are not stated. The INR inference should be confirmed. |
| D-07 | Define exact permission matrix and separation of duties for Super Admin, Admin, HR/Payroll, support reset operator, exports, salary, bank, GPS, and audit logs | Roles and broad access are listed, but action-by-action and field-level permissions are not. |
| D-08 | Confirm whether Admin, Pramod Sharma, and Pramod are accepted login names/aliases and define username normalization and identity recovery | The source requires one authorized account behind these identities; account ownership and canonical login policy need confirmation. |
| D-09 | Confirm initial administrator bootstrap process and who securely supplies and rotates the first-use credential | The source supplies an initial username/password and requires a forced change. Secure delivery channel and provisioning owner are not specified. |
| D-10 | Define admin password-reset link expiry, support verification, identity proof, reset approval, notification recipients, and account recovery audit | Admin reset is required to be single-use/expiring and sent to support, but unlike employee resets, its lifetime and authorization procedure are unspecified. |
| D-11 | Define employee-ID issuance/validation, duplicate registration handling, department/designation source, email verification provider, rejection/re-application, and account approval SLA | The employee supplies an ID and organizational details, then an administrator verifies them; the authoritative employee directory is not named. |
| D-12 | Define employment statuses and lifecycle actions, device enrollment limits, allowed concurrent sessions, session expiry, and MFA enforcement | The source requires device-session management and MFA readiness, but detailed policies are unspecified. |
| D-13 | Define employee tracking schedule, work/field windows, break/off-hours behavior, holidays, time zone, consent/notice text, stale threshold, accuracy threshold, and retention | The source requires policy-based tracking and a default ten-minute interval but cannot guarantee background execution. |
| D-14 | Define location-disabled reminder intervals and exact point of confirmed disablement, restored-location criteria, email deduplication window, and incident closure handling | The message order, three-notification maximum, one email per continuous incident, and restoration rule are specified; timing and platform signals are not. |
| D-15 | Define whether attendance requires a geofence, acceptable GPS accuracy, offline/device-time trust, multiple check-ins, cross-midnight shifts, and duplicate-event handling | Location evidence is required at check-in/out, but enforcement and exceptional shift rules are not. |
| D-16 | Define late grace, early exit, half-day thresholds, short attendance, attendance cutoff, correction approval, work-from-field/official-duty evidence, and weekly-off exceptions | Office timing and workweek defaults are stated; these specific classification rules are configurable but no values/workflow are supplied. |
| D-17 | Confirm Saturday boundary and short-attendance treatment. Default specified behavior is strictly later than 2:30 PM for full day; earlier checkout remains configurable. | The source explicitly makes exact boundary configurable and lists four classifications for earlier checkout. Select the production configuration without changing the default silently. |
| D-18 | Confirm how Sunday weekly off, public holidays, Saturday service demand, branch calendars, and working-on-holiday compensation interact | Holidays must affect attendance/payroll, but collision and compensatory-off rules are not specified. |
| D-19 | Resolve Casual Leave precision example: the prose requires full-precision 13/12 accrual, while the example shows February closing 1.66 after a 0.50-day use; exact arithmetic displays 1.67 to two decimals. | Preserve both source statements. The owner must confirm expected balance/rounding before implementation; do not code to the inconsistent example silently. |
| D-20 | Define leave year start, first-year/prorated CL accrual, credit posting date, new-hire/exit treatment, allowable leave increment, and approval limits | The 13-day annual entitlement and monthly accrual/no-expiry carry-forward are specified, but these edge rules are not. |
| D-21 | Define Sick Leave credit timing, applicable leave year, pro-rating, carry-forward, maximum balance, expiry, encashment, supporting evidence, and balance behavior on rejection/cancellation | Seven days annually is the initial allocation; the source deliberately says not to assume Casual Leave carry-forward rules. |
| D-22 | Define how leave days count across weekends/holidays/partial days and how an application beyond the paid balance splits into paid leave and LWP | The source requires paid leave and LWP treatment but does not define date-counting or split order across leave categories. |
| D-23 | Resolve CTC versus monthly gross semantics, whether allowances are inside or additional to CTC, and how the unallocated salary amount is treated | Individual annual CTC, monthly CTC, monthly gross, component defaults, and unallocated amount are required but not reconciled. |
| D-24 | Choose the percentage basis for each default salary component and the salary component/frequency rules used in each employee structure | The source permits percentages of annual CTC, monthly CTC, Basic, or another component; it does not choose one basis for the defaults. |
| D-25 | Define how to treat the stated percentage total of 95.02% plus three fixed ₹1,000 allowances, including whether the residual becomes a named component or remains unallocated | The source explicitly requires warning and correction/authorized confirmation; it does not define an automatic balancing component. |
| D-26 | Choose payroll divisor policy: actual calendar days, fixed 30, or actual working days, including effective date and denominator for each employee/pay period | All three are explicitly supported options. Admin/company policy must select one; none is silently selected here. |
| D-27 | Define payroll attendance cutoff, late corrections after preview/approval, paid-leave ordering, half-day factor, LWP formula base, rounding order, negative-net handling, and retroactive adjustments | The calculation engine must be transparent and locked after approval; these calculation edges are unspecified. |
| D-28 | Configure statutory payroll components and confirm applicable rates, ceilings, exemptions, effective dates, and authorized compliance owner | EPF, employer EPF, ESI, professional tax, TDS, and other deductions must remain disabled until appropriately configured; rates are not hardcoded. |
| D-29 | Define payroll roles for preview, adjustment, approval, lock, reopen, salary-slip sharing, and authorized signatory/digital-verification method | Approval and reopening are required, but separation of duties and signature verification are not specified. |
| D-30 | Define retention and deletion for GPS, audit, email, notification, employee/customer data, payroll artifacts, and backups | The source requires historical records, backups, and disaster recovery but gives no durations or deletion process. |
| D-31 | Set recovery point/recovery time objectives, backup frequency, retention tiers, restore-drill cadence, and incident owner | Backups and disaster recovery are required; measurable objectives and operating ownership are not. |
| D-32 | Define user scale, availability target, reporting latency, map “live” freshness threshold, and operational support hours | Needed to size production infrastructure and decide between polling, push updates, and higher availability. |
| D-33 | Define supported Android/iOS versions and device matrix, background-location acceptance criteria, app distribution, and iOS signing/release ownership | Flutter is preferred, but the supported device range and release account are not specified. |
| D-34 | Define report formulas, performance scoring, repeat-complaint definition, distance calculation, customer-visit duration, export limits, and report timezone | Analytics metrics are listed, but their precise business definitions are not. |
| D-35 | Confirm company branches, departments, holiday applicability, employee language needs, and accessibility requirements | Branch and department settings are supported, but the actual organization structure and language set are not supplied. |

## 12. Requirement traceability: all 43 source sections

The following register preserves the full section sequence and its material requirements. Detailed architecture and workflows above supply the corresponding implementation boundaries. The source document remains the reference for field-level wording and complete enumerations.

### 1. Project Overview

Deliver a production-ready field management and HRMS platform for Ech El Bee Pixel 2 Paper. It joins an admin portal and employee mobile app through one backend/database; mobile activity synchronizes to administration. Scope includes employees, service calls, customers, GPS, attendance, leave, individual salaries, payroll calculations, and salary slips. A static prototype is insufficient.

### 2. Business Website and Branding

Review the official company website before development and use verified company identity, logo, colours, business description, contact information, and branding in the portal, mobile app, and salary slips. The exact displayed company name is Ech El Bee Pixel 2 Paper. Website review remains an explicit prerequisite because the site could not be retrieved during this architecture review.

### 3. Application Architecture

Provide a responsive admin web portal, Android/iOS employee app, centralized backend for authentication, employee/service/GPS/attendance/leave/payroll/report/notification/audit behavior, and one relational database. Mobile operations synchronize to the admin portal. The selected baseline is Next.js + NestJS + Flutter + PostgreSQL with adapter-based integrations.

### 4. User Roles and Access Control

Support Super Admin, Admin, HR/Payroll Administrator, and Field Employee with RBAC. Admin handles employee/field/attendance/GPS/reports/settings; HR/Payroll handles employee data, leave, attendance, salaries, payroll, and slips; employees see only personal data and assigned work unless explicitly authorized otherwise. Apply permissions to every module and action.

### 5. Admin Login and Authentication

Provide a dedicated admin login. Admin, Pramod Sharma, and Pramod must resolve to the same authorized admin account. The source specifies a first-deployment credential, securely hashed and never embedded in client code/API output, with mandatory first-login change. Provide reset request to Support@echelbee.in, secure single-use expiring recovery, authorized support initiation, and audit logging; never log reset tokens or passwords.

### 6. Employee Registration and Account Management

The mobile self-registration form includes full name, employee ID, personal email, mobile, department, designation, password/confirmation, and profile photo; optional emergency contact, address, date of birth/joining, and bank information. Verify email, submit for admin approval, verify/activate, configure salary, then enable assignments/payroll. Registration, account approval/activation, and payroll activation are distinct. Employee reset links are single-use and expire after 15 minutes.

### 7. Admin Dashboard

Show employee totals/status/approvals/online/offline/location-disabled; customer and service-call totals/status/today/overdue; leave, attendance, and monthly payroll summaries. Include location map, recent activity/calls, completion chart, attendance, leave, performance, payroll, location alerts, and system notifications. Permit dashboard customization.

### 8. Employee Management

Profile covers photo, identity/contact/department/designation/joining/employment/account status, GPS/last location/last active, device/OS/app version, attendance, leave balance, service assignments/completions, salary, and payroll history. Admin can add/edit, approve/reject, activate/deactivate/suspend, reset access, assign department/designation, configure salary, view histories, and export details. Sensitive changes are audited.

### 9. Service Call Management

Support customer/contact/address/GPS, machine/equipment/serial/installation/warranty, complaint/category/priority/due date, employee assignment, attachments, and admin remarks. Preserve the source states: New, Assigned, Accepted, Travelling, Reached Customer Location, Work in Progress, Pending Parts, Pending Customer Approval, Completed, Admin Verified, Closed, Cancelled. Follow assignment → notification → acceptance/rejection → travel → arrival → work → media/report → admin verification → closure. Restrict assignment and cross-employee access, record every transition, notify overdue calls, allow authorized reassignment, and protect completed calls from unauthorized edits.

### 10. Employee Mobile Application

Home screen shows employee identity/date, attendance/location state, current/upcoming/completed work, leave, notifications, and recent activity. Menu includes dashboard, profile, service calls, attendance, leave application/history, location, salary slips, notifications, support, settings, and logout. Employees view/call/navigate, accept/reject with reason, travel/arrive/start work, upload photos/videos, add remarks, capture customer signature, and submit required completion reports.

### 11. GPS Location Tracking System

Default interval is every 10 minutes, configurable by Admin. Capture employee, coordinates, accuracy, timestamp, device, battery, network, location-service status, movement, and speed when available. Admin views active/last-known employees, history/routes/replay, distance, customer time, disabled alerts, and department/status filters. Follow declared company policy and authorized hours, explain background permission, show transparent status, queue offline points, synchronize them, and retain last success. Do not claim live tracking when OS suspends updates.

### 12. Location Disabled Alert System

For one continuous confirmed disabled incident, send the specified first, reminder, and final employee push messages, maximum three. After three, send one email to Support@echelbee.in with subject “Employee Location Disabled Alert” and the employee identity/contact, last known location, timestamps, device/OS, interruption duration, and notification count. Do not repeat email for that incident; close on restoration and create a new incident for a later event. Keep alert history and distinguish GPS disabled from permission, network, missed update, and app termination. Background detection limits are explicit.

### 13. Attendance Management

Default workweek is Monday–Saturday, Sunday weekly off; default office time 9:30 AM–5:45 PM and future policy is configurable. Capture employee/date/check-in/out/hours, check-in/out GPS, device, status, and remarks. Preserve statuses Present, Absent, Half Day, Late, Early Exit, Paid Leave, Sick Leave, Casual Leave, LWP, Holiday, Weekly Off, Official Duty, and Work From Field. Check-in/out originates in the app with location, sync to backend, approved employee records are not self-editable, and admin correction requires remarks and audit.

### 14. Special Saturday Attendance Policy

Saturday is a working day with mandatory attendance and service-call-dependent operations. Default full-day test is strictly later than 2:30 PM; 2:30 PM is not full day, 2:31 PM is. Earlier checkout classification is configurable as half day, short attendance, leave deduction, or approved exception. Keep this policy independent of weekday attendance rules.

### 15. Leave Management System

Keep Casual Leave and Sick Leave as distinct categories. CL is 13 days/year, credited monthly at 13/12 with full internal precision, displayed to two decimals, carried forward month to month and year to year, and has no automatic expiry under the initial policy. Corrections require a reason. SL starts at seven days/year; configure credit frequency, carry-forward, maximum, encashment, and expiry independently. Preserve the source example arithmetic conflict in D-19.

### 16. Leave Application and Approval Workflow

Mobile applications capture employee, leave type, start/end, total days, reason, supporting document, and application date. Admin is notified, reviews balance, approves/rejects, and employee is notified. Approved leave updates attendance and payroll inputs. Dashboard shows employees on leave, request statuses, employee/type balances, and monthly/annual summaries. Admin can approve, reject, cancel, or modify with audit.

### 17. Public Holiday Management

Admin manages annual holidays including add/edit/delete/import from Excel/export/publish, branch applicability, and department applicability. Store name/date/description/location/category/optional-or-mandatory status. Published holidays affect attendance/payroll; a new calendar never automatically changes historical holiday records.

### 18. Salary Structure Management

Every employee has an individually configured CTC and component structure. Admin enters annual CTC and components; the system validates the breakup; payroll eligibility follows explicit configuration. Track annual/monthly CTC, monthly gross, effective/revision date, structure status, and payroll activation. Preserve salary revision history and never automatically recalculate prior payrolls after a new revision.

### 19. Default Salary Breakup

Initial editable template: Basic 25.97%, HRA 16.29%, Special Allowance 29.86%, Uniform ₹1,000 fixed, Medical ₹1,000 fixed, Conveyance 7.28%, Communication ₹1,000 fixed, Value Added Recognition 15.62%. Each component can be fixed monthly/annual or percentage of annual CTC, monthly CTC, Basic, or another component, with frequency, tax classification, effective date, and active status. Percentage total is 95.02% before the three fixed allowances. Show unallocated/excess amounts and require correction or authorized confirmation; never assume the total equals CTC.

### 20. Payroll Management System

Payroll consumes employee, salary, attendance, leave, holiday, and manual-adjustment data. The admin selects period/employee, reviews payable days, earnings, deductions, and net amount, then approves. Generate a PDF salary slip after approval and permit authorized download/share. Summary includes CTC/monthly salary, calendar/working/off/holiday days, attendance and leave categories, payable days, gross, deductions, and net.

### 21. Attendance-Based Salary Calculation

Differentiate present, paid CL/SL/other leave, holidays, weekly offs, LWP, unauthorized absence, half days, and official duty. Paid balances and policy determine paid leave; additional eligible leave may become LWP. Support configurable divisor options: calendar days in month, fixed 30, or actual working days. Formula is daily salary from the configured divisor and LWP deduction equals daily salary times LWP days. Do not deduct Sundays/holidays/weekly offs without applying policy. Half-day salary effect is configurable and transparent.

### 22. Manual Salary Adjustments

Support manual earnings (incentive, bonus, fuel/mobile/travel reimbursement, special/other) and deductions (advance, loan, penalty, attendance adjustment, other authorized recovery). Capture employee/period/type/amount/reason/remarks/actor/time. Keep immutable audit history; edits/reversals are allowed only before finalization and with permission.

### 23. Additional Statutory Payroll Components

Provide configurable EPF employee/employer, ESI, Professional Tax, TDS, and other statutory deduction fields, ceilings, exemptions, contribution rules, and effective dates. Do not enable them automatically or hardcode rates; authorized payroll administrators configure them.

### 24. Salary Calculator – Admin Portal

Selecting employee and period retrieves their CTC, salary components, attendance, paid/unpaid leave, holidays, weekly offs, and adjustments. Show each component, gross, LWP, other deductions/earnings, and net. Admin can preview/recalculate, adjust, add remarks, approve, lock, generate/download/share slip. Approval locks payroll; authorized reopening is audited.

### 25. Salary Slip Generation – PDF

Branded PDF includes company logo/name/address/contact/pay period; employee identity/designation/department/joining and optional PAN/UAN; calendar/working/off/holiday/present/paid/unpaid/payable days; earnings and deductions including applicable statutory and manual lines; gross/deductions/net/net-in-words; generation metadata, signatory, and digital verification reference. Keep bank details off the slip unless specifically required and authorized. PDF is printable/downloadable, stored in payroll history, admin-accessible, optionally email-shareable, and employee-accessible only for their own salary.

### 26. Payroll History and Reporting

Display employee-wise monthly payroll. Provide monthly summary, salary register, employee history, attendance/leave deduction, earnings/deductions, annual payroll, salary revision, adjustment, and department reports. Export PDF/Excel/CSV; filter employee, department, month, year, and status.

### 27. Employee Attendance and Leave Reports

Download daily/monthly/annual and employee-wise attendance, late, early, half-day, absent, leave-balance/application, CL accrual, sick-leave, and LWP reports.

### 28. Notification Management

Employee notifications include new/reassigned/reminded/overdue calls, leave decision, attendance reminder, location disabled, payroll/slip, and company announcements. Admin notifications include registrations/approvals, location, attendance exceptions, leave requests, completions/overdue calls, GPS synchronization failures, pending payroll, and critical system errors. Use mobile push and email for critical events.

### 29. Support and Email Management

All support-related email goes to Support@echelbee.in, including admin reset, employee account problems, location/GPS alerts, application errors, system failures, and support requests. Use professional branded HTML templates with subject, timestamp, relevant employee identity, and error reference; use a secure provider and delivery logs.

### 30. Customer Management

Maintain company/contact, mobile/email, GST, address/city/state/PIN/GPS, installed machine/serial/installation, warranty/AMC, prior service history, notes, and supporting documents. Admin can add/edit/search/export.

### 31. Reports and Analytics

Service analytics cover totals/status, resolution time, employee/customer complaints, repeat complaints, monthly trends. Employee analytics cover attendance, leave, service completion, response, travel, hours, and activity. GPS analytics cover routes, distance, customer visits, interruption, and disabled incidents. Payroll analytics cover cost, salary distribution, deductions, LWP, and department cost. Use interactive charts/tables/date filters/exports.

### 32. Offline Functionality

Previously downloaded assignments remain accessible offline. Queue remarks, images, attendance events, GPS, and service reports; save leave drafts. On reconnect synchronize automatically, avoid duplicate attendance/reports, preserve original timestamps, show sync state, and use secure local storage.

### 33. Admin Settings and Configuration

Central settings cover company identity/logo/address/contact/support email; office hours, workdays, Sunday/Saturday, grace, late/half-day/correction rules; CL/SL entitlements/accrual/carry-forward/approval/encashment/expiry/year; GPS interval/permissions/accuracy/alerts/notification limit/schedule; salary components/bases/divisor/payroll and credit dates/LWP/manual/statutory; and annual/branch/state holiday calendars. Changes must not require source edits and must be versioned/audited.

### 34. Audit Logging

Audit login/failures/password changes, employee registration/profile and salary changes, attendance corrections, leave decisions, GPS alerts, service-call changes, payroll calculations/adjustments/approvals, and salary-slip generation. Include actor, action, previous/new value, timestamp, and IP/device where available. Limit audit access to authorized administrators.

### 35. Security Requirements

Preserve HTTPS, secure password hashing, JWT, refresh rotation, RBAC, MFA readiness, rate limiting, SQL injection/XSS/CSRF defenses, secure uploads, sensitive-data encryption, session expiry, secure reset, device sessions, audit, backups, and disaster recovery. Personal/salary/location data are restricted; employees are isolated to their own records.

### 36. Database Design

Use normalized relational tables for the 30 specified entity groups, proper relationships/constraints/indexes/transactions, and historical records. Finalized payroll and historical attendance change only through authorized correction/reopening workflows.

### 37. Recommended Technology Stack

Preferred Flutter mobile (React Native alternative), React/Next.js/TypeScript admin with Material UI or equivalent, NestJS/Node/TypeScript backend (ASP.NET Core alternative), PostgreSQL, Redis/background jobs, Google Maps, Firebase Cloud Messaging, AWS S3 or equivalent object storage, JWT refresh rotation, Docker, NGINX, AWS/equivalent hosting, and GitHub Actions. Adjust providers where better supported while keeping modularity and maintainability. These provider selections are options subject to cost and policy decisions.

### 38. Future-Ready Modules

Keep extension seams for inventory, spare parts, assets, expenses, travel reimbursement, leave encashment, overtime, performance, customer/vendor portals, QR/barcodes, digital signatures, WhatsApp/SMS, ERP/SAP/Tally, AI service recommendations, predictive maintenance, machine history, and customer feedback. Do not build these into the initial phase without a separate scope decision.

### 39. User Interface and Design Requirements

Admin UI uses modern enterprise dashboard, responsive sidebar, professional data tables, interactive graphs, advanced filters, clear actions, confirmations, pagination, dark/light mode, notifications, and profile management. Mobile UI uses simple dashboard/navigation, large touch targets, attendance, service-call management, location indicator, leave, salary slip viewer, and sync indicator. Prioritize simple, uncluttered operation for nontechnical employees.

### 40. Development Phases

Preserve the seven ordered phases: foundation; field management; GPS; attendance/leave; payroll; analytics/reporting; testing/deployment. Detailed scope and phase gates appear in section 9 of this architecture.

### 41. Mandatory Business Logic Validation

Acceptance scenarios cover employee registration/approval/salary activation; GPS on/off/permission/network/restart/termination/background resume; weekday attendance, early checkout, Saturday including 2:31 PM, absence, leave, and holiday; CL accrual/use/carry-forward; SL credit and approval; payroll full/paid/unpaid leave/manual adjustments/salary revision/slip/lock. Independently verify expected values. These remain planned validation requirements, not test results.

### 42. Final Deliverables

The final program scope includes: functional admin portal, Android app, iOS-compatible app, backend APIs, PostgreSQL, schema/ER diagram, authentication/authorization, employee/service/GPS/location-alert/attendance/leave/holiday/salary/payroll/manual-adjustment/slip/history modules, analytics/reporting, email/push, offline sync, audit/security, API docs, deployment, backups, source code, testing documentation, and user/admin documentation. This architecture document is the first planning deliverable only.

### 43. Final Development Instructions

Build a real connected application; make every interaction functional; validate backend calculations; use no production mock data or hardcoded salaries/statistics; preserve history; validate payroll, leave, Saturday, and deduplicated location-alert behavior; isolate employee records; provide useful error/loading/empty/confirmation states; test before marking complete; and maintain modular code. Work module by module, test database/API/business behavior at each phase, fix regressions, and preserve one source of truth for employees, attendance, leave, GPS, salary, and payroll.

## 13. Closing architecture position

The proposed design preserves the master specification in a modular, centralized platform with Next.js administration, Flutter mobile clients, a NestJS API/worker, PostgreSQL as the system of record, and provider adapters for external services. The specification's exact operational policies and conflicting figures remain visible in the decisions register. Resolve the applicable decisions and complete the separate database/API designs before implementation begins.
