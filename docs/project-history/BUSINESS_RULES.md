# Ech El Bee Field Management System
## Business Rules and Acceptance Baseline

**Company:** Ech El Bee Pixel 2 Paper  
**Authority:** MASTER_PROJECT_PROMPT.md, the original 43-section specification  
**Related documents:** PROJECT_ARCHITECTURE.md, DATABASE_DESIGN.md, API_DESIGN.md, DEVELOPMENT_ROADMAP.md, THIRD_PARTY_INTEGRATIONS.md  
**Status:** Requirements baseline. Rules marked configurable or unresolved require an approved policy before production.

## 1. How to use this document

This document converts the master specification into traceable behavior for later implementation and validation. The original specification remains authoritative; this document does not replace it. A rule described as configurable is not a license to choose an arbitrary production value.

Keep these distinctions in every module:

- **Specified default:** a value explicitly stated by the source.
- **Configurable policy:** the source requires an administrator setting but does not provide the production value.
- **Open decision:** the source is ambiguous, internally inconsistent, or depends on company/provider input.
- **Accepted action:** a server-validated, persisted action with an actor and timestamp.

## 2. Open decisions that affect business rules

Do not finalize behavior for these items until the company approves a value:

1. Official website/brand assets and business details; the website could not be retrieved during architecture review.
2. Business timezone, locale, payroll year, currency confirmation, and payroll cut-off.
3. Exact role/action permissions and support operator authority.
4. GPS work windows, freshness threshold, reminder interval, confirmed-disable evidence, retention, device support.
5. Attendance grace/late/half-day/early-exit rules, shifts, geofence, and work-date boundary.
6. CL example arithmetic: full-precision 13/12 accrual gives 1.67 displayed after two credits and 0.50 day used, while the source example says 1.66.
7. SL credit dates, carry-forward, caps, expiry, encashment, and first-year proration.
8. Leave-day counting across weekends/holidays and paid-leave/LWP ordering.
9. Salary CTC/gross meanings, percentage bases, residual handling, divisor, rounding, negative-net treatment, statutory values.
10. Production hosting/providers, data retention, backup/recovery objectives, scale, mobile OS matrix, and approved budget.

## 3. Rules by authoritative specification section

### 1. Project Overview

- Deliver a real field management and HRMS system for Ech El Bee Pixel 2 Paper, not a static dashboard.
- Provide an admin web portal and employee mobile experience connected to one backend and one authoritative database.
- Centralize employee, customer, service-call, GPS, attendance, leave, salary, payroll, and salary-slip records.
- Activities submitted from mobile synchronize to admin views.

### 2. Business Website and Branding

- Review the official company website before implementation.
- Verify company identity, official logo, colours, business description, contact information, portal/app presentation, and salary-slip branding.
- Display the company name exactly as Ech El Bee Pixel 2 Paper.
- Do not invent visual assets or registered contact/address details if the website cannot be inspected.

### 3. Application Architecture

- Admin portal: responsive browser UI for desktop, laptop, tablet, and mobile browsers.
- Employee app: Android and iOS compatible; secure login, self-registration, policy-based background GPS, push, attendance, leave, service calls, customer information, uploads, slips, and offline support.
- Central backend owns authentication, employee/service/GPS/attendance/leave/payroll logic, email/push, reports, and audit.
- Use a relational database; all modules share consistent identities and references.

### 4. User Roles and Access Control

- Required roles: Super Admin, Admin, HR/Payroll Administrator, Field Employee.
- Super Admin has full application access.
- Admin manages employees, service calls, GPS, attendance, reports, and operational settings according to assigned permissions.
- HR/Payroll manages employee data, leave, attendance, salary structures, payroll, and salary slips according to assigned permissions.
- Field Employee accesses own information, assignments, attendance, leave, GPS settings/status, notifications, and own slips.
- Enforce permissions on every operation and resource; UI visibility alone is not security.

### 5. Admin Login and Authentication

