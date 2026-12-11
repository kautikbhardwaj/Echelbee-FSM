# Ech El Bee Field Management System
## API Design

**Company:** Ech El Bee Pixel 2 Paper  
**Requirements source:** MASTER_PROJECT_PROMPT.md (43 sections)  
**Architecture:** PROJECT_ARCHITECTURE.md  
**Data model:** DATABASE_DESIGN.md  
**Status:** API contract proposal; no backend code is included

## 1. Purpose and scope

This document defines the API boundary shared by the Next.js administration portal and Flutter employee application. The API is the only supported route to business data. It owns authentication, authorization, validation, state transitions, calculations, idempotency, audit records, and durable integration work.

The proposal uses versioned REST endpoints under `/api/v1`. Endpoint names and payload fields are logical contract candidates. Detailed OpenAPI schemas, exact validation limits, and final permission assignments must be set after the decisions in section 9 are resolved.

## 2. Contract conventions

### 2.1 Transport, identity, and versioning

- HTTPS is required in every deployed environment outside isolated local development.
- JSON request and response bodies use UTF-8. Uploads use the controlled file-upload flow in section 5.7.
- Flutter sends a short-lived bearer access token and rotates refresh credentials through the authentication endpoints.
- The browser portal uses a secure, HTTP-only session cookie. Cookie-authenticated writes require CSRF protection and same-site controls.
- Never accept a user, employee, role, approval actor, payroll amount, or privileged status from a request as proof of authority. Derive caller identity from the authenticated session.
- Timestamps use ISO 8601 with timezone information; responses return UTC instants. Business dates use ISO dates evaluated in the approved company timezone.
- Monetary values are decimal strings with an explicit currency code, avoiding floating-point interpretation in clients. Leave quantities retain calculation precision and may include a separately formatted display value.
- Incompatible contract changes use a new major API prefix. Compatible additions may be made within v1; removed or reinterpreted fields require a version change.

### 2.2 Common request headers

| Header | Use |
|---|---|
| Authorization | Bearer access token for mobile and supported API clients |
| X-Request-Id | Correlation identifier returned in responses and logs |
| Idempotency-Key | Required for retried commands that create a business effect |
| If-Match | Resource version/ETag for edits where a concurrent update must not be overwritten |
| Content-Type | application/json for normal requests; multipart/form-data only for an allowed upload flow |

The server generates event, audit, and delivery identifiers. Client-provided timestamps are evidence of device occurrence, not trusted server time.

### 2.3 Response and error conventions

Collection responses use a consistent envelope: items, nextCursor, pageSize, and optional total. Use cursor pagination for GPS, audit, notifications, service history, and other large/changing sets. Small reference lists may use bounded page-number pagination. Filters and sorts are allowlisted.

Errors include a stable code, safe user-facing message, requestId, optional fieldErrors, retryable flag, and optional safe details. Never reveal another employee's existence, salary, leave, GPS, or assignment through an error.

| HTTP status | Use |
|---|---|
| 400 | Malformed request or invalid command shape |
| 401 | Missing, invalid, expired, or revoked authentication |
| 403 | Authenticated caller lacks permission or record ownership |
| 404 | Missing resource or intentionally concealed resource |
| 409 | Business-state conflict, stale version, invalid transition, duplicate in-progress operation |
| 410 | Expired/used single-use token where revealing that state is safe |
| 413 | Upload/request exceeds configured size limit |
| 422 | Request is well-formed but violates business validation |
| 429 | Rate limit reached |
| 500/503 | Unexpected or temporary service failure with requestId |

Authentication and password-reset routes return generic responses to avoid account enumeration.

## 3. Resource and authorization model

The source roles are Super Admin, Admin, HR/Payroll Administrator, and Field Employee. Every route checks both role permission and record ownership.

