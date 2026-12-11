# Ech El Bee FSM — Phase 3 Lead-to-Revenue Platform

**Document date:** 26 November 2026  
**Status:** Zero-cost hybrid direction approved by the user on 26 November 2026; local foundation work may proceed  
**Scope:** MFD and IT lead discovery, CRM pipeline, customer conversion, outreach, tenders, quotations, and commercial history  
**Authority:** The Phase 3 requirements pasted in the current conversation; existing application and acceptance evidence in this workspace  

## 1. Executive summary

Phase 3 should add a sales and opportunity-management layer to the existing Ech El Bee Field Management System. It will have two distinct but connected business divisions:

1. **MFDs:** multifunction printers and related machines, supplies, installation, maintenance, service, and support.
2. **IT:** IT products, services, infrastructure, and solutions offered by Ech El Bee.

The system should collect prospective organizations from approved sources, preserve where each record came from, help an Admin qualify and assign leads, record outreach and follow-ups, prepare versioned quotations, and convert successful opportunities into the existing customer and machine workflows from Phase 2. A separate tender area should track GeM and other government opportunities, prepare bid checklists, and retain evidence and deadlines.

The request for “as many leads as available over the web” cannot safely mean unrestricted crawling of every website. Source terms, APIs, privacy obligations, quotas, and data reuse rights vary. The proposed design uses an approved source list and source-specific adapters. Google Maps/Places content is specifically unsuitable as a bulk lead-export source under Google's current restrictions. GeM and CPPP show public tender information, but this review did not find a documented, generally available GeM read API or permission for automated harvesting. The first GeM workflow should therefore link to official bid pages and support controlled human review unless GeM confirms an authorized integration route.

The current Firebase project is documented as Spark/no billing, while scheduled Firebase Functions require the Blaze plan and a linked billing account. That creates a direct decision: **all-day server-side crawling needs either a verified existing MilesWeb scheduled-job capability or approval for a billable cloud backend**. No billing change, paid provider, lead outreach, or live-data change is included in this plan.

## 2. Current-state findings

### 2.0 Approved zero-cost hybrid direction

The user approved proceeding with Google and Firebase together, without adding cost. The implementation boundary is:

- **Firebase Authentication and Firestore remain authoritative** for the portal's users, leads, tenders, quotations, permissions, and audit history.
- **Google Drive stores business files** such as approved quotation templates, tender documents, and exported reports. Drive links and file references are stored with the related Firestore record.
- **Google Sheets is an import/export and review tool**, not the authoritative live database. The first version may accept a spreadsheet exported from Drive/Sheets, preview and validate it, then import reviewed rows into Firestore. Exports can be opened in Google Sheets and saved to Drive.
- **No Firebase billing upgrade, paid API, paid data source, paid WhatsApp provider, or live outreach is authorized.** No automatic connector will write directly into the production database until its identity and permissions are designed and reviewed.
- If Google Apps Script is used for scheduled source checks, it is a bounded, source-approved staging worker with its own quotas. It may write a reviewed result sheet; the portal imports approved rows into Firestore. This is not an unattended, continuous crawler and does not make arbitrary web scraping permissible.

This split avoids replacing employee login and Phase 1/2 data access with spreadsheet sharing. It also means Google files and Firestore records remain separate services; the app must show the associated Drive link and import/export state clearly.

### 2.1 Existing application

The current trial is a Flutter/Dart application targeting Android and web, using Firebase Authentication and Cloud Firestore. Workspace notes identify Firebase project `ech-el-bee-fsm`, Firestore region `asia-south1` (Mumbai), and the Spark plan. The Firebase Functions source is Node.js 20/TypeScript. It includes privileged examples such as PIN authentication and service intake, but the current handoff says Functions are not deployed because deployment requires Blaze. The Flutter clients currently access Firestore directly for many workflows; Phase 3 must not put source-crawling or provider secrets in that client.

Historical planning snapshot (written before the Phase 3 release): the deployed/preview status had not yet been reconciled, and the 25 November acceptance report did not prove that the live files, current Flutter source, and Firebase rules were the same build. This was resolved for the Phase 3 foundation release: see section 14 for the deployed build and rules status.

### 2.2 Existing data and useful boundaries

The current Firebase collections and code references include `users`, `customers`, `machines`, `serviceCalls`, `attendance`, `attendanceDays`, `leaveRequests`, `salaryRecords`, `payrollEntries`, `holidays`, `notifications`, `auditLogs`, and related support/monitoring collections. Phase 3 should add prospect and sales records without misusing employee or service-call records.

Recommended relationship:

- A **lead** is a prospective organization/opportunity, not yet an approved customer record.
- A **won** lead may be converted to an existing `customers` record, with a stored `convertedCustomerId` and a duplicate check.
- Products/machines sold or installed remain linked to the Phase 2 `machines` and service-work history once the customer is converted.
- A **tender** is its own opportunity record linked to a lead/customer where applicable; it is not a service call.
- A quotation is an immutable, versioned commercial snapshot. Changing today's product price must not rewrite the price previously sent.

### 2.3 Phase 1/2 status and prerequisite risk

The latest acceptance report in the workspace states **Phase 1 and Phase 2 are not fully accepted**. It records Admin-side evidence for selected work-order actions, but employee PIN failures blocked assignment-to-completion and payroll journeys. It also records that the live customer directory was not visible in the tested portal, the payslip output did not match the supplied Option A format, Android location was not tested without a physical device, and the Phase 2 run did not repeat the public service-form/mail flow. These are not Phase 3 features, but they matter because Phase 3 must convert leads into customers and must not break current field operations.

The customer/machine Excel workbook and sales quotation format are still listed as pending in the Phase 2 scope. Phase 3 can define import and quotation capabilities, but it cannot reproduce the exact customer mapping or quote document until those source files and pricing rules are supplied.

### 2.4 Existing design-document mismatch

