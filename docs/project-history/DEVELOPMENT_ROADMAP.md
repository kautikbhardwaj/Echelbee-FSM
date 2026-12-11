# Ech El Bee Field Management System
## Development Roadmap

**Company:** Ech El Bee Pixel 2 Paper  
**Source of truth:** MASTER_PROJECT_PROMPT.md (43 sections)  
**Related documents:** PROJECT_ARCHITECTURE.md, DATABASE_DESIGN.md, API_DESIGN.md  
**Status:** Delivery plan; no application work is claimed complete by this roadmap

## 1. Objective

Deliver the FMS/HRMS in controlled, reviewable increments. Each phase produces working vertical slices across database, API, admin portal, and employee experience. A feature is complete only after its authorization, persistence, error handling, audit behavior, and acceptance scenarios are validated.

The seven phases below preserve the ordering and scope in master specification section 40. Decisions that affect policy, cost, privacy, or calculations must be resolved before the dependent phase is implemented.

## 2. Delivery principles

- Keep one PostgreSQL source of truth and a modular NestJS backend. Do not split into microservices before measured need.
- Develop locally with free/open-source tools and no paid AI/API requirement. Production hosting, maps, email, storage, backups, and support may incur costs and need an approved plan.
- Deliver usable module slices; avoid UI-only placeholders. Every screen action has a backend contract and persisted outcome.
- Use migrations, seed only non-production reference data, and never insert fake employees or payroll into a production environment.
- Preserve effective-dated policies and historical payroll, attendance, leave, holiday, service-call, and audit records.
- Keep employee ownership checks, role permissions, idempotency, and audit design in the first implementation of each module.
- Validate calculations against independently computed expected values before payroll release.
- Document any deferred integration or operating-system limitation in the feature and release notes.

## 3. Phase plan

### Phase 0 — Requirements and policy closure

**Work:** Review the original 43-section specification, architecture, database/API designs, and unresolved-decision registers. Confirm brand assets, roles and permissions, business timezone/currency, employee registration rules, operating calendars, leave policies, payroll calculation policy, data retention, providers, and production budget.

**Outputs:** Approved business-rule register; source-to-feature traceability; role/action matrix; confirmed local development setup; production assumptions recorded.

**Exit gate:** No unresolved decision that would change foundational identifiers, attendance dates, leave arithmetic, salary structures, privacy, or access control remains unowned.

### Phase 1 — Foundation

**Scope:** PostgreSQL migrations; configuration and secrets; admin authentication and first-login change; employee registration/email verification/approval/activation; RBAC; department/branch/company settings; audit and session handling.

**Dependencies:** Phase 0 decisions; approved company branding and support mailbox.

**Exit gate:** Admin and employee identity lifecycles work end to end; aliases resolve to one admin account; employees see only their own records; password reset is single-use/expiring; sensitive changes are audited; migrations and backups are repeatable.

### Phase 2 — Field management

**Scope:** Customer and machine management; service-call creation and assignment; mobile sign-in and assigned-call experience; accept/reject, travel, arrival, work, report, media/signature, admin verification and closure; notifications; offline drafts and safe retry.

**Dependencies:** Phase 1 employee roles and file-storage policy.

**Exit gate:** Full assignment-to-closure workflow passes on supported devices; employees cannot access other assignments; status history is complete; overdue/reassignment notification failures are visible.

### Phase 3 — GPS and location alerts

**Scope:** Permission disclosures; background location sampling; ten-minute default/configurable interval; encrypted offline queue; sync; last-known/live/stale map states; route history; interruption classifications; three-push/one-email incident behavior.

**Dependencies:** Approved tracking windows, freshness threshold, retention, map provider, email/push credentials, supported OS/device matrix.

**Exit gate:** Device tests distinguish confirmed GPS disablement, permission revocation, network loss, delayed OS execution, app termination, and restored tracking. User-visible state never claims an old point is live.

### Phase 4 — Attendance and leave

**Scope:** Check-in/out with location evidence; daily attendance classification and corrections; default Monday–Saturday and 9:30 AM–5:45 PM policy; Saturday boundary; CL ledger/accrual/carry-forward; SL configuration; leave request/approval; holiday calendars.

**Dependencies:** Business timezone, shifts, attendance grace/half-day rules, holiday interaction, leave year and CL arithmetic decision.

**Exit gate:** All attendance/leave scenarios in master section 41 pass, including checkout at 2:30 PM and 2:31 PM on Saturday, public holidays, approved leave, off-days, and independent CL/SL balances.

### Phase 5 — Payroll

**Scope:** Individual salary revisions/components; salary calculator; attendance/leave/divisor calculation; manual adjustment; statutory configuration; payroll approval/lock/reopen; PDF slip and employee access.

**Dependencies:** Approved CTC/gross meanings, salary component bases, residual policy, divisor, rounding, paid-leave/LWP order, statutory configuration, approval separation, salary-slip branding.

**Exit gate:** Independently verified calculations; locked runs are immutable; reopen is authorized and audited; revisions do not recalculate prior runs; employee access is limited to own slips.

### Phase 6 — Analytics and reports

**Scope:** Daily/monthly/annual attendance and leave reports; payroll history/register; service and employee analytics; GPS analytics; filters; PDF, Excel, and CSV exports.

**Dependencies:** Metric definitions, export authorization, report retention and performance targets.

**Exit gate:** Reports reconcile against source records and payroll snapshots; large exports are queued; every export rechecks permissions and is auditable.

### Phase 7 — Hardening and deployment

**Scope:** Functional/API/security/mobile/GPS/payroll testing; accessibility and usability review; production configuration; HTTPS; backups/restore; monitoring; disaster recovery; release packaging; admin and user documentation; deployment.

**Dependencies:** Approved provider accounts, budget, target devices, operational ownership, recovery objectives, retention and incident procedures.

**Exit gate:** Critical scenarios pass; no critical placeholder remains; secrets are externalized; production backups restore with file objects; support and rollback procedures are documented; business owner accepts the release.

## 4. Cross-phase delivery gates

Every module follows the same sequence:

1. Confirm source requirements and decisions for the module.
2. Finalize data model, API contract, permission matrix, and error states.
3. Implement one usable vertical slice across backend and user interface.
4. Add audit/history, retry handling, empty/loading/error states, and operator visibility.
5. Validate the source-specified scenarios and independently check calculations where applicable.
6. Review security and data access; update user/admin documentation.
7. Record completion evidence and known limitations before moving the module to production status.

## 5. Cost and staffing assumptions

Local architecture, schema design, coding, and development validation can use free/open-source tools. Core workflows should run locally without paid map, email, push, hosting, storage, or AI services. Provider adapters permit local substitutes.

Production is a separate cost decision. Hosting, database operations, email volume, maps, file storage, backups, monitoring, mobile distribution, and support may require money or ongoing operator time. Do not commit to a production launch budget until these dependencies have been estimated and approved.

## 6. Current deliverables and next actions

Planning documents completed in this workspace:

- PROJECT_ARCHITECTURE.md
- DATABASE_DESIGN.md
- API_DESIGN.md
- THIRD_PARTY_INTEGRATIONS.md
- BUSINESS_RULES.md
- DEVELOPMENT_ROADMAP.md

A local admin preview is packaged separately under EchElBeeFSM/. It demonstrates selected saved-record workflows; it is not the complete production system described by the seven phases above.

Immediate product work beyond the preview remains Phase 0 policy closure and then a production foundation slice. No production provider, statutory rate, salary divisor, or unresolved leave rule should be assumed.