| Capability | Super Admin | Admin | HR/Payroll | Field Employee |
|---|---|---|---|---|
| Company/operational settings | Full | Configured settings | Payroll/leave settings as assigned | Own approved preferences |
| Employee lifecycle | Full | Manage/approve by permission | Assigned HR fields | Register/read own permitted profile |
| Customer/service calls | Full | Operational access | Read if granted | Assigned calls and allowed customer details |
| GPS/location history | Full | Authorized monitoring | None unless granted | Own status/settings |
| Attendance | Full | Review/correct by permission | Review/correct by permission | Submit/read own records |
| Leave | Full | Review if authorized | Manage by permission | Apply/read own balance/history |
| Salary/payroll | Full | No implicit access | Explicit payroll permissions | Own approved data/slips only |
| Reports/exports | Full, audited | Operational reports by permission | HR/payroll reports by permission | No cross-employee reports |
| Audit logs | Restricted | Only if explicitly granted | Only if explicitly granted | None |

The detailed permission matrix remains an open decision. Salary, bank, tax identifiers, GPS history, and exports need specific permissions beyond general profile access. Support recovery actions require a designated support operator. Admin, Pramod Sharma, and Pramod are aliases for one authorized account; an alias is not proof of identity.

## 4. Endpoint catalogue

`Public` means no authenticated session is required; the endpoint remains rate-limited and returns safe data. Other routes require a permission and scope check.

### 4.1 Authentication and account recovery

| Method | Path | Access | Purpose |
|---|---|---|---|
| POST | `/auth/admin/sessions` | Public, admin login policy | Admin sign-in; aliases resolve to one user |
| POST | `/auth/employee/sessions` | Public, employee login policy | Employee app sign-in |
| POST | `/auth/sessions/refresh` | Valid refresh session | Rotate refresh credential and issue access credential |
| DELETE | `/auth/sessions/current` | Authenticated | End current session/device session |
| DELETE | `/auth/sessions` | Authenticated, self/session permission | Revoke current user's sessions |
| POST | `/auth/password/change` | Authenticated | Change password and satisfy first-login change |
| POST | `/auth/password-reset-requests` | Public, rate-limited | Request reset without disclosing account existence; employee link expires in 15 minutes |
| POST | `/auth/password-resets` | Public with valid token | Set new password and consume single-use token |
| POST | `/auth/admin-recovery-requests` | Public, rate-limited | Notify Support@echelbee.in about admin recovery |
| POST | `/admin/recovery-requests/{requestId}/issue-link` | Authorized support operator | Issue approved admin recovery link; role and expiry remain undecided |
| POST | `/auth/email-verification-requests` | Public/authenticated as applicable | Request verification |
| POST | `/auth/email-verifications` | Public with valid token | Confirm email ownership |
| GET | `/auth/me` | Authenticated | Minimal identity and permission summary |

The initial administrator credential is securely provisioned and never returned by an API. Password hashes, reset tokens, and refresh secrets never enter logs.

### 4.2 Employee registration and management

| Method | Path | Access | Purpose |
|---|---|---|---|
| POST | `/registrations` | Public, rate-limited | Submit required employee registration and photo reference |
| GET | `/admin/registrations` | Employee-approval permission | Search pending/historical registrations |
| GET | `/admin/registrations/{registrationId}` | Employee-approval permission | Review registration |
| POST | `/admin/registrations/{registrationId}/approve` | Employee-approval permission | Approve with actor and audit |
| POST | `/admin/registrations/{registrationId}/reject` | Employee-approval permission | Reject with reason |
| GET | `/admin/employees` | Employee-read permission | Search/filter employees |
| POST | `/admin/employees` | Employee-create permission | Create employee profile/invitation |
| GET | `/admin/employees/{employeeId}` | Employee-read permission | Read authorized profile and summary |
| PATCH | `/admin/employees/{employeeId}` | Employee-edit permission | Edit allowed fields with version check |
| POST | `/admin/employees/{employeeId}/activate` | Employee-activation permission | Activate account independently of payroll |
| POST | `/admin/employees/{employeeId}/deactivate` | Employee-activation permission | Deactivate and revoke sessions per policy |
| POST | `/admin/employees/{employeeId}/suspend` | Employee-suspension permission | Suspend with reason and audit |
| POST | `/admin/employees/{employeeId}/payroll-activation` | Payroll-setup permission | Set payroll eligibility after configuration |
| POST | `/admin/employees/{employeeId}/password-reset` | Account-support permission | Start reset without exposing a password |
| GET | `/me/profile` | Field Employee | Read own permitted profile |
| PATCH | `/me/profile` | Field Employee, field allowlist | Edit only permitted self-service fields |
| GET | `/me/devices` | Field Employee | Read own registered devices |
| DELETE | `/me/devices/{deviceId}` | Field Employee, ownership check | Revoke own device/session |