`PROJECT_ARCHITECTURE.md`, `DATABASE_DESIGN.md`, and `API_DESIGN.md` describe a proposed Next.js/NestJS/PostgreSQL system. The current running trial is Firebase/Flutter and does not contain that PostgreSQL/NestJS backend. This Phase 3 proposal follows the current Firebase/Flutter trial. If the business intends to replace it with the earlier proposed stack, that is a separate architecture decision with migration and cost implications.

## 3. Phase 3 requirements map

| Requested capability | Proposed product behavior | Main dependency / unresolved input |
|---|---|---|
| Separate MFD and IT divisions | Separate saved views, product-fit fields, templates, metrics, and pipeline filters; shared lead identity and activity history | Initial product/service catalog for each division |
| Location-wise discovery throughout the day | Backend scheduled source jobs for configured cities, districts, PIN codes, and sectors; per-source permitted cadence and status | Geography list, source permission, scheduler/hosting, and cost choice |
| On-demand crawl | Admin selects division, location, sector, source, and keywords; sees progress, records, quota, and errors | A permitted source connector and backend runtime |
| MNCs, hospitals, schools, and other prospects | Sector tags and source-specific search strategies; no promise of exhaustive internet coverage | Sector priority and approved source list |
| “Jobber market” | Add only after the exact service/source is identified | User clarification required; do not guess what this means |
| Email from `marketing@echelbee.in` | Draft, preview, human approval, send, delivery/bounce state, replies/follow-up, unsubscribe/suppression | Mail host/API, DNS authentication, sending limits, recipient policy, and budget |
| WhatsApp contact | Official WhatsApp Business route with recorded permission, approved templates where needed, opt-out, human approval, and delivery events | Meta Business account/number, explicit opt-in evidence, current price, and template approval |
| GeM tenders | Search/record official listing URL, buyer, category, bid number, deadline, corrigenda, eligibility checklist, owner, and decision; human prepares and submits bid | GeM account workflow and confirmation of any authorized API or automation |
| Quotations and prices | Product/price catalog plus immutable, versioned quotations and generated PDF snapshots | Exact quote template, currency/tax rules, discount authority, validity and approval thresholds |
| Keep every business detail | Audit trail for source facts, price snapshots, changes, approvals, messages, files, and outcomes | Retention and deletion policy; storage budget |
| Connect to Phase 2 | Convert won lead into existing customer record, link machine and future service/installation records, avoid duplicate customer profiles | Live customer directory availability and current deployed schema |

## 4. Source inventory and feasibility

“Available on the web” does not automatically mean a source allows bulk collection, persistent storage, or marketing contact. A source connector is enabled only after its access method, terms, allowed fields, rate limits, freshness, and data retention are recorded.

| Source class | What it can provide | Proposed access | Feasibility / cost | Phase 3 position |
|---|---|---|---|---|
| Customer/lead spreadsheet supplied by Ech El Bee | Existing customers, known prospects, machines, contacts, commercial history | Admin-reviewed CSV/XLSX import with column mapping, validation, deduplication, and import report | No external provider fee; engineering and file-storage usage still apply | Best first source; pending workbook and column definitions |
| GeM BidPlus | Public GeM bid and reverse-auction listings, bid documents, corrigenda, and status information | Admin opens and reviews official listing; record official URL and selected tender details. Investigate an approved feed/API with GeM before automation | Public listing is visible, but no generally available official read API or crawl permission was established in this review. Authorized API/partner access is unknown | Build a tender tracker and official-link workflow first; no login automation or bid submission |
| Central Public Procurement Portal (CPPP) | Official tender enquiries, corrigenda, and award notices | Official portal link and manually reviewed or explicitly permitted export/feed | Public portal exists; automated extraction rights, limits, and interface must be verified | Candidate official tender source; use a documented permitted interface only |
| Organization websites | Organization names, sector, public business contact pages, products/services, and tender/news notices | Explicit source allowlist; check site terms/robots and technical controls; low-frequency collection only when allowed | Variable; no universal API, schema, cost, or completeness guarantee | Candidate after per-site approval; save URL and collection date |
| Licensed B2B lead provider | Structured account/contact data and potential source/refresh metadata | Provider API or licensed export | Commercial fees and reuse terms vary; must be quoted and reviewed | Optional later connector; never assume a free quota or resale right |
| Google Maps / Places | Place lookup and display inside a Maps-integrated experience | Do not bulk collect Places results into the CRM | Google's current policies prohibit exporting, scraping, indexing, or storing business names/addresses from Maps content outside permitted exceptions | Excluded as a bulk lead source; may only be considered for a compliant in-app map use case |
| Social networks, job boards, and unspecified directories | Potential public organization signals | Official APIs or licensed data only | Platform-specific restrictions and changing quotas; no approved universal crawl method | Not enabled by default; source-by-source review required |
| “Jobber market” | Unknown | None until identified | Unassessable | Open decision |