- Provide a dedicated admin login portal.
- Login names Admin, Pramod Sharma, and Pramod resolve to one authorized administrator account.
- The source provides a first-deployment username/password. Provision it securely, hash it, never hardcode/expose/log it, and require a password change at first login.
- Provide a prominent reset action. Create a reset request, notify Support@echelbee.in with account identity and timestamp, allow an authorized support administrator to initiate recovery, issue a single-use expiring link, and audit recovery.
- Admin reset-link expiry duration and support verification are open decisions.

### 6. Employee Registration and Account Management

- Required registration fields: full name, employee ID, personal email, mobile number, department, designation, password, confirm password, profile photograph.
- Optional: emergency contact, address, date of birth, date of joining, bank information.
- Flow: install app → submit registration → verify email → await admin approval → admin verifies/activates → configure employee salary → employee becomes eligible for assignments/payroll.
- Registration, account activation, and payroll activation are separate states.
- Employee reset uses registered personal email; link is single-use and expires after 15 minutes.

### 7. Admin Dashboard

- Statistics: registered/active/inactive/pending employees, online/offline/location-disabled, customers, total/today/assigned/pending/completed/overdue calls, employees on leave/absent/present, monthly attendance and payroll.
- Widgets: employee map, recent activities/calls, completion chart, attendance, leave, performance, payroll, location alerts, system notifications.
- Allow dashboard customization.
- Online/live counts must be based on configured freshness; stale data is not labeled live.

### 8. Employee Management

- Profile includes photo, employee ID/name/contact/department/designation/joining/employment/account state, GPS status/last location/last active, device/OS/app version, attendance summary, leave balance, assigned/completed calls, salary, and payroll history.
- Admin actions: add/edit, approve/reject, activate/deactivate/suspend, reset access, assign department/change designation, configure salary, view attendance/leave/location/service/payroll history, export employee details.
- Sensitive changes are audit logged.

### 9. Service Call Management

- Capture call ID; customer/company/contact/phone/email/address/GPS; machine/equipment/serial/installation/warranty; complaint/category/priority/due date; assignee; images/documents; admin remarks.
- Preserve the 12 states exactly: New; Assigned; Accepted; Travelling; Reached Customer Location; Work in Progress; Pending Parts; Pending Customer Approval; Completed; Admin Verified; Closed; Cancelled.
- Workflow: admin creates and assigns → employee notified → accepts/rejects → travels → arrives → starts work → uploads evidence/report → submits completion → admin verifies → closes.
- Only authorized users assign/reassign. Employees cannot access another person's call without explicit permission.
- Every status change is recorded. Overdue calls trigger notification. Completed calls cannot be edited without authorization.

### 10. Employee Mobile Application

- Home shows welcome, name/ID/date, attendance, location status, today's/upcoming/completed jobs, leave balance, notifications, recent activity.
- Menu: dashboard, profile, service calls, attendance, apply leave, leave history, location status, salary slips, notifications, support, settings, logout.
- Service actions: view customer details, call/navigate, accept/reject with reason, travel, arrive, start work, upload photos/videos, add remarks, capture signature, submit service report.
- Mandatory completion fields must be satisfied before completion submission.

### 11. GPS Location Tracking System

- Default interval is every 10 minutes; Admin can configure it.
- Capture employee, latitude/longitude, GPS accuracy, timestamp, device model, battery, network, location-services state, movement, and speed where available.
- Admin views active/last-known locations, history/routes/replay, distance, customer-site time, disabled status, and department/status filters.
- Follow declared company tracking periods; explain background-location permission; show transparent status; handle mobile OS limits; queue offline samples; sync later; retain last successful timestamp.
- Never label an old point live when the OS suspended tracking. Distinguish confirmed GPS disabled from missed update, permission revocation, network failure, and app/device termination.

### 12. Location Disabled Alert System