Required registration fields are full name, employee ID, personal email, mobile, department, designation, password/confirmation, and profile photo. Optional fields are emergency contact, address, birth/joining dates, and bank information. Employee ID issuance and duplicate handling remain open decisions.

### 4.3 Dashboard and activity

| Method | Path | Access | Purpose |
|---|---|---|---|
| GET | `/admin/dashboard/summary` | Dashboard permission | Employee, customer, call, attendance, leave, and payroll counts |
| GET | `/admin/dashboard/activity` | Activity-read permission | Recent employee/service activity |
| GET | `/admin/dashboard/widgets` | Dashboard permission | Map, calls, attendance, leave, performance, payroll, alerts, notifications |
| PUT | `/admin/dashboard/preferences` | Authenticated admin | Save caller's widget layout |
| GET | `/admin/employee-activity` | Activity-read permission | Filtered activity feed |

Dashboard metrics are computed from backend records, never hardcoded in production. Online/offline/location counts follow permissions and a configured freshness threshold.

### 4.4 Customers, equipment, and service calls

| Method | Path | Access | Purpose |
|---|---|---|---|
| GET/POST | `/admin/customers` | Customer read/create permission | Search or create customer |
| GET/PATCH | `/admin/customers/{customerId}` | Customer read/edit permission | Read/update customer with concurrency check |
| GET/POST | `/admin/customers/{customerId}/machines` | Customer read/edit permission | List or add installed machine |
| PATCH | `/admin/machines/{machineId}` | Customer-edit permission | Update equipment/warranty/AMC |
| GET/POST | `/admin/service-calls` | Call read/create permission | Search calls or create call |
| GET | `/service-calls/{serviceCallId}` | Admin permission or assigned employee | Read within ownership scope |
| PATCH | `/admin/service-calls/{serviceCallId}` | Call-edit permission | Edit permitted fields; completed edits are elevated/audited |
| POST | `/admin/service-calls/{serviceCallId}/assignments` | Assignment permission | Assign/reassign and queue notification |
| POST | `/service-calls/{serviceCallId}/accept` | Currently assigned employee | Accept assignment |
| POST | `/service-calls/{serviceCallId}/reject` | Currently assigned employee | Reject with required reason |
| POST | `/service-calls/{serviceCallId}/travel` | Currently assigned employee | Record travel state |
| POST | `/service-calls/{serviceCallId}/arrival` | Currently assigned employee | Record arrival |
| POST | `/service-calls/{serviceCallId}/work-start` | Currently assigned employee | Record work-in-progress |
| POST | `/service-calls/{serviceCallId}/pending` | Assigned employee | Record pending parts/customer approval and reason |
| POST | `/service-calls/{serviceCallId}/reports` | Currently assigned employee | Submit service report/evidence |
| POST | `/service-calls/{serviceCallId}/complete` | Currently assigned employee | Validate mandatory fields and submit completion |
| POST | `/admin/service-calls/{serviceCallId}/verify` | Verification permission | Verify report |
| POST | `/admin/service-calls/{serviceCallId}/close` | Closure permission | Close verified call |
| POST | `/admin/service-calls/{serviceCallId}/cancel` | Cancellation permission | Cancel with reason |
| GET | `/service-calls/{serviceCallId}/history` | Authorized call reader | Read assignment/status history |
| GET | `/me/service-calls` | Field Employee | List own assignments/history |

