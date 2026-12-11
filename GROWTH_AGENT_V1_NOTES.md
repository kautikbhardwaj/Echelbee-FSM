# Ech El Bee Growth Agent — build 41

## What this first version does

- Adds a **Growth Agent** page to the Admin sales workspace.
- Runs an authenticated, on-demand audit of the public `echelbee.in` website.
- Checks up to 18 public HTML pages for page titles, search descriptions, headings, mobile viewport, canonical links, index directives, readable copy, image alt text, contact actions, and business structured data.
- Reads `robots.txt`, limits requests to the company domain, caps page count and response size, and does not follow off-site links.
- Ranks findings as high, medium, or low priority and shows the affected page and a suggested fix.
- Saves a short dated audit summary in the existing Admin-only `crawlRuns` collection.
- Links directly to the existing Leads and Tenders screens.

## Hosting requirements

- Upload the Flutter web build to the existing `/fsm-portal/` directory.
- Upload `api/growth-audit.php` and the current `api/lead-discovery.php` to `/fsm-portal/api/`.
- MilesWeb must run PHP 8.1 or newer with cURL and DOM enabled.
- The user must be signed in as an active Admin in the portal. The audit endpoint verifies the Firebase session before scanning.
- Existing Firestore rules already permit Admins to create and read `crawlRuns` records; this version adds no new Firestore collection or rule.

## What is not automated yet

- This is an on-demand site audit. It does not keep running after the Admin closes the portal.
- It does not change or publish WordPress pages, send emails, send WhatsApp messages, or contact a scraped person.
- Search Console query data is not connected. Its API requires OAuth authorization for private site-performance data.
- Business Profile API access is not connected. Google requires API access approval for a project.
- Broad web lead discovery remains limited to the existing Admin-approved sources. It is not an unlimited internet crawler.
- Search-ranking recommendations are heuristics from the page HTML; the score is not a Google ranking score.

## Build notes

- App version: `1.1.30+41`.
- Web target base path: `/fsm-portal/`.
- Flutter web release build completed successfully. Flutter's optional WebAssembly dry run reported existing incompatibilities in the third-party `image` package; the normal web build succeeded.
- Static analysis of `lib/growth_agent.dart` reported no issues.
- PHP CLI is not installed in the build workspace, so local `php -l` syntax validation was unavailable. Verify the endpoint on MilesWeb after upload before making it available to Admins.
- This build was not uploaded to MilesWeb and no APK was built or pushed.
