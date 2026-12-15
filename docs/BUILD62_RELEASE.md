# Ech El Bee FSM release 1.1.46+62

Release date: 15 December 2026 (IST).

Build 62 contains the full upgrade documented in [the 45-section verification register](BUILD61_UPGRADE_STATUS.md), plus the final acceptance fixes: scrollable navigation on short desktop windows, machine Excel exports opening directly on the populated Machines sheet, and a landscape machine PDF with clearer columns and supported punctuation.

The earlier build61 candidate was uploaded for verification but was not promoted to the application update center. Build62 is the final distribution target. No release description is exposed inside the app.

## Verified foundation

- Build61 feature baseline: 34 backend tests, 18 Firestore security tests, three Android instrumentation tests and 12 production checks passed. The build62 application suite passed all 58 tests after the sidebar and workbook fixes. The last PDF presentation adjustment is verified through the final release build and rendered export.
- Fresh database/auth backup preserved 2,048 Firestore records and 17 accounts. 1,329 additive changes were applied and all original records and protected values were verified afterwards.
- Production SQLite quick_check returned ok with zero foreign-key errors. Its 5,337,088-byte daily backup also returned ok when opened independently read-only.
- Isolated CSV import retained quoted organization names, raw input columns, blank serials and a leading-zero serial. It populated machine review queues. AMC filtering returned the expected one machine.
- CSV, XLSX and PDF exports downloaded through the portal. The baseline data was correct; the final workbook/PDF presentation fixes address the observed empty active sheet and cramped columns.
- Seven isolated HTTP payroll-query checks passed, covering exact attachment bytes, cross-employee denial, administrator response, immutable finalized totals and a stored employee notification.
- Root/www return HTTP200; public access to .env and .git/config returns HTTP403.

## Release evidence

The definitive local receipts are `outputs/deploy/build62-live-verification.json`, `outputs/deploy/build62-publication.json` and `outputs/android-release/milesweb-build62/android-release-62.json`. A missing receipt means that stage is not yet complete.

## Remaining acceptance limits

Physical handset/OEM battery behavior, real push presentation and SMTP Inbox placement are not certified by emulator/server checks. A complete production disaster-recovery exercise and maximum-volume UI acceptance remain open. Firestore is authoritative; SQLite is a normalized reporting projection. The requirement precedence and unresolved-decisions register remains explicit in BUILD61_UPGRADE_STATUS.md.