Status changes use explicit commands rather than arbitrary status PATCH. The server checks state, assignment, permission, mandatory fields, and idempotency, then writes state, history, audit, and notification intent together. The 12 source states remain distinct: New, Assigned, Accepted, Travelling, Reached Customer Location, Work in Progress, Pending Parts, Pending Customer Approval, Completed, Admin Verified, Closed, Cancelled.

### 4.5 GPS and location alerts

| Method | Path | Access | Purpose |
|---|---|---|---|
| POST | `/mobile/location-samples:batch` | Authenticated employee/device | Upload queued samples with capture times and sample IDs |
| GET | `/me/location/status` | Field Employee | Read own tracking/sync state and last successful timestamp |
| GET | `/admin/locations/latest` | Location-monitor permission | Read authorized live/last-known/stale states |
| GET | `/admin/employees/{employeeId}/locations` | Location-history permission | Read bounded location-history interval |
| GET | `/admin/employees/{employeeId}/routes` | Location-history permission | Read route points for selected dates |
| GET | `/admin/location-incidents` | Location-alert permission | Search confirmed incidents and other interruption types |
| GET | `/admin/location-incidents/{incidentId}` | Location-alert permission | Read incident and notification timeline |
| GET | `/me/location-incidents` | Field Employee | Read own status/incidents as policy allows |

Each batch response distinguishes accepted, duplicate, rejected, and retryable samples. Capture time and receipt time remain separate. A delayed offline point is never presented as live. Missing updates alone do not prove GPS was disabled.

The default collection interval is ten minutes, configurable by Admin, but OS restrictions can defer background work. The admin map labels last-known/stale/live state using an approved freshness threshold and separates confirmed disabled, permission revoked, network failure, and app/device unavailable.

### 4.6 Attendance, leave, and holidays

| Method | Path | Access | Purpose |
|---|---|---|---|
| POST | `/mobile/attendance-events` | Authenticated employee/device | Submit check-in/out event and location evidence |
| GET | `/me/attendance` | Field Employee | Read own attendance |
| GET | `/admin/attendance` | Attendance-read permission | Search by employee/date/status/department |
| GET | `/admin/attendance/{attendanceId}` | Attendance-read permission | Read daily result and event/correction history |
| POST | `/admin/attendance/{attendanceId}/corrections` | Attendance-correction permission | Correct with reason and audit |
| GET | `/admin/attendance/summary` | Attendance-read permission | Daily/monthly/annual summary |
| POST | `/me/leave-applications` | Field Employee | Apply for leave with reason/date range/document |
| GET | `/me/leave-applications` | Field Employee | Read own history |
| GET | `/me/leave-balance` | Field Employee | Read own leave balances |
| GET | `/admin/leave-applications` | Leave-review permission | Search requests |
| POST | `/admin/leave-applications/{applicationId}/approve` | Leave-approval permission | Approve and apply ledger/attendance effects atomically |
| POST | `/admin/leave-applications/{applicationId}/reject` | Leave-approval permission | Reject with reason |
| POST | `/admin/leave-applications/{applicationId}/cancel` | Leave-cancel permission | Cancel under policy and reverse effects where allowed |
| PATCH | `/admin/leave-applications/{applicationId}` | Leave-edit permission | Modify according to workflow; audit change |
| GET | `/admin/leave-balances` | Leave-read permission | Query employee/type balances |
| POST | `/admin/leave-balances/{employeeId}/adjustments` | Leave-adjustment permission | Correct balance with reason and ledger entry |
| GET/POST | `/admin/holiday-calendars` | Holiday read/admin permission | List/create annual calendar |
| POST | `/admin/holiday-calendars/{calendarId}/holidays` | Holiday-admin permission | Add holiday |
| PATCH/DELETE | `/admin/holidays/{holidayId}` | Holiday-admin permission | Edit/delete draft entries; preserve published history |
| POST | `/admin/holiday-calendars/{calendarId}/publish` | Holiday-publish permission | Publish versioned calendar |
| POST | `/admin/holiday-calendars/imports` | Holiday-admin permission | Start Excel import validation |
| GET | `/admin/holiday-calendars/imports/{importId}` | Holiday-admin permission | Read import status/errors |