- For one confirmed continuous incident, send these employee push messages in order:
  1. “Your device location is currently turned OFF. Please enable location services immediately as per company policy.”
  2. “Reminder: Your location services are still disabled. Please enable them immediately.”
  3. “Final Reminder: Please enable your device location services immediately.”
- Maximum three employee notifications for that incident.
- After notification three, send one email to Support@echelbee.in with subject “Employee Location Disabled Alert”.
- Include employee name/ID/registered email/mobile, last known location, last successful GPS timestamp, last confirmed-enabled time, device/OS, interruption duration, and number of notifications.
- Do not repeat the email for the same continuous incident. Restoration closes it; later disablement creates a new incident.
- Keep incident history. Do not claim OS can always report a settings change immediately.
- Reminder cadence and precise signal criteria remain configurable/open.

### 13. Attendance Management

- Default workweek Monday through Saturday; Sunday weekly off.
- Default office hours 9:30 AM–5:45 PM; future changes are configurable.
- Capture employee/date/check-in/out/working hours/check-in GPS/check-out GPS/device/status/remarks.
- Statuses: Present, Absent, Half Day, Late, Early Exit, Paid Leave, Sick Leave, Casual Leave, Leave Without Pay, Holiday, Weekly Off, Official Duty, Work From Field.
- Check-in/out originates in employee app and captures location evidence; sync to backend.
- Employees cannot modify approved attendance. Admin correction requires remarks and audit.

### 14. Special Saturday Attendance Policy

- Saturday is a working day with mandatory attendance and service-call-dependent operations.
- Default full-day condition is checkout strictly later than 2:30 PM. Exactly 2:30 PM is not full day; 2:31 PM is.
- Before the configured threshold, Admin selects Half Day, Short Attendance, Leave Deduction, or Approved Exception.
- Saturday logic is independent of weekday logic; the exact boundary remains configurable.

### 15. Leave Management System

- Initial leave types: Casual Leave (CL) and Sick Leave (SL).
- CL: 13 days/year, credited monthly at 13/12; preserve full precision and display two decimals. Carry forward month-to-month and year-to-year; no automatic expiry in initial policy. Admin corrections require reason.
- SL: seven days/year initially. Configure credit frequency, carry-forward, maximum accumulation, encashment, expiry independently; never assume CL rules apply.
- Preserve the arithmetic conflict between the CL prose and example; resolve before implementation.

### 16. Leave Application and Approval Workflow

- Form fields: employee name/ID, leave type, start/end, total days, reason, supporting document, application date.
- Workflow: employee applies → Admin notified/reviews balance → approves/rejects → employee notified → approved leave updates attendance → payroll consumes leave status.
- Dashboard includes on-leave headcount, pending/approved/rejected requests, per-employee/type balances, monthly and annual summaries.
- Admin can approve/reject/cancel/modify with audit.

### 17. Public Holiday Management

- Admin maintains annual calendars; add/edit/delete, import Excel/export, publish, branch/department applicability.
- Holiday fields: name/date/description/location/category/optional-or-mandatory.
- Published holidays affect attendance/payroll.
- Publishing a new calendar does not automatically change historical calendars.

### 18. Salary Structure Management

- Every employee has an individual CTC and salary breakup; no implicit inheritance from another employee.
- Admin enters annual CTC and component values; system validates before payroll eligibility.
- Track annual CTC, monthly CTC, monthly gross, effective/revision dates, structure status, and payroll activation.
- Preserve salary revision history; a new revision does not automatically recalculate previous payroll.

### 19. Default Salary Breakup

- Initial template: Basic 25.97%; HRA 16.29%; Special Allowance 29.86%; Uniform ₹1,000 fixed; Medical ₹1,000 fixed; Conveyance 7.28%; Communication ₹1,000 fixed; Value Added Recognition 15.62%.
- Each employee can configure a component as fixed monthly, fixed annual, percentage of annual CTC, monthly CTC, Basic, or another component.
- Component fields include name/type/basis/value/frequency/tax classification/effective date/active status.
- Percentages total 95.02% before the three fixed ₹1,000 allowances. Show unallocated/excess; require correction or authorized confirmation. Do not silently balance to CTC.