References: the [GeM BidPlus public bid listing](https://bidplus-global.gem.gov.in/), the [GeM terms and conditions](https://assets-bg.gem.gov.in/resources/upload/shared_doc/gtc/general-te-1675401798.pdf), the [CPPP ePublishing portal](https://www.eprocure.gov.in/epublish/app), and [Google Places API policies](https://developers.google.com/maps/documentation/places/web-service/policies).

**Source-crawl rule:** No generic spider that follows arbitrary links. Use a registry of individually approved sources. For each source store owner, access mode, policy URL, approved fields, max rate, schedule, terms review date, retention rule, credential reference if any, and whether data may be persisted or used for outreach. Disable a source automatically when its terms change, it returns access-denied/captcha challenges, or its error/complaint threshold is reached.

## 5. Proposed system architecture

### 5.1 Recommended fit with the current trial

Keep the Flutter Admin/web interface and Firebase Auth/Firestore currently in use for the first Phase 3 release. Add a trusted server-side integration layer for crawling, messaging, imports that need privileged validation, and quotation generation. Do not connect a browser session directly to crawlers or store provider secrets in Flutter, Firestore client-readable settings, public website files, or source control.

```mermaid
flowchart LR
  Admin[Flutter Admin / Sales portal] --> Auth[Firebase Auth + role checks]
  Auth --> API[Trusted Phase 3 API]
  API --> FS[(Firestore: leads, tenders, quotes, audit)]
  API --> Jobs[Scheduled dispatcher + on-demand jobs]
  Jobs --> Adapters[Allowlisted source adapters]
  Adapters --> Sources[GeM / CPPP / approved directories / provider APIs]
  API --> Mail[Marketing email adapter]
  API --> WA[Official WhatsApp Business Platform]
  Mail --> Webhooks[Delivery / bounce / reply events]
  WA --> Webhooks
  Webhooks --> API
  API --> Files[Private quotation / tender file storage]
  FS --> Phase2[Existing customers, machines, service calls]
```

**Runtime options under the approved no-cost approach:**

1. **Current zero-cost path:** Firebase Spark for the application database and roles; Drive/Sheets for files and controlled spreadsheet movement. If a suitable existing MilesWeb cron facility is confirmed as already included in the hosting plan, it may stage results into Sheets after a security and source-policy review.
2. **Optional Apps Script staging:** A time-driven Apps Script owned by a company-controlled Google account can check only approved source APIs/pages in short batches and write source evidence to a dedicated Sheet. Its creator owns the trigger and its daily quotas apply. This is a pilot option, not a guarantee of continuous collection or direct portal synchronization.
3. **Deferred paid option:** Firebase Functions/Cloud Scheduler remain out of the current release because they require a linked billing account. They may be reconsidered only if the user later changes the no-cost constraint.

The proposed single dispatcher reduces scheduler-job count, but the crawler's invocation, CPU, network egress, Firestore reads/writes, source APIs, storage, and email/WhatsApp may still incur charges. Cloud Scheduler currently includes three jobs per Google billing account at no charge; additional jobs are priced at $0.10 per job per month. Current rates must be checked again at approval. [Firebase scheduled function guidance](https://firebase.google.com/docs/functions/schedule-functions) and [Cloud Scheduler pricing](https://cloud.google.com/scheduler/pricing) describe these requirements.

### 5.2 Module boundaries

| Module | Owns | Must not own |
|---|---|---|
| Lead CRM | Lead profile, source evidence, division, fit, owner, pipeline state, tasks/follow-ups | Customer service status, employee payroll, or raw provider credentials |
| Source registry and crawl center | Approved connectors, schedule, quotas, crawl jobs/results/errors, deduplication queue | Arbitrary web browsing or bypassing site controls |
| Product catalog | MFD/IT products and services, model/specification, controlled current price, tax/discount metadata and approval policy | Historical quotation values after sending |
| Quotations | Drafts, approval, generated versions, price snapshots, send/outcome history | Silent edits to already-issued PDFs or invented quote terms |
| Outreach | Approved templates, recipient eligibility, permission/suppression, drafts, send approvals and delivery events | Sending directly from client devices or messaging a scraped number without recorded permission |
| Tender desk | Tender source, bid details, deadline, fit, document checklist, decision and submission evidence | GeM login credentials, automatic declarations, or unapproved bid submission |
| Customer conversion | Duplicate search and controlled conversion into existing `customers` record | Creating a second customer identity without review |
| Reports | Aggregates and exports for pipeline/source/quote/tender outcomes | Editing source business records |
| Audit and policy | Append-only actor/action/time/before-after evidence, source rules, retention and export logs | Storing passwords, tokens, or unnecessary full contact payloads in logs |

### 5.3 Proposed Firestore data groups

Names below are logical collection candidates, not a migration or authorization decision. Exact fields and indexes should be reviewed before implementation.

| Collection | Main record purpose |
|---|---|
| `leadSources` | Approved source, division/sector/geography scope, policy reference, access mode, cadence, quota, enablement, and last review |
| `crawlRuns` | Run ID, source, query/geography, started/finished times, state, counts, budget/quota, errors, and source snapshot reference |
| `leads` | Organization and public business facts, division, sector, location, fit score/reason, provenance, owner, status, next step, contact permission flags, customer-conversion link |
| `leadEvents` | Append-only stage changes, assignment, notes, calls/meetings, merge decisions, and audit references |
| `productCatalog` | MFD and IT products/services, model/spec, units, effective price entries, and approval fields |
| `quotations` | Lead/customer, quote number, current lifecycle state, owner, and current approved version reference |
| `quotationVersions` | Immutable line items, machine/service description, quantities, unit price, discounts, tax, validity, totals, terms, PDF reference, and approval/send evidence |
| `outreachMessages` | Recipient, channel, template/version, approval, send result, provider IDs, bounce/reply, and suppression check |
| `contactPermissions` | Channel and message category, source of permission, exact wording/version, timestamp, proof reference, withdrawal, and status |
| `doNotContact` | Normalized suppression key, channel, reason, date, and actor; consulted before every send/import merge |
| `tenders` / `tenderEvents` | Official tender identity/URL, buyer, category, dates, evidence, eligibility checklist, owner, decision, draft files, corrigenda, and final human action record |
| `importBatches` | Uploaded file metadata, field mapping, validation errors, duplicate decisions, counts, and import actor |
| `auditLogs` | Actor, operation, record, timestamp, change summary, approval, export, and correlation/job ID |

Large original tender/quotation files should use a private file store, with Firestore retaining authorized metadata and checksum. Never store a full PDF/base64 file in an ordinary Firestore document. Quotation versions are immutable; corrections create a new version.

### 5.4 Role model and data access

The current trial primarily uses `admin` and `employee`. This proposal adds an optional **Sales** role for prospect, outreach, quotation, and tender work. Recommended default: Super Admin configures sources/permissions/budget; Admin manages pipeline and approvals; Sales sees assigned leads and drafts but cannot approve their own quote or send their own campaign without a separate approver; Employees see only their existing Phase 1/2 functions. If Sales role is not approved, keep the feature Admin-only at first.

Firestore rules must explicitly protect every new collection. Browser-side hiding is not security. Crawlers and message adapters write only from trusted server identities. Additive schema rollout, indexes, backup, and rollback plan precede any live migration. The current broad Admin authority should not become an implicit permission for every employee or salesperson.

## 6. Lead lifecycle and operational data flows

### 6.1 Scheduled and on-demand discovery

1. Admin configures a source already approved in `leadSources`, with division, sectors, location, search terms, field list, schedule, and per-run cap.
2. A backend dispatcher creates an idempotent `crawlRuns` record, checks source health and quota, and calls only the configured adapter.
3. The adapter retrieves permitted records, normalizes organization names/domains/phones/addresses, and attaches source URL, source ID, retrieval time, and supporting excerpt/evidence.
4. The system checks duplicates using source IDs, normalized domain/name, and reviewed phone/address matches. Potential duplicates go to a human review queue; automatic merges are prohibited in the first release.
5. Leads enter **New**. A transparent fit score lists its factors and missing facts; it never invents a contact, budget, machine need, or decision-maker.
6. Admin assigns owner and next action, then records review, contact, meeting, quotation, won/lost, and do-not-contact transitions in history.
7. A Won lead can be converted to the customer register after a duplicate check. The lead and its quote history remain linked for reporting.

### 6.2 Proposed lead stages

`New → Review → Qualified → Assigned → Contacted → Responded → Meeting → Quotation → Won/Lost`

`Do Not Contact` is a global suppression state and cannot be removed by a bulk import. Reopening it requires a documented authorized review of a new, valid permission basis. Any stage can be corrected by an authorized actor with a reason; previous stage events remain visible.

### 6.3 MFD and IT qualification

Shared fields: organization, sector, location, website, public business address, source evidence, owner, follow-up, contact permission, and status.

MFD qualification candidates: current printer fleet if publicly volunteered, approximate device count, office sites, expected print volume, machine models, supplies/service fit, installation/service coverage, warranty/AMC opportunity, and tender relation.

IT qualification candidates: service/product category, organization need as stated by the lead, site count, current environment only if provided by the organization, requested capabilities, timeline, technical owner, procurement method, and supporting documents.

These are prompts for a salesperson to record. The crawler must not infer a person's private attributes or present a model-generated guess as a verified business fact.

### 6.4 Dashboard and reports

The combined home screen should show MFD and IT totals with clear links into each pipeline: new/review/qualified/assigned/contacted/responded/quoted/won/lost, overdue follow-ups, high-fit leads, source freshness and failures, open tenders/deadlines, quotation value by stage, recent wins, and current sender/crawl health. Each card opens the filtered detail list. Data should show last refresh time and source confidence.

Reports: conversion by source/division/location/sector/owner; source yield and duplicate rate; crawl freshness/errors; quote win/loss and revision history; follow-up workload; tender deadlines and outcome. Export authorization and export history are logged.

## 7. Outreach safeguards and integrations

### 7.1 Email from `marketing@echelbee.in`

Proposed flow:

1. A salesperson drafts from an approved MFD/IT template and selects an eligible lead.
2. The portal previews the exact rendered message, recipient, source, personalization values, sender, and opt-out wording.
3. A separate authorized reviewer approves the message or campaign. No auto-send as a consequence of crawling or lead creation.
4. The server checks suppression, duplicate contact window, address validity, volume cap, and approval freshness before dispatch.
5. The server sends through the verified provider; provider secrets are in server-side secret storage. Delivery, bounce, complaint, reply, and opt-out events update the activity log.

Before implementation, verify who hosts `marketing@echelbee.in`, supported SMTP/API access, outbound rate limits, authentication records (SPF/DKIM/DMARC), bounce/complaint webhooks, and the existing mailbox plan. The workspace contains no marketing-mail credential or verified marketing provider configuration. Do not reuse a password in code, a Flutter build, public_html, or Firestore. Default to human-reviewed one-to-one or small-batch outreach; campaign send limits and local legal review remain decisions. Do not add open-tracking pixels by default.

### 7.2 WhatsApp

Use only the official WhatsApp Business Platform/API if this channel is approved and configured. A number visible on the web is not evidence that its owner agreed to receive WhatsApp marketing. The official WhatsApp Business Messaging Policy says a business may contact a person only after the person gave the number/username and opted in to receive subsequent messages or calls; it also recommends clear, category-specific opt-in and opt-out. Store permission evidence before enabling the send action. Honor opt-outs immediately, show the business identity, use templates and message windows according to current Meta rules, and keep a human approval step.

Do not automate a personal WhatsApp account or WhatsApp Web. No scraped-number bulk sends. The current Meta platform overview exposes the Cloud API, templates, webhooks, and a pricing route; pricing and provider/BSP charges can change, so retrieve the current India rate card and any intermediary fees before approval. The official [WhatsApp Business Messaging Policy](https://whatsappbusiness.com/policy/) and [WhatsApp Business Platform overview](https://developers.facebook.com/documentation/business-messaging/whatsapp/overview/) are the starting references.

### 7.3 GeM and other government tenders

The public GeM BidPlus page and CPPP ePublishing page provide official tender discovery surfaces. CPPP states that it publishes tender enquiries, corrigenda, and award details. This review did not establish an officially documented open GeM search API or automated bid-submission API. Before implementation, confirm current GeM terms, account permissions, approved exports/notifications/API, and whether any partner integration is available.

The proposed tender journey is: source link → saved tender and retrieval time → deadline/corrigendum monitoring where permitted → extraction/checklist → MFD/IT fit assessment with evidence → assigned reviewer → document readiness → draft response package → authorized person signs in to the official portal and reviews every declaration, price, eligibility statement, and attachment → person submits the bid → portal reference and final status are recorded.

The app must not bypass sign-in, MFA, CAPTCHA, access controls, or portal terms; store GeM passwords; auto-accept declarations; or submit a binding bid. Autofill is only a later option if the portal explicitly permits it and the user approves each final action. If automated retrieval is not authorized, the supported workflow is an official link plus manual tender upload/data entry. Use the current GeM terms and the bid-specific terms, not an old captured template.

### 7.4 India privacy and records

Treat named business contacts, their direct email/phone, message permission, and interaction history as protected personal data when they identify a natural person. Collect only necessary business-contact data, preserve source and collection date, explain why it is stored, implement correction/deletion/suppression workflows, and define retention by record class. Do not use public availability as automatic consent for marketing.

The Digital Personal Data Protection Act and Rules have a staged commencement timeline. The 13 November 2025 commencement notification places many substantive provisions 18 months after publication (13 May 2027), while some provisions begin earlier. Build the Phase 3 notice, rights, consent/permission evidence, security and deletion capabilities now, and get Indian legal review before production outreach; do not treat this architecture note as a legal opinion. Sources: [MeitY DPDP Rules 2025](https://www.meity.gov.in/documents/act-and-policies/digital-personal-data-protection-rules-2025-gDOxUjMtQWa?pageTitle=Digital-Personal-Data-Protection-Rules-2025%C3%AF%C2%BF%C2%BC) and the [commencement notification](https://www.meity.gov.in/static/uploads/2025/11/c56ceae6c383460ca69577428d36828b.pdf).

## 8. Product, quotation, and customer conversion

### 8.1 Product catalog and price controls

Maintain division-specific catalog entries with product/service name, MFD model or IT scope, description/specification, unit, current approved price, currency, tax treatment, effective dates, availability, and product-owner. Every price change records actor, reason, approval, and start date. Product cost/margin fields, where used, are visible only to authorized roles.

The system must not invent a price, tax rate, discount, warranty promise, installation charge, payment term, or quote validity. Each quote snapshots all values and terms that were approved at issuance. Any correction makes a new version and preserves the prior version/PDF.

### 8.2 Quotation workflow

`Draft → Internal Review → Approved → Issued → Revised / Accepted / Declined / Expired`

The Admin chooses lead/customer, division, products/services, quantity, price source/effective date, discount, tax, validity, payment terms, delivery/installation, warranty, and attachments. A reviewer approves discounts/terms based on a configurable authority matrix. The generated PDF must follow the exact company-provided quotation format and receive a unique number. Sent version, recipient, method, timestamp, delivery state, response, and reason-lost are kept.

The exact sales quotation template and the customer workbook are not in the current workspace. Before implementation, obtain the approved template and confirm tax wording/structure, currency, quote numbering, revision labels, discount approvals, and who can issue a quote.

### 8.3 Customer and Phase 2 linkage

At lead conversion, search existing customers using normalized organization name, GSTIN if available, domain, and approved contact/address keys. Show possible matches to Admin; do not merge automatically. Convert the lead to the selected existing customer or create a new one with an audit event. Keep all lead and quotation events. Future machine sale/installation and service-call records should reference the same customer/machine identifiers.

## 9. Security, privacy, and reliability controls

- **Authorization:** Role and record ownership checks at API and Firestore rules; Admin/Super Admin controls for source, prices, templates, send, export, and bid-review actions.
- **Trusted writes:** Source connectors, email sends, WhatsApp, quote numbering, and approval transitions run on trusted server code, not direct client Firestore writes.
- **Secrets:** Use Secret Manager or an equivalent server-only secret store. Never package tokens, SMTP passwords, Meta tokens, GeM login credentials, or service-account keys in Android/web code or MilesWeb public folders.
- **Source isolation:** Per-source allowlist, rate limits, backoff, timeout, circuit breaker, policy-review date, pause switch, and crawl budget. Stop on CAPTCHA/access challenge; do not work around it.
- **Data correctness:** Preserve source URLs and retrieval times; mark unverified fields; log deduplication and merges; keep issued quotations immutable; use idempotency keys for crawls and sends.
- **Messaging safety:** Separate draft and approval; suppression/opt-out before each send; duplicate/frequency caps; test recipient sandbox; operator-visible failed delivery; no contact from a source record lacking eligibility.
- **Audit:** Record who changed a stage, price, quote, tender, source setting, permission, template, or approval, plus timestamp and reason. Redact credentials and unnecessary contact contents.
- **Retention:** Define per-type retention for unqualified leads, suppressed contacts, tenders, quotations, attachments, delivery events, and backups. Deletion of a person’s record must not silently remove a legal/commercial record that must be retained; define a restricted minimal record or legal hold with counsel.
- **Backup and recovery:** Back up Firestore/business exports and private PDFs; encrypt, restrict, test restore, and record recovery point/time objectives. Do not treat a spreadsheet export as a complete backup.
- **Monitoring:** Dashboard for crawl freshness, jobs due/running/failed, quotas, external-source outages, provider delivery, webhook health, cost estimate, and storage growth.

## 10. Cost and zero-cost development approach

| Cost area | Zero-cost development path | Production/cost trigger |
|---|---|---|
| Flutter and Firebase data model | Flutter SDK, Firebase Emulator Suite, synthetic records, and existing Spark database quotas | More Firestore usage, file storage, or trusted server features; review Firebase quota/pricing and set budget controls |
| Scheduled backend | Local emulator/manual run in development; design source adapters without recurring production calls | Firebase scheduled Functions require Blaze/billing. Cloud Scheduler has 3 jobs per billing account included; additional jobs are currently $0.10/job/month, and function/runtime/Firestore/network usage may add cost. A verified MilesWeb cron could be an alternative, but the account plan has not been checked |
| Lead-source data | User-provided Excel, manual public tender links, and source-approved free exports | Licensed datasets, paid APIs, provider subscription, usage quotas, or per-record fees |
| Maps/geocoding | Use plain city/district/PIN filters; no map service needed to begin | Map/geocoding requests may be billable; Maps data cannot be repurposed as a bulk CRM dataset |
| Email | Use existing marketing mailbox only if its plan supports authenticated SMTP/API, deliverability, and required volume | Provider overage, transactional email provider, dedicated IP, or mailbox upgrade. Cost unknown until mail host and volume are confirmed |
| WhatsApp | No charge-free assumption; develop using test number/test recipients only if current Meta test setup permits | Meta per-message rates and/or BSP fees, business verification, number, approved templates. Obtain current Indian rate card before enabling |
| Files/PDFs | Synthetic files; keep metadata and small test artifacts | Private object storage, backups, bandwidth, or larger document retention |
| Operations | Open-source tests and local staging | Monitoring, incident response, account management, support and legal review |

Firebase's current comparison distinguishes Spark from Blaze; Cloud Functions for Firebase requires a billing account/Blaze even though it has no-cost usage allowances. Firebase states budget alerts do not cap charges; configure service limits/spend controls where available and monitor cost before any crawl is enabled. Sources: [Firebase pricing plans](https://firebase.google.com/docs/projects/billing/firebase-pricing-plans), [Cloud Functions FAQ and billing](https://firebase.google.com/docs/functions/faq-and-troubleshooting), and [scheduled Functions](https://firebase.google.com/docs/functions/schedule-functions).

### Approved release-cost default

Keep Phase 3 within current no-cost services. Use Firestore for application data; Drive for files; Sheets for manual/reviewed imports and exports. Use a bounded Apps Script/MilesWeb job only after confirming that it is included in an existing plan and the source permits the retrieval. If these options cannot provide a compliant scheduled job, scheduled crawling stays off. Automated WhatsApp and paid lead-data providers stay off. Email sending is not enabled until the existing `marketing@echelbee.in` provider is verified and an approved sending workflow is defined.

## 11. Phased implementation roadmap

The user has authorized isolated local implementation using the no-cost Google + Firebase direction. Production deployment, billing changes, external crawling, and real outreach remain gated by the inputs and service constraints below.

### Phase 3.0 — Gate and data readiness

- Confirm actual production portal/build/rules and resolve the Phase 1/2 acceptance blockers that affect customer conversion or shared authentication.
- Obtain the customer workbook, approved quotation template, MFD/IT catalog and price source, initial geography/sector list, and definition of “Jobber market.”
- Approve source allowlist, privacy/permission approach, email sender configuration, WhatsApp decision, tender procedure, retention, role model, and cost ceiling.
- Select runtime (verified MilesWeb scheduled task, Firebase Blaze, or no scheduled crawling) and document monitoring/rollback.

**Exit:** Inputs and billable dependencies are approved; no production data is changed in this gate.

### Phase 3.1 — CRM foundation and manual lead intake

- Add MFD/IT lead records, owner, statuses, notes, follow-ups, source evidence, search/filter, duplicates review, audit trail, and role checks.
- Implement controlled CSV/XLSX import with mapping preview, validation report, idempotent re-import, and reversible batch review.
- Add dashboard counts and simple export with authorization.

**Exit:** Synthetic/manual leads can move through the pipeline; data boundaries and duplicate tests pass; no external crawl or send required.

### Phase 3.2 — Product catalog, quotation versions, customer conversion

- Add controlled catalog/price history and quote approvals.
- Generate PDF from the supplied approved template; record immutable version and approval.
- Convert a Won lead to the existing customer register with duplicate review and link future machine/service records.

**Exit:** Old quote versions remain unchanged; totals reconcile; no unauthorized discount or customer duplication occurs.

### Phase 3.3 — Approved source connectors and on-demand discovery

- Start with one low-risk source the business has approved and for which access terms/fields are confirmed.
- Add manual GeM/CPPP tender capture or an authorized feed; add geography/sector filters and source evidence.
- Add Admin on-demand job progress, retry/error/quota display, deduplication review, and source pause control.

**Exit:** Connector returns only permitted fields, uses source limits, produces reproducible provenance, and stops safely on access challenge or quota failure.

### Phase 3.4 — Scheduled discovery and monitoring

- Enable the approved server scheduler/runtime.
- Run bounded source-specific schedules during the configured day; one dispatcher processes due jobs and persists every result/state.
- Add source health, freshness, missed-run, error, and quota dashboards plus crawl caps and emergency stop.

**Exit:** Job continues without an Admin browser session, never overlaps itself for the same source/query, and pauses at configured spend/rate limits. Exact schedule depends on source permissions.

### Phase 3.5 — Email and WhatsApp workflows

- Verify sender, mail provider, authentication, webhook and suppression state; build templates and sandbox test flows.
- Configure the official Meta Business integration only after owner/number verification, opt-in capture and budget approval.
- Add separate human approvals, caps, duplicates, opt-out, delivery/bounce/reply events, and campaign audit.

**Exit:** No send can occur without approval, eligible channel status, and a sandbox/approved test recipient. Production use starts only after the owner approves a specific campaign.

### Phase 3.6 — GeM assistance and reporting

- Add tender requirement extraction with evidence links, deadline/corrigendum tracking where permitted, fit assessment, checklist, document pack, and status history.
- Add bid-response draft organization; authorized human reviews all commercial/legal claims and submits on official portal.
- Complete combined MFD/IT/lead/quote/tender reporting and export controls.

**Exit:** Tender data is traceable to official records; the portal never submits a bid or makes a declaration on behalf of the business.

## 12. Test plan and acceptance criteria

No tests were run as part of this planning review. Before release, the implementation should have automated and human acceptance evidence for:

1. **Regression:** Admin and employee sign-in, account roles, field-call assignment/hold/resolve, installation, report PDFs, customer/machine links, attendance/leave/payroll areas, and relevant security rules. Mark physical-device location/call tests separately and do not claim them as passed without a device.
2. **Lead imports:** valid/invalid rows, missing emails, duplicate batches, case/spacing normalization, customer collisions, dry-run, rollback, and batch audit.
3. **Source adapters:** source policy/version recorded, only permitted fields stored, provenance completeness, source rate limit/backoff, stale data indicators, network failures, timeouts, CAPTCHA/access-denied stop, empty results, and retry idempotency.
4. **Dedupe and scoring:** same source ID, same domain, spelling variants, unrelated entities with similar names, review queue and no silent merge; every score has an explainable reason and unknowns stay unknown.
5. **Pipeline and permissions:** all valid/invalid stage transitions, owner assignment, reassignment history, employee data isolation, Sales role boundaries, Admin/Super Admin approval and audit.
6. **Email:** rendered-template preview, recipient and sender validation, approval, send caps, duplicate/frequency cap, sandbox delivery, bounce, complaint, reply, unsubscribe, suppression after import, provider outage, and secret/log redaction. No real campaign in acceptance tests.
7. **WhatsApp:** no permission → action blocked; valid permission evidence → draft; template approval, send approval, provider status, opt-out, duplicate prevention, rate/price estimate, token failure, webhook replay, and sandbox test number. No actual prospect message in testing.
8. **Quotation:** independently verify subtotals, discounts, tax, rounding, validity, approved template layout, unique number, revision immutability, delivery record, and permissions. Use test catalog prices only.
9. **GeM:** test tender capture from official URL, deadline/timezone, corrigendum update, required document checklist, source evidence, access failure, and human review. Confirm no automated login/declaration/bid submission.
10. **Resilience and cost:** worker restart, duplicate trigger, job overlap, provider outage, Firestore rule denial, backup/restore, storage failure, scheduler pause, quota cap, budget alerts, run history, export access, and rollback.

Each case reports **Pass, Fail, Blocked, or Not Run**, with role/device/build, test data class, evidence, reproduction steps, and cleanup. Use synthetic organizations and sandbox/test recipients. Do not contact prospects, create binding quotations, or submit tenders during acceptance.

## 13. Unresolved-decisions register

Recommended defaults are provided to make approval efficient. The owner can replace any recommendation before implementation.

| ID | Decision required | Recommended default |
|---|---|---|
| P3-D01 | What exact website/platform is “Jobber market”? | Identify the exact URL/service and intended lead fields before adding a connector |
| P3-D02 | Initial geography: Jaipur only, Rajasthan, or broader India? | Pilot Jaipur + nearby selected Rajasthan cities, then expand by source and budget |
| P3-D03 | Which business sectors should launch first? | MFD and IT separately; prioritize hospitals, schools, and named MNC/account lists supplied by Admin |
| P3-D04 | Which sources may be crawled and under what access rights? | Start with the customer workbook, GeM/CPPP official links, and individually approved organization websites; exclude arbitrary web crawling and Google Maps data export |
| P3-D05 | How should all-day crawling run without current Firebase billing? | **Resolved for now:** keep the strict no-cost limit; use only a verified already-included MilesWeb cron or bounded Apps Script staging job. Otherwise use reviewed imports and leave scheduled crawling off |
| P3-D06 | Is there a monthly ceiling for cloud, data, email, WhatsApp and storage? | Set a low explicit monthly cap and stop sources/sends when the cap is approached; budget alerts alone are not a hard cap |
| P3-D07 | What does `marketing@echelbee.in` use and what is its authorized send limit? | Verify provider, credentials path, SPF/DKIM/DMARC, bounce behavior, and recipient policy before connecting |
| P3-D08 | Will WhatsApp marketing be enabled? How will opt-in be captured? | Enable only through official WhatsApp Business Platform, with explicit recorded opt-in, channel-specific suppression, templates, and a send-cost cap |
| P3-D09 | May any email be sent to a publicly listed address without a prior marketing opt-in? | Do not automate bulk email; require human-reviewed business relevance, suppression/opt-out, and legal review before outreach policy is approved |
| P3-D10 | What GeM account process and assistance level is required? | App tracks and prepares; an authorized seller manually reviews and submits. No stored credentials or unattended submission |
| P3-D11 | What are the MFD/IT product list, model/specs, prices, taxes, quote validity, warranty and discount authorities? | Import only owner-approved catalog/price data; lock issued quote snapshots |
| P3-D12 | What is the approved quotation format and numbering policy? | Use the exact supplied template; no final quote generation until provided and mapped |
| P3-D13 | Is a Sales role needed, or Admin-only? | Admin-only first; add Sales with least privilege if required |
| P3-D14 | What retention applies to unqualified leads, contacts, messages, tenders, quotes, and attachments? | Retain commercial history by approved business/legal schedule; provide source-specific deletion and do-not-contact handling |
| P3-D15 | How does the lead system integrate with the deployed customer directory? | Keep CRM on current Firebase model and convert by duplicate-reviewed link to `customers`; verify deployed schema/build first |
| P3-D16 | When is Phase 1/2 regression considered ready for Phase 3 release acceptance? | Fix/retest employee PIN blocker and quote/customer gaps; record all untested Android-only items as blocked until physical-device testing |

## 14. Implementation gate and remaining inputs

The user approved the zero-cost Google + Firebase direction and authorized Phase 3 implementation. Firebase remains the authoritative store for application records. The created `Echelbee-FSM` Drive folder is the user-managed document workspace; this release opens that folder and stores file links but does not yet have direct Drive OAuth upload/synchronization. The Phase 3 foundation build `1.1.0+10` was deployed on 2026-11-26 to MilesWeb at `https://echelbee.in/fsm-portal/`; its Firestore rules and indexes were deployed to Firebase project `ech-el-bee-fsm`. No billing upgrade was made. Source-specific crawling, automated sends, final quotation issuance, and broader production automation remain gated by the following inputs: exact “Jobber market” reference, initial target geography, customer workbook, approved quotation format, MFD/IT product and price data, source allowlist, verified no-incremental-cost job runtime, marketing sender configuration, WhatsApp permission/account decision, and tender-review process.

The planning pass made no source crawl, Firebase live-data/rules change, billing upgrade, message send, tender submission, or production deployment. The approval above is limited to the hybrid architecture and cost ceiling; it does not authorize billable services or real-world outreach.

### 14.1 Implemented and deployed foundation slice

An isolated working copy is being used so the current Phase 1/2 source and live Firebase project are not changed by this foundation work. The first local slice includes:

- Admin Sales Center with MFD/IT lead records, stages, source evidence, follow-up dates, filters, deduplicated XLSX import, XLSX export for Google Sheets, and append-only activity history.
- Manual government-tender tracking with official listing links, division, status, buyer, deadline, checklist, notes, Drive folder link, and append-only activity history. It does not automate GeM login or bid submission.
- Won-lead conversion through the existing customer-directory duplicate checks.
- Admin dashboard lead/tender totals and entry points from the dashboard and Management menu.
- Admin-only Firestore rules and composite indexes for the new records; 60-day Trash integration for leads and tenders.
- Admin MFD/IT catalog with Admin-entered prices, tax values left blank until confirmed, and append-only change history.
- Draft quotation creation from a selected lead and catalog items, editable quantities and discount, tax-pending status, generated internal-draft PDF, append-only version snapshots, and Trash retention for drafts. Issuance stays disabled until the approved quote format and terms are supplied.
- Dashboard counts for active leads, tenders, and draft quotations.
- Google Drive workspace shortcut and validated Drive links on lead, tender, and quote records. Direct Drive OAuth upload/sync is not configured; reviewed XLSX import/export remains the spreadsheet workflow.

This slice does not run a crawler, send prospect messages, log in to GeM, submit tenders, issue final quotations, or provide direct Drive OAuth. The web build and Firestore rules/indexes for the foundation slice are now published; scheduled discovery, production outreach, direct Drive OAuth, and final quotation issuance remain gated by the stated source permissions, service setup, and business inputs. The implementation changed Firestore rules/indexes but did not modify Phase 1/2 application source or live Phase 1/2 records.

## 15. Official references reviewed

- [GeM BidPlus](https://bidplus-global.gem.gov.in/) — official public bid listing.
- [GeM General Terms and Conditions](https://assets-bg.gem.gov.in/resources/upload/shared_doc/gtc/general-te-1675401798.pdf) — review the current portal version and bid-specific terms before an integration.
- [CPPP ePublishing System](https://www.eprocure.gov.in/epublish/app) — official publishing of tender enquiries, corrigenda, and award details.
- [WhatsApp Business Messaging Policy](https://whatsappbusiness.com/policy/) — current business messaging, permission, quality, and opt-out requirements.
- [WhatsApp Business Platform overview](https://developers.facebook.com/documentation/business-messaging/whatsapp/overview/) — Cloud API, templates, webhooks, and pricing entry point.
- [Google Places API policies](https://developers.google.com/maps/documentation/places/web-service/policies) — restrictions against scraping/exporting/storing Maps content outside permitted use.
- [Firebase pricing plans](https://firebase.google.com/docs/projects/billing/firebase-pricing-plans) and [Cloud Functions billing FAQ](https://firebase.google.com/docs/functions/faq-and-troubleshooting) — Spark/Blaze distinction and billing requirement.
- [Firebase scheduled Functions](https://firebase.google.com/docs/functions/schedule-functions) and [Cloud Scheduler pricing](https://cloud.google.com/scheduler/pricing) — scheduler operation and current job charges.
- [MeitY DPDP Rules 2025](https://www.meity.gov.in/documents/act-and-policies/digital-personal-data-protection-rules-2025-gDOxUjMtQWa?pageTitle=Digital-Personal-Data-Protection-Rules-2025%C3%AF%C2%BF%C2%BC) and [commencement notification](https://www.meity.gov.in/static/uploads/2025/11/c56ceae6c383460ca69577428d36828b.pdf) — phased commencement timeline.

---

**Planning conclusion:** Phase 3 is feasible as a lead, tender, and quotation platform, but “crawl everywhere all day” is not an acceptable or zero-cost implementation assumption. The practical design is an auditable source allowlist, permission-aware scheduled jobs, manual official tender review until GeM confirms an integration, human-approved outreach, and a historical quote/customer record that connects to Phase 2. The first foundation slice is now deployed; source crawling, paid or quota-sensitive connectors, outreach, exact quotations, and expanded automation still need their stated inputs and separate release review.

## 16. Lead-discovery release update — 2026-11-26

The follow-up build `1.1.1+11` adds an Admin-managed on-demand discovery worker hosted as `api/lead-discovery.php` beside the Flutter web app. Admins register public HTTPS sources, provide a policy URL, and attest that they reviewed the source's terms and `robots.txt`. The worker authenticates the Firebase ID token, verifies the active Admin profile and approved source record, resolves only public IPv4 addresses, pins the connection, refuses redirects, stays on the exact approved hostname, checks `robots.txt`, limits the response size and request duration, and uses a one-hour cooldown per source. A run accepts at most two sources and visits at most three pages for each source.

The worker extracts organization page titles and public page descriptions only. It does not harvest personal contact details, infer outreach permission, send messages, crawl search engines or arbitrary domains, or work around access controls. Results are unverified leads in the Review stage, with email and WhatsApp permissions false. No source list is bundled, so an Admin must register permitted sources before the feature can return leads. The feature is on-demand; no continuous or all-day scheduler is configured.

The worker requires the production MilesWeb PHP runtime to support PHP 8+, cURL, DOMDocument, valid outbound HTTPS, and sufficient execution time. Deployment verified that the PHP route executes and correctly rejects GET with a POST-only response. An authenticated Admin run has not been performed, so cURL/DOM availability and full crawl behavior remain unverified. If the shared host does not support them, keep discovery unavailable until an already-included no-cost execution option is verified; do not enable billing or paid data providers under the current cost constraint.

Build `1.1.2+12` is deployed to MilesWeb `public_html/fsm-portal` and the redesigned Sales Pipeline was visually verified on 2026-11-26. The Firebase rules add Admin-only `leadSources` and `crawlRuns` access and were deployed to project `ech-el-bee-fsm`. No source is preloaded, no automatic schedule is configured, and no lead was created during deployment. This release update does not change the earlier unresolved decisions for source authorization, scheduling, outreach, quotation issuance, customer data, or GeM integration.