Attendance events are immutable submissions; the server evaluates a daily aggregate using effective policy. Leave approval posts the decision and balance effects transactionally. Casual Leave starts at 13 days/year with monthly 13/12 accrual and no initial expiry; Sick Leave starts at seven days/year with separate configuration. The source's CL example arithmetic conflict is unresolved.

### 4.7 Compensation, payroll, and slips

| Method | Path | Access | Purpose |
|---|---|---|---|
| GET | `/admin/employees/{employeeId}/salary-structures` | Salary-read permission | Read authorized salary revisions |
| POST | `/admin/employees/{employeeId}/salary-revisions` | Salary-configure permission | Create individual salary revision/components |
| GET | `/admin/salary-component-templates` | Salary-configure permission | Read default component template |
| POST | `/admin/salary-revisions/{revisionId}/validate` | Salary-configure permission | Calculate allocation and unallocated/excess warnings |
| POST | `/admin/salary-revisions/{revisionId}/activate` | Salary-activate permission | Activate after validation/authorized confirmation |
| GET/POST | `/admin/payroll/runs` | Payroll read/process permission | List/create period run |
| GET | `/admin/payroll/runs/{runId}` | Payroll-read permission | Read run status and summary |
| POST | `/admin/payroll/runs/{runId}/records` | Payroll-process permission | Calculate selected employees/run scope |
| POST | `/admin/payroll/runs/{runId}/records/{recordId}/recalculate` | Payroll-process permission | Recalculate unlocked draft |
| GET | `/admin/payroll/runs/{runId}/records/{recordId}` | Payroll-read permission | Read lines and input snapshot |
| POST | `/admin/payroll/records/{recordId}/adjustments` | Payroll-adjustment permission | Add manual earning/deduction before lock |
| PATCH | `/admin/payroll/adjustments/{adjustmentId}` | Payroll-adjustment permission | Edit draft adjustment |
| POST | `/admin/payroll/adjustments/{adjustmentId}/reverse` | Payroll-adjustment permission | Reverse with reason before finalization |
| POST | `/admin/payroll/runs/{runId}/submit-for-approval` | Payroll-submit permission | Freeze review candidate |
| POST | `/admin/payroll/runs/{runId}/approve` | Payroll-approve permission | Approve and record actor/time |
| POST | `/admin/payroll/runs/{runId}/lock` | Payroll-lock permission | Lock approved results and queue slip generation |
| POST | `/admin/payroll/runs/{runId}/reopen` | Payroll-reopen permission | Reopen with mandatory reason and audit |
| GET | `/admin/payroll/records/{recordId}/salary-slip` | Salary-slip-read permission | Read/download authorized PDF |
| GET | `/me/salary-slips` | Field Employee | List own approved salary slips |
| GET | `/me/salary-slips/{slipId}` | Field Employee, ownership check | Download own slip only |
| POST | `/admin/payroll/records/{recordId}/salary-slip/email` | Salary-slip-share permission | Queue authorized email and record delivery |

All salary calculations use the employee's effective revision, approved attendance/leave, holidays, selected divisor, enabled statutory settings, and adjustments. The client cannot submit or edit calculated salary. Approval locks results; reopening is separate and audited.

### 4.8 Notifications, reports, settings, files, and audit