### 20. Payroll Management System

- Payroll reads employee, salary structure, attendance, leave, holidays, and adjustments.
- Admin selects month/employee; system retrieves records, calculates payable days, earnings, deductions, and net; Admin reviews/approves; PDF slip follows.
- Summary includes employee identity, annual/monthly salary, calendar/working/off/holiday days, present/leave/LWP/payable days, gross, deductions, and net.

### 21. Attendance-Based Salary Calculation

- Distinguish present, paid CL, paid SL, other paid leave, holidays, weekly offs, LWP, unauthorized absence, half days, approved official duty.
- Paid leave uses available balance and policy. Excess eligible leave may become LWP under configured rules.
- Daily salary is monthly payable salary divided by configured divisor. LWP deduction equals daily salary multiplied by LWP days.
- Divisor options: calendar days in month, fixed 30, actual working days. Admin/company policy must select.
- Do not deduct Sundays, public holidays, or weekly offs without applicable attendance/leave policy.
- Half-day treatment is configurable and visible.

### 22. Manual Salary Adjustments

- Earnings: performance incentive, bonus, fuel/mobile/travel reimbursement, special allowance, other earnings.
- Deductions: salary advance, loan recovery, penalty, other deduction, attendance adjustment, other authorized recovery.
- Capture employee/ID/payroll month/type/amount/reason/remarks/actor/time.
- Preserve immutable audit history. Edit/reversal is allowed only before finalization and with permission.

### 23. Additional Statutory Payroll Components

- Provide configurable EPF employee/employer, ESI, Professional Tax, TDS, other statutory deductions, ceilings, exemptions, contribution rules, and effective dates.
- Do not automatically enable or hardcode rates. Authorized payroll administrators configure applicable rules.

### 24. Salary Calculator – Admin Portal

- Employee and month selection retrieves CTC, monthly salary and all configured component lines, attendance, paid/unpaid leave, holidays, weekly offs, and adjustments.
- Show component earnings, gross, LWP, other deductions/earnings, net.
- Admin can preview, recalculate, adjust, add remarks, approve, lock, generate/download/share slip.
- Approval locks payroll; later modification needs authorized reopening and audit.

### 25. Salary Slip Generation – PDF

- Company: logo/name/address/contact/payroll period.
- Employee: name/ID/designation/department/joining; PAN/UAN only if configured.
- Attendance: calendar/working/off/holiday/present/paid/unpaid/payable days.
- Earnings: all configured salary components and other earnings; total earnings.
- Deductions: LWP, applicable EPF/ESI/Professional Tax/TDS/advance/other; total deductions.
- Final: gross, deductions, net payable, net in words.
- Footer: generation date/actor/company/signatory/digital verification reference.
- PDF is printable/downloadable, stored in payroll history, admin-accessible, optionally emailed, and employee-accessible only for own salary.
- Bank details are excluded unless specifically required and authorized.

### 26. Payroll History and Reporting

- Reports: monthly summary, salary register, employee payroll history, attendance/leave deduction, monthly earnings/deductions, annual payroll, salary revision, manual adjustment, department payroll.
- Export PDF/Excel/CSV; filter employee, department, month, year, payroll status.

### 27. Employee Attendance and Leave Reports

- Provide downloadable daily/monthly/annual and employee attendance, late, early exit, half-day, absent, leave balance/application, CL accrual, SL, and LWP reports.

### 28. Notification Management

- Employee notices: new/reassigned/reminder/overdue service call, leave decision, attendance reminder, location disabled, payroll, slip available, company announcement.
- Admin notices: new registration/approval, location alert, attendance exception, leave application, service completion/overdue, failed GPS sync, pending payroll, critical system error.
- Use mobile push and email for critical events; persist intent and delivery status.

