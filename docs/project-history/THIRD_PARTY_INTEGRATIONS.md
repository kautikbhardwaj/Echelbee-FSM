# Ech El Bee Field Management System
## Third-Party Integrations

**Company:** Ech El Bee Pixel 2 Paper  
**Requirements source:** MASTER_PROJECT_PROMPT.md (43 sections)  
**Related documents:** PROJECT_ARCHITECTURE.md, DATABASE_DESIGN.md, API_DESIGN.md, DEVELOPMENT_ROADMAP.md  
**Status:** Provider-neutral integration plan; no external account or paid service is configured

## 1. Purpose

This document defines the integration boundaries for maps, device location, push notifications, email, file storage, PDF/Excel/CSV generation, deployment, and optional future systems. Core business rules remain inside the FMS backend; providers transport or render data but do not become the source of truth.

All provider-specific code belongs behind adapters. Local development must work without paid external integrations. Production providers, credentials, limits, retention, and costs require a separate company decision.

## 2. Integration principles

- Keep employee, customer, attendance, leave, payroll, and service-call records in PostgreSQL.
- Persist an outbox event before attempting an external operation. Record each delivery attempt and retry safely.
- Use separate credentials and configuration for local, staging, and production environments.
- Store credentials in secret storage or environment configuration, never in source control, ordinary settings rows, email logs, or client apps.
- Treat provider delivery as asynchronous and potentially delayed, duplicated, or unavailable.
- Minimize personal, financial, and precise-location data sent to third parties.
- Require a user-facing permission/notice for mobile location and avoid assuming background execution is exact.
- Never make local development depend on an account that requires payment.
- Show provider outages in operational status; do not silently mark an email, push, upload, or map as successful.

## 3. Integration inventory

| Capability | Source reference | Proposed adapter boundary | Local development | Production decision |
|---|---|---|---|---|
| Maps and geospatial display | Google Maps Platform is recommended; alternatives allowed | Map display, geocoding, directions, and route rendering as separate capabilities | Use a local/controlled map fixture or provider-neutral map interface; core GPS storage works without a map service | Choose provider, permitted features, key restrictions, quotas, privacy terms, and cost |
| Device GPS | Android/iOS location APIs; default sample interval ten minutes | Mobile location collector reports observations and syncs to API | Test with simulator/device location controls and clearly labeled test-only coordinates | Approve tracking windows, supported OS versions, permissions, device battery behavior, and acceptance limits |
| Push notifications | Firebase Cloud Messaging is recommended | Push adapter accepts recipient/device token, template, deduplication key, and expiry | Local notification sink records intents; no false provider-delivery claim | Choose provider/project, credentials, app signing/configuration, retry and receipt policy |
| Email | SMTP or transactional email provider | Email adapter sends versioned templates and records delivery state | Local mail sink captures rendered messages without delivery | Choose SMTP/transactional provider, sender identity, SPF/DKIM/DMARC operations, quota, bounce handling |
| File/object storage | AWS S3 or equivalent secure object storage | Private object-store interface with upload session, checksum, access check, and expiring download | Local filesystem or local S3-compatible emulator | Choose provider/region, encryption, access policy, lifecycle, backup, retention, size limits, malware scanning |
| PDF salary slips | Required PDF output | Document-generation interface consumes approved payroll snapshot and template version | Local PDF library or command-line renderer | Select supported renderer, font/logo assets, storage/retention, verification reference |
| Excel/CSV reports | Required Excel/CSV export | Export worker reads authorized report query and writes a bounded artifact | Local export generation | Choose format compatibility, export quotas, retention and deletion policy |
| CI/CD | GitHub Actions recommended | Build/deploy pipeline interface; no business data in build logs | Local validation/build remains possible; free hosted quota is not assumed | Choose runner/hosting, secret scope, approval gates, artifact retention |
| Container/reverse proxy | Docker and NGINX recommended | Deployment configuration around web, API, worker, database and TLS ingress | Local Docker Compose or direct local runtime | Choose hosting, TLS, network segmentation, patching, logs and availability |
| Database/queue | PostgreSQL and Redis recommended | PostgreSQL is source of truth; Redis dispatches jobs/cache only | Local PostgreSQL and Redis or a documented local substitute | Choose managed/self-hosted topology, backups, monitoring, recovery objectives and cost |
| Future business systems | WhatsApp, SMS, ERP/SAP/Tally and other future modules | Versioned connector modules with explicit data contracts and approvals | Stubs are not exposed as completed features | Evaluate each integration separately for access, legal/operational terms, cost and ownership |

## 4. Detailed integration flows

### 4.1 Maps and location display

The mobile operating system supplies location observations to the employee app. The app sends those observations to the FMS API; PostgreSQL retains accepted samples. Authorized map queries return filtered points to the admin portal, which renders them through the map adapter.

Location capture and map rendering are independent. A map provider outage must not prevent the app from queuing GPS records or the backend from storing them. The UI distinguishes a fresh point from a last-known/stale point and displays capture time. Route, distance, geocoding, geofencing, customer-visit duration, and tile-provider use are subject to company policy and provider terms.

The source requests a ten-minute default interval and configurable tracking. Mobile operating systems can suspend background execution or delay updates. The product records actual observation and receipt times, reports missing/stale state honestly, and never infers confirmed GPS disablement from silence alone.

### 4.2 Push notifications

