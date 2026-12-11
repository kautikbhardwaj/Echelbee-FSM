# Ech El Bee Field Management System
## Database Design

**Company:** Ech El Bee Pixel 2 Paper  
**Authoritative requirements:** MASTER_PROJECT_PROMPT.md (43 sections)  
**Architecture baseline:** PROJECT_ARCHITECTURE.md  
**Status:** Logical database design for review; no migrations or application implementation are included

## 1. Purpose and authority

This document defines a PostgreSQL logical data model for the Ech El Bee Field Management System (FMS). It covers identity and access, employee records, customers and equipment, service calls, GPS history and alerts, attendance, leave, holidays, employee-specific compensation, payroll, notifications, files, settings, reports, and audit history.

The 43-section master specification remains authoritative. The model preserves its required entity groups and historical-record rules. It adds supporting entities for authentication sessions, status history, files, offline idempotency, durable notification dispatch, and effective-dated policies. These support the stated requirements and do not create new business policy.

This is a schema blueprint, not executable DDL. Exact field limits, indexes, migrations, and deployment sizing should be finalized during implementation after the open decisions in section 11 are approved.

## 2. Data design principles

1. **One source of truth:** PostgreSQL is authoritative. The web portal and mobile app access data only through the backend API.
2. **Normalized operational records:** Store employees, customers, machines, service calls, attendance, leave, salary revisions, payroll, and access control as relational entities with foreign keys.
3. **History is retained:** Attendance corrections, service-call transitions, leave transactions, salary revisions, adjustments, payroll approvals/reopenings, and audit events are represented as history, not destructive overwrites.
4. **Effective dates are explicit:** Attendance, leave, salary, holiday, GPS, and payroll policies are versioned or time-bounded so historical results can be explained.
5. **Exact numeric values:** Use PostgreSQL NUMERIC for currency and leave quantities. Avoid binary floating-point for money and balances. Round only where the approved policy requires rounding.
6. **Separate identity from employment:** A login account and an employee profile are related but not interchangeable. Administrator accounts do not require an employee profile; a pending employee profile may exist before activation.
7. **Private file content stays outside relational rows:** Store file metadata and authorization links in PostgreSQL; keep image, video, document, and PDF bytes in private file storage.
8. **Queue state is durable:** A database outbox records committed work before a worker dispatches it. Redis is not the record of business intent.
9. **Access is enforced at each read/write:** Role permissions are combined with employee ownership and module-level rules in the API.
10. **No generic soft-delete for immutable records:** Deactivate employees and accounts; preserve historical rows. Use soft deletion only for mutable master data where the approved business policy calls for recoverability.

## 3. PostgreSQL conventions

| Concern | Proposed convention |
|---|---|
| Primary keys | UUID identifiers for externally referenced records. Internal sequential keys may be considered only for high-volume partitions after measurement. |
| Foreign keys | Explicit references with restrictive deletion behavior for records that have history or payroll impact. Avoid cascading deletion through employee, customer, payroll, and audit history. |
| Timestamps | Store event and audit timestamps as timestamptz in UTC. Keep business dates as date values and derive them using the approved company timezone. |
| Money | NUMERIC with explicit scale, accompanied by currency code at payroll-period or company level. Source references rupees; INR is a reasonable inference but requires confirmation. |
| Leave quantities | NUMERIC with enough fractional scale to retain accrual calculations. The accrual service must calculate the cumulative entitlement from the ratio and credit count, not repeatedly round the displayed 1.08. |
| Coordinates | Numeric latitude and longitude with bounds checks; retain accuracy and capture time. Never treat a stale point as live. |
| Statuses | Controlled stable codes with database constraints or lookup tables where the set is administrator-configurable. Preserve historical status values. |
| JSON fields | Use JSONB only for validated, versioned policy payloads or calculation snapshots. Operational relationships and searchable fields remain typed columns. |
| Metadata | Mutable tables may carry created_at/updated_at and actor references where useful. Append-only event/ledger tables need event timestamps and actor data but not mutable update timestamps. |
| Secrets | Never store plaintext passwords, reset tokens, refresh tokens, API keys, or provider credentials. Store password hashes and token hashes where persistence is required; place service credentials in deployment secret storage. |

## 4. Entity relationship overview

The diagram shows principal relationships. Supporting entities such as status histories, role mappings, file metadata, delivery attempts, and outbox records are detailed below.