### 29. Support and Email Management

- Every support-related email goes to Support@echelbee.in.
- Events: Admin reset, employee account problem, location alert, application error, critical GPS alert, system failure, support request.
- Use professional branded HTML, subject, timestamp, relevant employee identity, error reference, secure provider, and delivery logs.

### 30. Customer Management

- Store company/contact/mobile/email/GST/address/city/state/PIN/GPS, installed machine/serial/installation, warranty/AMC, prior service history, notes, supporting documents.
- Admin can add/edit/search/export.

### 31. Reports and Analytics

- Service: total/completed/pending calls, resolution time, employee/customer calls, repeat complaints, monthly trends.
- Employee: attendance percentage, leave usage, call completion, response time, travel, hours, activity.
- GPS: routes, distance, customer visits, interruptions, disabled incidents.
- Payroll: monthly cost, salary distribution, deductions, LWP, department totals.
- Provide interactive charts/tables/date filters/exports; each metric needs a formally defined calculation.

### 32. Offline Functionality

- Previously downloaded calls remain accessible offline.
- Queue remarks, images, attendance events, GPS records, and service reports; save leave drafts.
- On connection, sync automatically; avoid duplicate attendance/reports; preserve original timestamps; show sync state.
- Use secure local storage. Offline drafts are not server-approved records.

### 33. Admin Settings and Configuration

- Company: name/logo/address/contact/support email.
- Attendance: hours/workdays/Sunday/Saturday/grace/late/half-day/correction rights.
- Leave: CL/SL allocation/accrual/carry-forward/approval/encashment/expiry/year.
- GPS: interval/permissions/accuracy/alerts/notification limits/schedule.
- Payroll: components/percentages/fixed allowances/bases/divisor/process/credit dates/LWP/adjustments/statutory.
- Holiday: annual/branch/state calendars.
- Settings change without source edits; effective-date and audit changes.

### 34. Audit Logging

- Record login/failures/password changes, registration/profile changes, salary revisions, attendance corrections, leave decisions, GPS alerts, service changes, payroll calculations/adjustments/approvals, salary-slip generation.
- Each event includes actor, action, previous/new value, timestamp, IP where available, device where available.
- Restrict audit access to authorized administrators. Redact credentials/tokens and unnecessary sensitive data.

### 35. Security Requirements

- HTTPS, secure password hashing, JWT, refresh rotation, RBAC, MFA readiness, rate limiting, SQL injection/XSS/CSRF protection, secure file upload, encryption, session expiry, secure reset, device session management, audit, backups, disaster recovery.
- Restrict employee salary, personal, and location information.
- Employees access only their own records unless explicit permission grants other access.

### 36. Database Design

- Use normalized relational tables for users, employees, roles, permissions, devices, customers, machines, calls/assignments/reports, attendance/corrections, leave types/transactions/applications, holidays, salary structures/components/revisions, payroll/earnings/deductions/adjustments/slips, GPS/alerts, notifications/email/audit/settings.
- Apply relationships, constraints, indexes, and transactions; preserve history.
- Finalized payroll/historical attendance change only through authorized correction/reopening.

### 37. Recommended Technology Stack

- Prefer Flutter (React Native alternative), React/Next.js/TypeScript portal, NestJS/Node/TypeScript backend (ASP.NET Core alternative), PostgreSQL, Redis/background jobs, Google Maps, Firebase Cloud Messaging, AWS S3/equivalent storage, JWT refresh rotation, Docker, NGINX, AWS/equivalent hosting, GitHub Actions.
- Choices may change if supported alternatives are better; preserve modularity and maintainability.
- External providers are options, subject to cost and company approval.

### 38. Future-Ready Modules

Keep extension seams for inventory, spares, assets, expenses, travel reimbursement, leave encashment, overtime, performance, customer/vendor portals, QR/barcode, digital signatures, WhatsApp/SMS, ERP/SAP/Tally, AI service recommendations, predictive maintenance, machine history, customer feedback.