Business modules create a notification intent in the same transaction as the relevant event. A worker renders a versioned template and sends via the configured push adapter. Delivery attempts and provider references are recorded. The notification remains visible in the admin/employee notification center even if push delivery fails.

Push categories include service-call assignment/reassignment/reminder/overdue, leave decisions, attendance reminders, location alerts, payroll/slip availability, announcements, account registration/approval, GPS sync failures, pending payroll, and critical errors.

For one continuous confirmed GPS-disabled incident, send the three prescribed employee messages at the configured cadence, then create one support email after notification three. Enforce the cap/deduplication in the FMS database, not only through a provider. Restoration closes the incident; a later incident gets a new notification sequence.

### 4.3 Email

All support-related emails go to Support@echelbee.in as specified. Events include admin recovery requests, employee account issues, confirmed location incidents, GPS/system failures, application errors, and support requests. Use branded HTML templates, a clear subject and timestamp, relevant employee identity, and an error reference where applicable.

The mail adapter receives only the minimum data needed. Reset/password tokens are never included in logs. Admin recovery emails identify the account and request time; the authorized support flow issues a separate single-use link with an unresolved expiry policy. Employee reset links expire after 15 minutes.

Store send intent, template version, recipient, timestamps, provider status, and a safe error reference. Do not mark a message delivered based only on enqueue success. Retries use deduplication and a bounded backoff policy; final failures are visible to an authorized operator.

### 4.4 Files and generated artifacts

The file adapter stores profile images, customer documents, service-call images/videos, leave support documents, service signatures/reports, and approved salary-slip PDFs. Each file has private metadata, checksum, owner relation, category, media type, size, scan status, and retention class.

The API authorizes upload and download against the owning record. Use short-lived upload/download targets or API-mediated streaming. Do not expose public buckets or permanent object URLs. Validate size and media type; define malware scanning, video limits, retention, deletion, and backup before production. A salary slip is generated from an approved payroll snapshot and is accessible only to an authorized administrator or the employee concerned.

### 4.5 Reports and document generation

Report generation is asynchronous for potentially large data sets. The report worker applies the same authorization and filter limits as the API, creates PDF/Excel/CSV artifacts, records status, and returns a temporary authorized download reference. Export creation and access are auditable for payroll, employee, and GPS data.

The PDF slip template uses verified company logo/address/contact details and includes the required employee, attendance, earning, deduction, net-pay, signatory, and digital verification fields. The architecture does not invent branding or statutory values.

## 5. Local development profile

Local development needs no paid provider:

- Store files locally or through a local object-storage emulator.
- Capture email in a local sink; do not deliver to real employees or Support@echelbee.in from development.
- Record push intents in a local sink; clearly label them as not delivered by a provider.
- Run PostgreSQL and Redis locally where available.
- Use mocked/simulator location only in isolated development data; never mix test coordinates with real employee records.
- Keep map-dependent business logic out of calculations so the system can be developed and exercised without map credentials.
- Keep PDF and CSV generation local; use test-only logo assets until official assets are supplied.
- Do not include production secrets in sample configuration.

These local adapters support development flows. They do not constitute proof of production email delivery, push delivery, map coverage, object-store durability, or background GPS behavior.

## 6. Production setup and operations

Before production, the company must choose each provider, assign an owner, provision separate environments, scope/rotate credentials, set usage limits, configure alerts, document outages and recovery, and approve the cost.

Operational monitoring should include:

- Provider authentication/credential failures
- Push/email queued, delivered, bounced, rejected, retried, and permanently failed counts
- Outbox and queue age/depth
- Object upload/download failures and orphaned objects
- PDF/export generation errors and artifact expiry
- Map API quota and response failures
- GPS synchronization lag and last successful sample by device/status
- Database backup completion and restore verification

Provider outages must not roll back accepted service reports, attendance events, approved leave, or payroll. Persist the business action and retry the external delivery separately.

## 7. Security and privacy controls

- Keep map, email, push, and storage credentials on the server or mobile build configuration where strictly required; never embed server secrets in client code.
- Restrict map keys by application/referrer/platform and API capability where the provider supports it.
- Restrict object storage to private access and least-privilege service identities.
- Encrypt sensitive data in transit and at rest; redact provider payloads and personal data from logs.
- Use environment separation so local/staging notifications cannot reach production recipients.
- Request background location permissions with clear purpose and visible status; collect only during company-authorized periods.
- Set retention and access policies for precise location, customer files, salary slips, email logs, notification logs, and generated exports.
- Do not upload employee/customer records to a provider unless the company has selected and approved that integration and its data use.

## 8. Decisions required

1. Production hosting, region, recurring budget, and operational owner.
2. Map provider/features, key restrictions, tiles, geocoding, directions, and cost.
3. Push provider/project, app distribution, device-token handling, and delivery expectations.
4. Email provider, sender/domain configuration, recovery ownership, and delivery/bounce monitoring.
5. File storage provider/region, media limits, scanning, lifecycle, backup and retention.
6. Supported mobile OS/device matrix and location tracking policy, including hours and retention.
7. PDF renderer, official brand assets, salary-slip verification method, and reissue policy.
8. Hosted CI/CD and artifact retention, if selected.
9. Production backup/recovery targets and whether database/storage are managed or self-hosted.
10. Separate scope and approval for future SMS, WhatsApp, ERP/SAP/Tally, AI, and vendor/customer portals.

No third-party account, payment, credential, or external data transfer is configured by this document.
