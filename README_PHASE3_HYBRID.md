# Ech El Bee FSM — Phase 3 Google + Firebase foundation

This is an isolated local source copy of the current Flutter FSM app with the first Phase 3 lead and tender workflows added.

## Storage split

- Firebase Authentication and Cloud Firestore remain the portal's authoritative user and business-record store.
- Google Drive is represented by Admin-entered HTTPS folder/document links for lead and tender files.
- Google Sheets is supported through reviewed XLSX import/export. Spreadsheet imports are previewed, deduplicated, and do not enable marketing permissions.

Direct Google Drive OAuth upload/synchronization is not configured yet. It requires connecting the Google Drive account and choosing the app's authorization model.

## Added locally

- Modern, responsive Admin Sales Center for MFD and IT leads, pipeline stages, source evidence, follow-up dates, search, and filters.
- Admin-managed lead discovery from explicitly reviewed public HTTPS sources. The worker checks the signed-in Admin, stays on each approved host, checks `robots.txt`, and rate-limits requests. Findings are unverified Review-stage leads with contact permissions off.
- Official tender source directory for GeM, Rajasthan DoIT&C, CPPP, Rajasthan eProcurement, SHPP, and NICSI; tender table parsing for supported public HTML listings; automatic tender de-duplication and updates to the existing tracker.
- Optional 15-minute tender checks while the signed-in Admin portal remains open. Scans use no paid scheduler and stop when the portal closes.
- Spreadsheet import/export for lead review.
- Append-only lead/tender activity records.
- Won-lead conversion through the existing customer duplicate checks.
- Manual government tender tracker with official URLs, deadlines, eligibility checklist, statuses, and Drive links.
- Sales totals on the Admin dashboard and links from both the dashboard and Management menu.
- Admin-only Firestore rules and indexes; leads and tenders use the existing 60-day Trash process.
- Admin MFD/IT product and service catalog with Admin-entered prices and append-only price-change history.
- Draft quotations linked to sales leads, including quantity/discount calculations, optional Admin-entered tax rates, immutable revision snapshots, activity history, downloadable internal-draft PDFs, and 60-day Trash for draft records.
- A shortcut to the created `Echelbee-FSM` Drive folder for storing reviewed exports and draft documents.

## Not connected in this release

Build `1.1.4+14` adds live GeM tender search to the public source monitor. It uses GeM's public listing page and the same unauthenticated search request the page uses, fetching two rotating product keywords per source run. Results include bid number, product category, buying department, closing date, and the official bid page. It never signs into GeM or handles OTP, CAPTCHA, or bid submission. Rajasthan DoIT&C remains a public HTML tender listing; the worker now allows up to 4 MB for that page and ignores listings with expired closing dates. Sources are seeded disabled and require an Admin source-policy review before enabling. Scans are bounded to two sources per pass, one-hour per-source cooldown, and a 15-minute timer only while the signed-in portal remains open. This is a targeted tender finder, not an infinite general-web crawler. CPPP, Rajasthan eProcurement, SHPP, and NICSI remain official source links until their listing access can be automated without a CAPTCHA or other access barrier. No always-on background job is configured; that would need an eligible MilesWeb scheduled job with server-only credentials or paid Firebase scheduling. Firebase remains on the Spark plan.

The authenticated source scan must be verified on MilesWeb after publishing, including PHP 8.1+ with cURL and DOM enabled. The generated PDF is an internal draft only; final approval, numbering, and issue are disabled until the approved sales quotation template and commercial terms are supplied. This release does not send email or WhatsApp, directly synchronize files through Drive OAuth, or upgrade billing. Drive files are uploaded by an Admin to the workspace folder, and the app stores Drive links in Firebase. The Phase 1/2 production application source and live records were not modified.

## Local development

From this directory, a developer can run `flutter pub get` and then use their normal Flutter web or Android build process. The included Firebase rules and indexes mirror the Phase 3 rules and indexes published to `ech-el-bee-fsm` on 2026-11-26. Review the live project and proposed diff before any later deployment.

See [PHASE3_IMPLEMENTATION_STATUS.md](PHASE3_IMPLEMENTATION_STATUS.md) for what this release includes, what remains gated, and the no-cost boundary.