| Method | Path | Access | Purpose |
|---|---|---|---|
| GET | `/me/notifications` | Authenticated | Read caller's notifications |
| POST | `/me/notifications/{notificationId}/read` | Recipient only | Mark one read |
| POST | `/me/notifications/read-all` | Authenticated | Mark caller's items read |
| GET | `/admin/reports/{reportCode}` | Report-specific permission | Preview report or return metadata |
| POST | `/admin/report-exports` | Report/export permission | Queue PDF/Excel/CSV export |
| GET | `/admin/report-exports/{exportId}` | Request owner or report permission | Read status/download authorized output |
| GET | `/admin/settings` | Settings-read permission | Read effective settings |
| PATCH | `/admin/settings/{settingCode}` | Setting-specific permission | Create effective-dated setting version |
| GET | `/admin/audit-logs` | Audit-read permission | Search restricted audit history |
| POST | `/files/upload-sessions` | Authenticated, module permission | Create short-lived upload session with limits |
| POST | `/files/upload-sessions/{sessionId}/complete` | Upload owner | Verify upload and register metadata/checksum |
| GET | `/files/{fileId}` | Authorized owner/role | Stream file or issue short-lived download link |
| DELETE | `/files/{fileId}` | File-delete permission and policy | Delete only recoverable/unlinked content as allowed |
| GET | `/admin/email-deliveries` | Support/notification permission | Review redacted delivery status/errors |

Long-running exports/provider operations return 202 Accepted with an operation resource and status URL; do not hold a client request open for a large report or email delivery.

## 5. Workflow contracts

### 5.1 Registration and account lifecycle

1. Registration validates required fields and creates pending user/employee state plus email-verification intent.
2. A single-use verification token confirms email ownership.
3. An authorized admin approves or rejects. Approval, account activation, and payroll activation are separate transitions.
4. Salary configuration and validation precede payroll eligibility.
5. Notifications are queued asynchronously with delivery status.

### 5.2 Service-call commands

Accept/reject, travel, arrival, work-start, pending reason, completion, verification, closure, reassignment, and cancellation are explicit commands. Each command verifies role, assignment, current state, mandatory evidence, and resource version; it then commits state, history, audit, and notification intent. Completed-call edits require elevated authorization and preserve prior data.

### 5.3 Mobile offline sync

Each queued mobile event includes client event ID, device, original event time, event type, payload, and idempotency key. The API returns accepted, duplicate, conflict, invalid, and retryable outcomes. A retry with the same key and content cannot duplicate attendance, service reports, leave requests, GPS samples, or notifications. Reuse of a key with different content returns a conflict.

Attendance and GPS results preserve capture time and server receipt time. Stale assignments, revoked accounts, invalid event order, and attendance conflicts require clear review rather than silent overwrite. Offline leave drafts are not approved until server processing succeeds.

### 5.4 Location incidents

The location API records device-observed state distinctly: confirmed GPS disabled, permission revoked, network unavailable, stale/no update, OS/app suspension, or current sample. A confirmed continuous disabled incident sends the three source-prescribed push messages at configured intervals and one support email after the third notification. Restoration closes that incident; a later event creates a new one. Exact timing and observation criteria remain open.

### 5.5 Payroll

Preview/calculation returns line-by-line results, inputs, divisor, policy versions, and warnings. Submission for approval, approval, lock, and reopen are different actions. Final records are immutable under ordinary edits. Reopening requires a separate permission and reason and retains the earlier state.

The source's CTC/gross semantics, percentage bases, residual handling, rounding, attendance cutoff, paid-leave ordering, divisor choice, and statutory configuration remain unresolved. The API must show validation warnings and prevent finalization where a required configuration is invalid.

### 5.6 Files

The client requests an upload session with intended module, owner, name, media type, and size. The API authorizes the owner, issues a time-limited upload target or accepts bounded content, verifies size/checksum, and registers private metadata. Typed relations attach files to profiles, customers, calls, leave, or payroll. Download rechecks authorization each time.

## 6. Concurrency, retries, and idempotency

- Require Idempotency-Key for retryable create/effect commands, including mobile sync, status changes, leave submissions, payroll calculations/adjustments, and export jobs.
- Bind the key to authenticated user/device, command, and request fingerprint. Same key with changed content returns 409.
- Use resource versions/ETags on concurrent edits. Stale writes return 409 and require reload/review.
- Prevent retry from duplicating notification/email effects, attendance, accrual, reports, or payroll records.
- Workers keep delivery deduplication keys and attempt history. Provider success followed by a lost response must not cause uncontrolled duplicate messages.
- Preserve client event time, server receipt time, and processing time separately where they answer different questions.

