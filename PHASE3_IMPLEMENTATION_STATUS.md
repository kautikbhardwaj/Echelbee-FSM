# Ech El Bee FSM — Phase 3 implementation status

**Prepared build:** 1.1.4+14  
**Current live build:** 1.1.2+12 at [echelbee.in/fsm-portal](https://echelbee.in/fsm-portal/)  
**Deployment:** The new build is not yet published.

## Tender source integration

- Added a source pack for GeM public bids, Rajasthan DoIT&C tenders, CPPP ePublishing, Rajasthan eProcurement, Rajasthan SHPP, and NICSI current GeM bids.
- GeM and Rajasthan DoIT&C have a bounded listing-table adapter. The worker reads the configured public listing page, checks `robots.txt`, extracts relevant MFD/IT notices and deadlines, and links back to the official source.
- The portal deduplicates by tender number, updates changed listing details, preserves the Admin's current tender status, and records scan history in Firestore.
- GeM searches use the public listing page's normal public search flow, rotate through MFD and IT product terms, and save real open bids with their buyer department, bid number, deadline, and direct official link.
- Rajasthan DoIT&C's public tender page is within the updated 4 MB fetch limit; tenders with past closing dates are filtered out.
- The source pack starts disabled. An Admin must review each source's policy and enable it. CPPP, Rajasthan eProcurement, SHPP, and NICSI remain official links only until a crawler-readable listing and access policy are verified.
- No GeM sign-in, OTP forwarding, CAPTCHA handling, bid creation, or bid submission is part of this integration.

## No-cost monitoring behavior

- The Admin can turn on an optional scan loop from the Tenders screen.
- It checks up to two eligible sources every 15 minutes while the signed-in portal remains open. Each source has a one-hour cooldown, and tender adapters fetch only the configured listing page.
- The loop stops when the portal closes or the session ends. It does not run continuously in the background and does not crawl the entire Internet.
- An always-on schedule needs either an eligible MilesWeb scheduled job with a server-only Firebase credential, or Firebase scheduled functions on a paid billing plan. Neither is configured.

## Build and deployment notes

- Firebase remains on the Spark plan; no paid data provider or scheduler has been enabled.
- The Flutter web build for 1.1.3+13 completed successfully. Flutter reported third-party image-package warnings during its optional WebAssembly dry run; the normal release build succeeded.
- The public GeM search route was checked against the live public page and returned current bid records; the authenticated PHP-to-Firebase scan still needs verification on MilesWeb.
- The new release still needs to be uploaded to MilesWeb and checked in the live portal. Confirm PHP 8.1+, cURL, and DOM are available there.
- Existing Phase 1/2 live source and data were not changed.