### 39. User Interface and Design Requirements

- Admin UI: modern enterprise dashboard, responsive sidebar, tables, charts, filters, clear actions, confirmations, pagination, dark/light modes, notification panel, profile management.
- Mobile UI: simple dashboard/navigation, large touch targets, attendance, service-call controls, location state, leave, slip viewer, offline-sync indicator.
- Keep the experience clear for employees with limited technical familiarity; avoid overcrowding.

### 40. Development Phases

1. Foundation: architecture, database, admin auth, registration, employee management, RBAC, settings.
2. Field management: customers, calls, assignment, mobile app, reports.
3. GPS: background tracking, sync, map, disabled detection, alerts.
4. Attendance/leave: attendance, Saturday, CL, SL, carry-forward, applications, holidays.
5. Payroll: salary config, components, calculator, attendance/leave deduction, adjustments, approval, PDF slips.
6. Analytics/reporting: employee, attendance, leave, payroll, service, GPS, PDF/Excel exports.
7. Testing/deployment: functional/security/API/mobile/GPS/payroll/backup validation and production release.

### 41. Mandatory Business Logic Validation

Acceptance scenarios must include:

- Registration → admin approval → salary configuration → employee access.
- GPS on/off, permission revoked, network loss/restore, device restart, app termination, background resume where supported.
- Check-in 9:30 AM/check-out 5:45 PM, early checkout, Saturday, 2:31 PM Saturday, absence, leave, public holiday.
- CL 13/12 accrual, partial usage, monthly/year carry-forward, repeated transactions.
- SL seven-day annual entitlement and application approval/rejection.
- Payroll full attendance, paid CL/SL, exhausted leave/LWP, manual earning/deduction, salary change, slip, lock.
- Independently compute expected values for calculations.

### 42. Final Deliverables

Final product scope: admin portal; Android app; iOS-compatible app; APIs; PostgreSQL schema/ERD; auth/RBAC; employee management; service calls; GPS and location alerts; attendance; leave; holidays; employee salary config; automated payroll; adjustments; PDF slips; payroll history; analytics/reports; email/push; offline sync; audit/security; API docs; deployment; backups; source code; test documentation; user/admin guides.

### 43. Final Development Instructions

- Build connected functionality with real backend/database operations; every UI action must work.
- Backend validates all calculations. Do not use production mock employee data, hardcoded dashboard statistics, or shared salary structures.
- Preserve historical attendance/payroll; validate payroll, leave, Saturday, and deduplicated alerts.
- Isolate employee data; give clear errors, loading/empty states, and confirmations.
- Do not mark features complete before testing or leave critical features as placeholders.
- Work module by module; after each phase validate database/API/business rules, fix errors, and check regression.
- Maintain one source of truth for employees, attendance, leave, GPS, salary structures, and payroll.

## 4. Conflict and interpretation log

| Rule | Preserved interpretation | Resolution needed |
|---|---|---|
| Casual Leave example | Implement ratio-based full-precision monthly accrual; display two decimals | Resolve 1.66 example versus 1.67 exact display before production |
| Salary breakup | Keep supplied percentages/fixed amounts and expose mismatch | Choose percentage basis and residual handling |
| Payroll divisor | Support all three source options | Company selects calendar days, fixed 30, or working days |
| GPS background interval | Keep ten-minute default and configurable policy | Accept OS delays; approve freshness/reminder/retention |
| Saturday | Strictly later than 2:30 PM is the default full-day test | Confirm final company configuration for earlier checkout |
| Sick leave | Seven days initially; separate policy from CL | Approve cycle, carry-forward, cap, expiry, and encashment |
| Branding | Use exact company name; do not fabricate assets | Verify website/logo/address/contact |
| Production cost | Keep development local/free where feasible | Select provider and approve recurring production budget |

This register prevents implementation from silently selecting a business interpretation.