## 7. Security, privacy, and observability

- Authenticate all routes except narrowly scoped registration, verification, login, and recovery.
- Apply role and ownership checks on every resource read/write; changing an identifier must not expose another employee's data.
- Rate-limit login, reset, verification, registration, GPS ingestion, search, and exports.
- Use generic reset responses and single-use tokens. Employee reset expiry is 15 minutes; Admin reset expiry and support authorization remain open.
- Use secure browser cookies with CSRF protection and OS-protected mobile credentials. Support session rotation, revocation, and device/session management.
- Never return hashes, raw tokens, provider secrets, private storage keys, or unauthorized bank/tax/salary data.
- Validate request bodies, file types/sizes, filters, and export ranges. Reauthorize report results and downloads.
- Redact secrets, complete salary payloads, and unnecessary GPS data from logs. Propagate request IDs and safe error codes.
- Track source-required security and business changes in audit records. Sensitive reads/exports are logged according to approved policy.
- Monitor request errors/latency, auth failures, outbox backlog, queue retries, failed GPS sync, email/push delivery, file processing, export status, and payroll failures.

## 8. Integration and background processing

Business writes that require external work create an outbox event in the same database transaction. Workers dispatch push notifications, emails, PDF generation, exports, and file processing after commit. Delivery attempts and failures are recorded separately from the business record.

Adapters isolate email/SMTP, push notifications, maps/geocoding/directions, private object storage, and PDF/Excel/CSV generation. All support-related email goes to Support@echelbee.in. Delivery records include recipient, subject/template version, timestamp, status, and safe error reference. Passwords and reset tokens never enter delivery logs. Provider credentials belong in environment secret storage, not application settings.

Map tiles/directions, provider quotas, push/email credentials, storage pricing, and production hosting remain provider decisions. Local development should work without paid external integrations.

## 9. Open API decisions

| Decision | API impact |
|---|---|
| Action-level permission matrix and payroll separation of duties | Route authorization |
| Support recovery role and Admin reset expiry | Admin reset workflow |
| Employee ID/duplicate/email verification rules | Registration schema and validation |
| Timezone, currency, locale, payroll year/cutoff | Date and monetary contract |
| GPS windows, freshness, reminder timing and confirmed-disable criteria | Location states and alert APIs |
| Attendance shifts, geofence/accuracy and offline trust | Event validation/conflicts |
| CL precision example, SL policy, leave increments/counting | Leave response and calculations |
| Salary component bases, residual, divisor, rounding/statutory setup | Payroll previews and finalization |
| Production map/email/push/storage providers | Credentials and delivery semantics |
| Realtime mechanism and freshness target | Dashboard/map update contract |
| Scale, payload/page/upload/export limits | Quotas and pagination |
| Supported mobile OS/device matrix | Registration and sync compatibility |

Resolve these with the architecture and database decision registers before endpoint schemas are frozen.

## 10. Implementation acceptance criteria

The later implementation must show that:

- Every endpoint has a documented purpose, permission, ownership rule, request shape, response, and error set.
- Employees cannot access another employee's profile, assignment, attendance, leave, location, or salary by changing an ID.
- Admin aliases resolve to one identity; reset does not leak account existence or token values.
- Service-call commands enforce the source state flow and preserve history.
- Offline retries do not duplicate business effects.
- Location results distinguish live/last-known/stale and confirmed disablement from other interruptions.
- Leave, attendance, and payroll calculations are server-owned and identify source/policy versions.
- Locked payroll requires authorized reopening and recorded reason for change.
- Exports, files, and salary slips recheck permissions.
- Provider failures remain visible and retryable without losing the business transaction.

These are future acceptance requirements, not test results. This document includes no backend code or live API operations.

## 11. Status and next planning document

This document defines the proposed API contract and endpoint map. It does not include backend implementation or generated OpenAPI artifacts. The next planning deliverable in sequence is DEVELOPMENT_ROADMAP.md.