~~~mermaid
erDiagram
  USERS ||--o| EMPLOYEES : linked_account
  USERS ||--o{ USER_ROLES : receives
  ROLES ||--o{ USER_ROLES : assigned
  ROLES ||--o{ ROLE_PERMISSIONS : grants
  PERMISSIONS ||--o{ ROLE_PERMISSIONS : included
  USERS ||--o{ LOGIN_ALIASES : may_use
  EMPLOYEES ||--o{ EMPLOYEE_DEVICES : uses
  CUSTOMERS ||--o{ CUSTOMER_MACHINES : owns
  CUSTOMERS ||--o{ SERVICE_CALLS : requests
  CUSTOMER_MACHINES ||--o{ SERVICE_CALLS : concerns
  SERVICE_CALLS ||--o{ SERVICE_CALL_ASSIGNMENTS : assignment_history
  EMPLOYEES ||--o{ SERVICE_CALL_ASSIGNMENTS : assigned
  SERVICE_CALLS ||--o{ SERVICE_CALL_STATUS_HISTORY : transitions
  SERVICE_CALLS ||--o{ SERVICE_CALL_REPORTS : reported
  EMPLOYEES ||--o{ ATTENDANCE_EVENTS : submits
  EMPLOYEES ||--o{ ATTENDANCE : has_days
  ATTENDANCE ||--o{ ATTENDANCE_CORRECTIONS : corrected
  EMPLOYEES ||--o{ LEAVE_APPLICATIONS : requests
  LEAVE_TYPES ||--o{ LEAVE_APPLICATIONS : classifies
  EMPLOYEES ||--o{ LEAVE_TRANSACTIONS : balance_ledger
  EMPLOYEES ||--o{ GPS_LOCATION_HISTORY : reports
  EMPLOYEES ||--o{ LOCATION_INCIDENTS : has
  EMPLOYEES ||--o{ SALARY_STRUCTURES : assigned
  SALARY_STRUCTURES ||--o{ SALARY_REVISIONS : versions
  SALARY_REVISIONS ||--o{ SALARY_COMPONENTS : defines
  PAYROLL_RUNS ||--o{ PAYROLL_RECORDS : contains
  EMPLOYEES ||--o{ PAYROLL_RECORDS : paid
  PAYROLL_RECORDS ||--o{ PAYROLL_EARNINGS : includes
  PAYROLL_RECORDS ||--o{ PAYROLL_DEDUCTIONS : includes
  PAYROLL_RECORDS ||--o{ PAYROLL_ADJUSTMENTS : snapshots
  PAYROLL_RECORDS ||--o| SALARY_SLIPS : produces
  USERS ||--o{ AUDIT_LOGS : acts
  USERS ||--o{ NOTIFICATIONS : receives
~~~

## 5. Logical table catalogue

### 5.1 Identity, roles, and employee records

#### users

Authentication and account state. It is not the employee's complete HR profile.

- **Key fields:** id, login_email, normalized_login_email, password_hash, account_status, email_verified_at, force_password_change, last_login_at, created_at, updated_at.
- **Constraints:** unique normalized login email where applicable; password hash required for password-authenticated accounts; account status restricted to pending, active, inactive, or suspended.
- **Notes:** An administrator may have a user record without an employee. Authentication state and employment state are separate.

#### employees

Company employee profile and employment status.

- **Key fields:** id, user_id (nullable unique link), employee_code, full_name, personal_email, mobile_number, department_id, designation_id, branch_id, date_of_joining, employment_status, account_review_status, payroll_activation_status, profile_file_id, created_at, updated_at.
- **Constraints:** employee_code unique after the company confirms its issuance rules; at most one employee profile per user; status values constrained.
- **Notes:** Fields that appear in the source employee profile—photo, ID, name, contact, department, designation, joining date, employment/account status—are represented. Device, attendance, leave, service, location, salary, and payroll histories are related records, not duplicated columns.

#### employee_private_data

Restricted optional employee data, separate from general profile reads.

- **Key fields:** employee_id, emergency_contact, address, date_of_birth, bank fields, protected/ encrypted values, updated_by, updated_at.
- **Constraints:** one row per employee; access restricted to specifically authorized users.
- **Notes:** Bank information must not be exposed to general administrators or salary slips by default. Select field-level encryption and key management before production.

#### employee_tax_identifiers

Optional identifiers used only when configured for payroll slips/compliance.

- **Key fields:** employee_id, PAN reference, UAN reference, encrypted values, effective dates, updated_by.
- **Constraints:** at most one active value of each identifier per employee where policy requires.
- **Notes:** PAN and UAN are optional in the specification. Do not collect them as mandatory registration fields.

#### departments, designations, and branches

Small reference entities for organization structure and branch-scoped settings.

- **Key fields:** id, code, name, active status, effective dates, audit metadata.
- **Constraints:** code/name uniqueness within the applicable company scope.
- **Notes:** These enable assignment filters, branch/state holiday applicability, and reports. The actual company structure is unresolved.

#### roles, permissions, user_roles, role_permissions

RBAC dictionary and assignments.

- **roles:** id, stable role_code, display_name, description, system_role flag, active status.
- **permissions:** id, permission_code, module, action, description.
- **user_roles:** user_id, role_id, assigned_by, assigned_at, effective dates.
- **role_permissions:** role_id, permission_id.
- **Constraints:** unique role_code and permission_code; unique user-role and role-permission pairs; effective date validity.
- **Seed roles:** Super Admin, Admin, HR/Payroll Administrator, Field Employee. The full permission matrix is a separate approval decision.

#### login_aliases

Maps alternate login names to one canonical account.

- **Key fields:** id, user_id, alias_normalized, alias_display, active, created_by, created_at.
- **Constraints:** unique normalized alias and no alias pointing to multiple users.
- **Notes:** The source requires Admin, Pramod Sharma, and Pramod to resolve to the same authorized Admin account. Alias matching is not proof of identity; normal password/session checks still apply.

#### auth_sessions and password_reset_requests

Session rotation/revocation and single-use reset workflow.

- **auth_sessions:** id, user_id, refresh_token_hash, device_id where applicable, issued_at, expires_at, rotated_at, revoked_at, last_used_at, request metadata.
- **password_reset_requests:** id, user_id, token_hash, requested_at, expires_at, used_at, invalidated_at, request channel, support workflow state.
- **Constraints:** token hashes are unique while active; reset token use is single-use; expiry and revocation checked server-side.
- **Notes:** Employee reset expiry is 15 minutes. The Admin reset expiry is not specified. Never store raw reset/refresh tokens.

#### employee_devices

Registered mobile devices and app metadata.

- **Key fields:** id, employee_id, device_identifier_hash, model, operating_system, OS version, app_version, push_token encrypted/protected, last_seen_at, status, enrolled_at, revoked_at.
- **Constraints:** device identifier uniqueness within policy scope; revoked devices cannot authenticate or submit new events.
- **Notes:** Use only necessary device metadata. Define device/session limits and push-token lifecycle before release.

### 5.2 Customers, machines, and field operations

#### customers

Customer organization/contact and address record.

- **Key fields:** id, company_name, contact_person, mobile_number, email, GST number, address, city, state, PIN code, latitude/longitude, notes, status, created_at, updated_at.
- **Constraints:** optional validated GST/contact formats according to approved policy; avoid enforcing uniqueness until company data rules are confirmed.
- **Notes:** Includes customer details, location, notes, and exportable fields required by the source.

#### customer_machines

Equipment installed at a customer site.

- **Key fields:** id, customer_id, machine/equipment type, serial_number, installation_date, warranty status/start/end, AMC details, active status, notes.
- **Constraints:** customer foreign key; serial-number uniqueness scope to be selected; preserve replaced or retired equipment for service history.

#### service_calls

Current service-call aggregate.

- **Key fields:** id, service_call_number, customer_id, customer_machine_id, complaint_description, complaint_category, priority, expected_completion_at, current_status, current_assignee reference or derived assignment, admin_remarks, created_by, created_at, updated_at, closed_at.
- **Historical snapshots:** customer company/contact/address/email/phone and machine identifiers as needed to preserve the context that applied when the call was created.
- **Constraints:** unique service-call number; valid status and priority; due date and customer references validated.
- **Notes:** Include required source fields for customer, contacts, address/GPS, equipment/serial/installation/warranty, complaint/category/priority, expected completion, supporting media, assigned employee, and remarks. Attachments are linked through file tables.

#### service_call_assignments

Assignment and reassignment history.

- **Key fields:** id, service_call_id, employee_id, assigned_by, assigned_at, accepted/rejected time, rejection reason, ended_at, end_reason, active flag.
- **Constraints:** one active assignment per service call under the source's singular-assignee baseline; no overlapping active assignments. If multiple technicians are required, that policy must change before schema finalization.

#### service_call_status_history

Append-only state transition history.

- **Key fields:** id, service_call_id, from_status, to_status, changed_by, changed_at, reason, source_device_id, idempotency reference.
- **Constraints:** allowed transitions are checked by the service layer and audited; valid status codes include all 12 source states.
- **Notes:** Do not overwrite past states. Completed, Admin Verified, Closed, and Cancelled remain distinct states.

#### service_call_reports

Employee-submitted service report and completion evidence.

- **Key fields:** id, service_call_id, assignment_id, employee_id, report_text/structured findings, work_started_at, work_completed_at, parts/pending reason, customer approval/signature file reference, submitted_at, verified_by, verified_at.
- **Constraints:** report is linked to the assignment and service call; completion requirements are checked before status moves to Completed.
- **Notes:** Keep report revisions or corrections attributable; preserve the report used by admin verification.

### 5.3 File metadata and attachments

#### file_objects

Private metadata for uploaded and generated files.

- **Key fields:** id, storage_provider, object_key, original_filename, media_type, size_bytes, checksum, uploaded_by, uploaded_at, scan_status, file_category, retention_class, deleted_at where recoverable deletion applies.
- **Constraints:** unique object key; allowed media type/size checked by API; storage key is never exposed as public access.
- **Notes:** Contains metadata for profile photos, customer documents, service-call images/videos, report attachments, supporting leave documents, and salary-slip PDFs.

#### service_call_files, customer_files, employee_files, leave_application_files, payroll_files

Typed relationship tables join a file to its owning record.

- **Key fields:** owner id, file_object_id, category, created_at.
- **Constraints:** both foreign keys required; uniqueness prevents duplicate attachment links.
- **Notes:** Use separate typed tables instead of an unconstrained polymorphic owner_id so foreign-key integrity and access checks remain possible.

### 5.4 Location tracking and incidents

#### gps_location_history

Append-only location observations, including delayed/offline uploads.

- **Key fields:** id, employee_id, device_id, client_sample_id, latitude, longitude, accuracy_meters, captured_at, received_at, battery_percent, network_status, location_services_status, movement_status, speed, provider/permission observation.
- **Constraints:** unique device_id + client_sample_id for idempotency; coordinate bounds; valid accuracy/battery ranges; captured_at retained separately from received_at.
- **Indexes:** employee_id + captured_at; optionally time partitioned after volume/retention are known.
- **Notes:** A location record reports what the device supplied. It does not establish that the employee is currently online or prove a service visit on its own.

#### location_incidents

One record per continuous confirmed location-disabled incident.

- **Key fields:** id, employee_id, device_id, incident_status, confirmed_disabled_at, last_confirmed_enabled_at, last_successful_location_at, last_known_location_id, restored_at, closed_at, evidence/source, duration summary.
- **Constraints:** at most one open confirmed-disabled incident per employee/device under the chosen policy; later disabling after closure creates a new row.
- **Notes:** Missing updates, app termination, network failure, and permission revocation use distinct observation categories and do not automatically become confirmed-disabled incidents.

#### location_incident_notifications

Delivery accounting per incident.

- **Key fields:** id, incident_id, notification_number, message_code, recipient/device, queued_at, sent_at, delivery status, provider reference, failure reason.
- **Constraints:** notification_number 1–3 unique per incident; at most one support email per continuous incident after the third employee notification.
- **Notes:** Actual send times and retry attempts are retained. Reminder intervals and provider receipts remain policy/provider decisions.

### 5.5 Attendance, leave, and holidays

#### attendance_events

Immutable raw check-in/check-out submissions from mobile clients.

- **Key fields:** id, employee_id, device_id, client_event_id, event_type, occurred_at, received_at, captured_latitude/longitude/accuracy, device metadata reference, client timezone offset, sync state.
- **Constraints:** unique device/client_event_id; valid event type; one event is not silently overwritten by a retry.
- **Notes:** Store original event time separately from server receipt time to support offline sync and investigation.

#### attendance

Daily evaluated attendance record.

- **Key fields:** id, employee_id, work_date, first_check_in_at, last_check_out_at, total_working_minutes, check-in/out location references, status, policy_version_id, evaluation state, approved_at, approved_by, remarks.
- **Constraints:** unique employee_id + work_date under the current one-day-record model; attendance status constrained to the source list; check-out cannot precede check-in without an explicit correction path.
- **Statuses:** Present, Absent, Half Day, Late, Early Exit, Paid Leave, Sick Leave, Casual Leave, Leave Without Pay, Holiday, Weekly Off, Official Duty, Work From Field.
- **Notes:** Whether multiple shifts/check-in pairs need first-class representation is unresolved; raw events preserve the evidence either way.

#### attendance_corrections

Authorized correction history.

- **Key fields:** id, attendance_id, previous_values, corrected_values, reason, corrected_by, corrected_at, approval fields if required.
- **Constraints:** non-empty reason; actor permission required; immutable after recording.
- **Notes:** Before/after payload excludes secrets and preserves the audit event.

#### leave_types

Policy identity for Casual Leave, Sick Leave, and future configured types.

- **Key fields:** id, code, name, annual_entitlement, accrual frequency/formula reference, paid flag, carry-forward/cap/expiry/encashment settings, effective dates, active status.
- **Constraints:** unique code; configuration versioned; policy values validated.
- **Notes:** CL and SL rules are different. CL starts at 13 days/year, monthly 13/12 credit, carry-forward across months/years, no automatic expiry. SL starts at seven days/year with separately configurable behavior.

#### leave_applications

Employee request and approval workflow.

- **Key fields:** id, employee_id, leave_type_id, start_date, end_date, requested_days, reason, applied_at, status, decided_by, decided_at, decision_reason, cancellation fields, policy_version_id.
- **Constraints:** valid date range and positive day count; status transitions controlled; request idempotency for offline retry.
- **Notes:** Supporting documents use leave_application_files. Approval/rejection/cancellation/modification are attributable.

#### leave_transactions

Authoritative append-only leave balance ledger.

- **Key fields:** id, employee_id, leave_type_id, transaction_type, amount_days, effective_date, source_type/source_id, reason, created_by, created_at, reversal_of_id, policy_version_id.
- **Transaction types:** accrual, approved usage, adjustment, reversal, encashment, expiry only if enabled, and carry-forward where represented explicitly.
- **Constraints:** unique source/type idempotency; reversal references original; no deletion of posted transactions.
- **Notes:** The displayed balance is derived from the ledger or a reconciled projection. Monthly CL accrual calculations must retain precision; do not round the source's repeating 13/12 amount to 1.08 in storage.

#### holiday_calendars and holidays

Versioned holiday calendar and its entries.

- **holiday_calendars:** id, name/year, branch/department scope, status (draft/published/retired), version, published_by, published_at.
- **holidays:** id, calendar_id, holiday_name, holiday_date, description, applicable location, category, optional/mandatory flag.
- **Constraints:** valid calendar/date, scoped duplicate checks, published calendars immutable for historical interpretation.
- **Notes:** New annual calendars do not rewrite old years. Import/export supports Excel as a file workflow.

### 5.6 Salary structures and payroll

#### salary_structures

Employee-specific compensation relationship and activation.

- **Key fields:** id, employee_id, currency_code, structure_status, payroll_activation_status, created_by, created_at.
- **Constraints:** no shared salary structure is assigned implicitly to another employee; employee eligibility must be explicit.

#### salary_revisions

Effective-dated snapshots of an employee's compensation.

- **Key fields:** id, salary_structure_id, revision_number, annual_ctc, monthly_ctc, monthly_gross, effective_from, effective_to, revision_date, status, configured_by, approved_by, created_at.
- **Constraints:** non-overlapping active effective periods per employee; amounts non-negative unless policy explicitly permits correction records; revisions are retained.
- **Notes:** Prior approved payroll remains tied to its captured revision and is not recomputed automatically.

#### salary_components

Component lines belonging to one salary revision.

- **Key fields:** id, salary_revision_id, component_code/name, component_type, calculation_basis, percentage_value, fixed_amount, frequency, tax_classification, effective dates, active flag, ordering.
- **Component types/bases:** fixed monthly, fixed annual, percentage of annual CTC, monthly CTC, Basic, or another configured component.
- **Constraints:** component type requires the matching amount/basis fields; percentage/fixed values are validated; dependencies between components must be acyclic.
- **Default template values:** Basic 25.97%; HRA 16.29%; Special Allowance 29.86%; Uniform ₹1,000 fixed; Medical ₹1,000 fixed; Conveyance 7.28%; Communication ₹1,000 fixed; Value Added Recognition 15.62%.
- **Notes:** The source percentage total is 95.02% before three fixed allowances. Store computed allocation and unallocated/excess amount in validation results; do not invent a balancing component.

#### payroll_runs

One processing run for a selected payroll period and policy version.

- **Key fields:** id, period_start, period_end, period_label, currency_code, run_status, divisor_policy, policy_version_id, created_by, created_at, calculated_at, approved_by, approved_at, locked_at, reopened_by, reopened_at, reopening_reason.
- **Statuses:** draft, calculating, calculated, pending approval, approved/locked, reopened, cancelled, as approved by the workflow.
- **Constraints:** prevent duplicate active finalized runs for the same scope/period; reopening requires a permission and reason.
- **Notes:** The company-level payroll divisor is one of calendar days in month, fixed 30, or actual working days, selected by policy.

#### payroll_records

Employee result within a payroll run.

- **Key fields:** id, payroll_run_id, employee_id, salary_revision_id, payroll_status, total calendar days, working days, weekly offs, public holidays, present days, paid CL/SL/other leave, LWP, half days, payable days, gross earnings, total deductions, net payable, calculation snapshot, calculated_at, approval fields.
- **Constraints:** unique payroll_run_id + employee_id; money uses NUMERIC; locked records cannot be changed except through the audited reopening flow.
- **Snapshot:** store the component values, attendance/leave/holiday source references, divisor, effective settings, rounding decisions, and result inputs used in calculation.
- **Notes:** Avoid storing only an opaque snapshot. Earnings, deductions, and source references remain queryable in related line tables.

#### payroll_earnings and payroll_deductions

Calculated payroll lines.

- **Key fields:** id, payroll_record_id, component_code/name, source_type/source_id, amount, quantity/rate where applicable, taxable/statutory classification, calculation explanation.
- **Constraints:** exact monetary amount; line total reconciles to payroll_record gross/deductions; preserve source linkage.
- **Notes:** Include default salary components, manual earnings, LWP and other deductions, and optional EPF/ESI/Professional Tax/TDS only when configured and enabled.

#### payroll_adjustments

Manual earning/deduction before finalization.

- **Key fields:** id, employee_id, payroll_period, payroll_record_id when attached, adjustment_type, amount, reason, remarks, added_by, added_at, status, edited_by/at, reversal_of_id.
- **Constraints:** edits/reversals allowed only before payroll finalization and with permission; final payroll stores a snapshot of included adjustments.
- **Types:** performance incentive, bonus, fuel/mobile/travel reimbursement, special/other earnings, advance/loan recovery, penalty, attendance adjustment, other authorized deduction.
- **Notes:** The source requires immutable audit history even when an adjustment is editable before finalization. Preserve change events in audit rather than erasing prior values.

#### salary_slips

Generated PDF metadata and employee/payroll link.

- **Key fields:** id, payroll_record_id, file_object_id, generated_at, generated_by, verification_reference, template_version, email/share status.
- **Constraints:** slip belongs to an approved payroll record; one current issued slip per payroll record unless versioned replacement policy allows reissue; access checks verify employee ownership.
- **Notes:** PDF includes company/employee/pay-period, attendance summary, earnings, deductions, gross, net, net-in-words, generation/signatory/verification details. PAN/UAN only when configured; bank details excluded unless authorized.

### 5.7 Notifications, email, settings, audit, and reporting

#### notifications

In-app/mobile notification intent and status.

- **Key fields:** id, recipient_user_id or employee_id, notification_type, title/body template code, related_entity type/id, created_at, read_at, priority, deduplication_key.
- **Constraints:** deduplication key prevents repeated effects for the same event; notification content is rendered from approved templates.

#### notification_deliveries and email_logs

Provider-specific send attempts and outcomes.

- **Key fields:** id, notification_id, channel, recipient reference, provider, queued_at, attempted_at, delivered_at, status, retry_count, provider_message_id, error_code/reference.
- **Email-specific fields:** to address, subject/template version, delivery status, redacted payload metadata.
- **Constraints:** never persist password/reset token plaintext or sensitive information not needed for delivery audit.
- **Notes:** Support-related emails target Support@echelbee.in. Location incident email is sent once after the third reminder for each continuous confirmed incident.

#### notification_templates

Versioned templates for push and email messages.

- **Key fields:** id, template_code, channel, locale, subject, body, version, active status, updated_by, updated_at.
- **Notes:** Preserve the three location-disabled message texts specified in the master document. Template changes are controlled and auditable.

#### application_settings and policy_versions

Central company settings and effective-dated policy snapshots.

- **Key fields:** id, setting_code, scope (company/branch/department), value payload, version, effective_from/to, updated_by, updated_at; policy_versions stores immutable version identity and digest.
- **Setting groups:** company/branding, attendance, leave, GPS, payroll, holidays, notification and support configuration.
- **Constraints:** values are validated per setting_code; effective periods do not overlap unexpectedly; published/used versions remain historically readable.
- **Notes:** Do not store provider API secrets in this table. Version changes without source-code changes are required.

#### audit_logs

Restricted append-only history of security and business actions.

- **Key fields:** id, actor_user_id, action_code, module, target_type/target_id, occurred_at, previous_values, new_values, reason, request_id, IP address where available, device reference where available.
- **Constraints:** insert-only application interface; no secrets or unredacted token values; actor/target references retained even when an account is deactivated.
- **Events:** login/failure, password change, registration/profile, salary changes, attendance corrections, leave decisions, GPS alerts, service changes, payroll calculation/adjustment/approval, and salary-slip generation.

#### transactional_outbox

Durable dispatch intent for work that must follow a committed database change.

- **Key fields:** id, event_code, aggregate_type/id, payload_version, minimal event payload, occurred_at, available_at, attempt_count, processed_at, last_error.
- **Constraints:** outbox row is written in the same transaction as the business state change; worker processing is idempotent; payload excludes secrets.
- **Notes:** Used for notification, email, push, report-export, and other asynchronous work.

#### sync_idempotency_records

Deduplicates retried mobile and API commands.

- **Key fields:** id, client_id/device_id, employee_id, idempotency_key, command_type, received_at, completed_at, response reference/status, payload checksum.
- **Constraints:** unique device/client + idempotency key; retention long enough to cover supported offline periods; do not retain unnecessary full payload copies.

#### report_exports

Tracks generated CSV/Excel/PDF artifacts.

- **Key fields:** id, report_code, requested_by, filters snapshot, requested_at, status, file_object_id, completed_at, expires_at, error reference.
- **Constraints:** export query rechecks permissions; access to sensitive payroll/employee/location exports is audited; artifact access expires according to policy.

## 6. Mapping to the 30 required source entity groups

| Master specification entity group | Logical table(s) |
|---|---|
| 1. Users | users |
| 2. Employees | employees, employee_private_data, employee_tax_identifiers |
| 3. Roles | roles, user_roles |
| 4. Permissions | permissions, role_permissions |
| 5. Employee Devices | employee_devices, auth_sessions |
| 6. Customers | customers |
| 7. Customer Machines | customer_machines |
| 8. Service Calls | service_calls |
| 9. Service Call Assignments | service_call_assignments |
| 10. Service Call Reports | service_call_reports, service_call_status_history |
| 11. Attendance | attendance, attendance_events |
| 12. Attendance Corrections | attendance_corrections |
| 13. Leave Types | leave_types |
| 14. Leave Transactions | leave_transactions |
| 15. Leave Applications | leave_applications, leave_application_files |
| 16. Holiday Calendar | holiday_calendars, holidays |
| 17. Salary Structures | salary_structures |
| 18. Salary Components | salary_components |
| 19. Salary Revisions | salary_revisions |
| 20. Payroll Records | payroll_runs, payroll_records |
| 21. Payroll Earnings | payroll_earnings |
| 22. Payroll Deductions | payroll_deductions |
| 23. Payroll Adjustments | payroll_adjustments |
| 24. Salary Slips | salary_slips, file_objects |
| 25. GPS Location History | gps_location_history |
| 26. Location Alerts | location_incidents, location_incident_notifications |
| 27. Notifications | notifications, notification_deliveries, notification_templates |
| 28. Email Logs | email_logs or channel=email delivery rows |
| 29. Audit Logs | audit_logs |
| 30. Application Settings | application_settings, policy_versions |

## 7. Integrity rules and indexes

### 7.1 Important integrity rules

- A user may have no employee profile or at most one linked employee profile. An employee can be pending, active, inactive, or suspended independently of the user's authentication state and payroll activation.
- Employee codes are unique after issuance rules are approved. Login aliases are unique after normalization and all aliases resolve to one canonical user.
- Every employee-owned query is constrained to the authenticated employee unless a permission explicitly grants broader scope.
- A service call has one active assignment under the current singular-assignee interpretation. Every assignment and status transition is retained. The service layer validates allowed transitions.
- Attendance has at most one daily aggregate per employee and policy-defined work date. Raw offline events are deduplicated by client ID and are not discarded when corrections are applied.
- Leave transactions are immutable and idempotent by source event. An approved leave application and its leave-balance effect commit together or neither commits.
- Holidays are stored against a versioned calendar. Publishing a new calendar does not mutate previously used calendar versions.
- Salary components reference one employee salary revision. The same component dependency graph cannot cycle. The computed structure shows any unallocated/excess amount before activation.
- A payroll record is unique per employee and run. Earnings and deductions reconcile to gross, deductions, and net. Approval/locking prevents silent edits; reopening records actor and reason.
- Salary slips are available only for approved payroll and only to permitted administrators or the employee whose payroll record they represent.
- Audit and history rows are retained even when an employee or account becomes inactive.
- Every database operation that changes a sensitive business state includes an actor and an audit/outbox event in the same transaction where appropriate.

### 7.2 Index candidates

Finalize indexes against actual query plans and data volumes. Initial candidates:

- users(normalized_login_email); login_aliases(alias_normalized)
- employees(employee_code), employees(user_id), employees(status, department_id)
- service_calls(current_status, expected_completion_at), service_calls(customer_id, created_at), service_call_assignments(employee_id, active)
- service_call_status_history(service_call_id, changed_at)
- gps_location_history(employee_id, captured_at DESC), gps_location_history(received_at)
- location_incidents(employee_id, incident_status, confirmed_disabled_at)
- attendance(employee_id, work_date), attendance(status, work_date)
- attendance_events(employee_id, occurred_at), attendance_events(device_id, client_event_id)
- leave_applications(employee_id, status, start_date), leave_transactions(employee_id, leave_type_id, effective_date)
- holidays(calendar_id, holiday_date)
- salary_revisions(salary_structure_id, effective_from), salary_components(salary_revision_id)
- payroll_runs(period_start, run_status), payroll_records(employee_id, payroll_run_id)
- notifications(recipient_user_id, created_at DESC), notification_deliveries(status, available/retry time)
- audit_logs(target_type, target_id, occurred_at DESC), audit_logs(actor_user_id, occurred_at DESC)

Do not add indexes without checking write overhead and query plans. Large GPS and audit tables may need time partitioning once volumes, retention, and supported PostgreSQL operations are known.

## 8. Transaction boundaries

| Operation | Records that commit together |
|---|---|
| Employee registration | User, employee profile, verification/reset workflow state, audit/outbox notification intent |
| Employee approval/activation | Account state, employee state, actor/reason audit, notification intent |
| Service assignment/reassignment | Assignment history, current service-call state, status history, audit, notification outbox |
| Service status change | Current status, append-only status transition, report reference if applicable, audit and outbox |
| Offline attendance sync | Idempotency receipt, raw attendance event, daily aggregate recalculation or review state, audit if corrected, sync response |
| Leave approval | Application decision, leave-ledger transaction, relevant attendance/payroll input state, audit, employee notification intent |
| Monthly CL accrual | One idempotent accrual transaction per employee/type/period, ledger entry and balance projection update if used |
| Salary revision activation | Revision and components, effective-date validation, employee payroll eligibility state if relevant, audit |
| Payroll calculation | Payroll run/record, source snapshot references, earnings/deductions, calculation log, audit |
| Payroll approval/lock | Final status, approver/time, immutable run snapshot, audit, slip/notification outbox intent |
| Location alert | Incident state, notification accounting and outbox intents, email intent after threshold, deduplication keys |
| Settings change | New effective-dated setting/policy version, actor and before/after audit; prior versions remain readable |

External delivery (email, push, map, storage) does not run inside a long database transaction. The outbox records intent; a worker performs the external operation, records attempts, and retries safely.

## 9. Sensitive data, access, and retention

| Data | Database treatment | Access rule |
|---|---|---|
| Password/reset/refresh material | Password hash or token hash only; no raw tokens | Authentication services only; never logged |
| Contact and personal profile | Typed fields; private fields separated where practical | Employee self-access and authorized HR/admin roles |
| Bank details and tax identifiers | Encrypted/protected fields with key separation and access logging | Explicitly authorized payroll roles; not shown on slips by default |
| Salary and payroll | Exact numeric values, revision/run snapshots, protected audit | Payroll permissions; employee can read own approved slips/results only |
| GPS and routes | Coordinate history with capture/receipt time and status distinctions | Explicitly authorized monitoring roles; employee notice and company tracking policy apply |
| Customer contacts and equipment | Relational master data and call-time snapshots | Operational roles with least privilege |
| Files | Private storage object plus metadata and typed owner relation | Authorization checked on every download; short-lived link or API-mediated stream |
| Audit, email, notification | Redacted event/delivery metadata | Restricted administrative access; retention policy to be approved |

Define retention, legal hold, deletion, and backup behavior before production. Deactivating an employee must not erase payroll history or required audit records. GPS, customer attachments, email delivery, and report exports need explicit retention periods. Backup encryption, restore access, and deletion from backups need an operational policy.

## 10. Backup, recovery, and zero-cost development

For development, run PostgreSQL locally using free/open-source tooling and use disposable sample fixtures that contain no real employee or customer data. Local development does not require a hosted database, paid AI API, production storage, or paid email provider. A local mail sink and local file storage support development workflows.

For production, automate encrypted database backups and include file metadata plus referenced file content in the recovery plan. Verify restores and reconcile database object references with storage. Specify RPO, RTO, frequency, retention, offsite location, and restore-drill owner before launch. A zero-cost local development design does not imply a zero-cost production backup or hosting plan.

## 11. Decisions required before schema freeze

These items correspond to the architecture document's unresolved-decisions register; no silent defaults are introduced here.

| Database decision | Related architecture decision |
|---|---|
| Authoritative timezone, currency, locale, business date and payroll year/cutoff | D-06 |
| Employee ID issuance, uniqueness, email uniqueness/verification, department/designation source | D-11, D-35 |
| Role/field-level access, audit access, support reset authority | D-07, D-10 |
| Device count, session rules, MFA, credential lifecycle | D-12 |
| GPS history retention, tracking windows, stale threshold, incident confirmation and deduplication | D-13, D-14, D-30 |
| Attendance work-date rule, shifts/multiple check-ins, geofence/accuracy, corrections and holiday collisions | D-15–D-18 |
| CL example/rounding, leave year, first-year proration, SL carry-forward, leave units and leave-day counting | D-19–D-22 |
| CTC/gross semantics, component formula bases, residual handling, currency and rounding | D-23–D-25 |
| Divisor, attendance cutoff, paid-leave/LWP split, half-day factor, retroactive corrections, negative net | D-26–D-27 |
| Statutory component settings and authorized updater | D-28 |
| Payroll approval/reopen authority, salary-slip signing and reissue versioning | D-29 |
| GPS/audit/file/payroll/report/export retention and deletion/backup requirements | D-30–D-31 |
| Scale, concurrency, availability, export performance, GPS data growth, partitioning | D-32 |
| Branch/departments, languages, accessibility, supported mobile devices | D-33, D-35 |
| Customer/machine serial-number uniqueness and support for multiple technicians per call | D-05, D-34; multiple-technician behavior requires an explicit scope decision |

### 11.1 Conflicts preserved for decision

- **Casual Leave arithmetic:** The source requires 13/12 per month with full precision, but its example reports 1.66 after two monthly credits and 0.50 day used. Exact two-decimal display of 2 × 13/12 − 0.50 is 1.67. The schema retains precise ledger transactions and does not encode either expected example as a special-case rule.
- **Salary breakup:** The listed percentage components sum to 95.02%, and three fixed ₹1,000 components are added. The schema stores configured bases and calculated allocation results; it does not invent a residual component or treat the result as automatically equal to CTC.
- **Payroll divisor:** The source offers three alternatives. The divisor is captured on the payroll run so approved calculations retain their basis; the company must select the applicable policy.
- **Location state:** The source asks for disabled-location alerts but also says OS restrictions can delay observation. The schema distinguishes confirmed disabled incidents from permission, network, stale, and app/device unavailability.
- **Admin aliases:** The three specified login names map to one canonical account through alias records. They do not create separate users or employee profiles.

## 12. Acceptance checks for the later schema and implementation

Before declaring the database-backed system complete, validate that:

- Every one of the 30 required source entity groups has a relational representation and correct ownership.
- An employee cannot read another employee's salary, attendance, leave, profile, or service assignment through direct or report queries.
- A retried offline attendance event, service report, leave request, location sample, or notification does not duplicate its business effect.
- Corrections and reversals retain original values, actor, reason, and timestamp.
- CL and SL ledgers remain independent, with CL ratio precision and carry-forward preserved; SL policy is configurable separately.
- Attendance and payroll calculations read the correct effective policy, holiday calendar, leave, and salary revision.
- A locked payroll record remains explainable and unchanged unless an authorized reopening is recorded.
- Sensitive files are private; expired or unauthorized requests cannot fetch them.
- Audit and history survive employee deactivation and cannot be removed through normal application operations.
- Database backups can be restored together with the required file objects and references.

These checks are requirements for a later implementation phase. This document does not claim that a schema or application has been built or tested.

## 13. Source requirement coverage

This database model supports all source sections. The most direct mappings are:

- Sections 1–10: user/employee/account lifecycle, role permissions, dashboard queries, customers, equipment, service calls, assignments, reports, and attachments.
- Sections 11–14: location history/incidents, attendance events and daily records, attendance corrections, effective settings, and Saturday policy.
- Sections 15–17: leave types, applications, transaction ledger, balances, versioned holiday calendar, and historical publication.
- Sections 18–25: employee salary structures/revisions/components, payroll snapshots/lines/adjustments/locks, and salary-slip artifacts.
- Sections 26–31: payroll/attendance/leave reports, notifications, email delivery history, customer records, and analytics queries/exports.
- Sections 32–35: idempotent mobile synchronization, application settings, audit events, and restricted sensitive records.
- Sections 36–39: normalized entities, recommended PostgreSQL-centered stack, extension seams, and source records required by admin/mobile interfaces.
- Sections 40–43: phased database foundation, the business-rule scenarios that must validate it, the full deliverable set, and the single-source-of-truth/history/security rules.

## 14. Status

This document completes the database design planning deliverable. It defines logical entities, key relationships, data integrity, access boundaries, and decisions required before schema freeze. The next planning deliverable in the sequence is API_DESIGN.md. No application source code, database DDL, migrations, or live database changes are part of this document.
