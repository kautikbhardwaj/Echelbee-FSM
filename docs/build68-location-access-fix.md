# Build 68: location counters and background access

## Implemented

- Show consecutive failure count, not the daily request audit number. Preserve the full request history.
- Reset the local counter after each confirmed successful sync, including recovery worker uploads.
- Server counts consult the latest acknowledged current location before counting a failed event. A successful fix splits the failure streak even when its event handler arrives later. Old failed events cannot reintroduce the cleared streak.
- At the configured threshold (default three), create one incident and queue its support email. A successful fix resolves the prior incident and allows a new future streak to produce a separate incident.
- An uploaded historical success removes failures before its capture time and preserves real failures after it. Unsynced pending captures do not clear server failures.
- First-use Android setup checks precise location, Allow all the time, system location, notification access, phone/call-log permissions, unrestricted battery, Battery Saver and background data/activity restrictions. Settings are rechecked on return from Android settings. A profile shortcut reopens this setup.
- Existing permission approvals are detected. No code grants Android permissions silently or claims that permission was granted because a settings page opened. Manufacturer Auto-start and Sleeping apps controls require the user's device settings; no portable Android API can grant these.
- Add a GPS/network LocationManager fallback alongside Google fused location, with identical active session, shift, freshness, accuracy and checkout checks. Remove both provider listeners on stop.
- Retry immediately when background network access becomes unblocked. Work-policy refresh runs every 15 seconds; sampling still follows the configured interval.
- Align Flutter request timeout maximum with the 300-second Android/server rule limit.

## Verification

- 13 focused Flutter tests passed, including the first-use permission flow and existing location policy checks.
- Native debug build and six pure location policy tests passed.
- Native lifecycle test passed in 130.664 seconds against isolated Firebase and mock mail. It verified an acknowledged manual fetch and a subsequent automatic upload while the display was off and Android was forced into idle mode, retention of a rejected old queue item, three GPS-off failures, mock mail acceptance, recovery reset and checkout shutdown.
- Final monitoring counter tests also cover two failures / success / new failure, three failures with one incident, duplicate event replay, a fresh cycle after reset, and delayed old failures. The final clean demo-emulator backend suite passed all six tests (outputs/build68-backend-tests-clean.log). A preliminary run used a differently named auth emulator and failed two unrelated auth fixtures; the clean run resolved that test setup issue.
- Initial emulator startup had an ANR under host resource load. The successful native run used the warmed emulator. This is not physical phone or live mailbox delivery verification.
- Targeted Dart analysis has no errors; existing legacy warnings/info remain.

## Deployment

Candidate version: 1.1.52 / build 68. The APK, portal source and backend patch are local until explicitly deployed. The update center remains build 67. Release notes remain empty.

The backend-only patch is outputs/milesweb-monitoring-build68.zip. Back up the currently deployed fsm-backend/monitoring.js, replace that file, and restart the existing Node application. No Firebase rules or credentials change. Rebuild/deploy portal assets to display the canonical failure-state counter. Publish the APK only after the user requests PUSH APK.

## Packaged APK

Version 1.1.52 / build 68; 156092305 bytes. SHA-256: `f0b5ec54ed027b1d483073992d6d30b9df3b7d5baf25bd532543df21bde2a913`. Verified signing continuity with build 67 and inspected release DEX markers for background-access diagnostics, battery checks and native provider fallback. Release notes are blank. A copy is in Downloads/EchElBeeFSM_build_68.apk. The release is prepared locally, not uploaded or published.

## Portal package

The release web build passed (166 seconds). Updated static version metadata and the bootstrap cache key to 68 after compilation. The existing service worker unregisters itself and has no asset hash table. Public Flutter assets are packaged in outputs/deploy/Echelbee_build68_portal_only.zip; existing hosting API files, runtime data, private configuration and APK storage are excluded. The package is local only.
