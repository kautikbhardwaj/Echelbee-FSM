# Location module rebuild: audited state and implementation

Current follow-up details are in [build60-fix-report.md](build60-fix-report.md). The snapshots below retain their original validation state.

Updated 2026-12-09. This describes the local source candidate only. It is not a statement that production Firebase, MilesWeb, email delivery, or a physical phone has been updated or verified.

## Follow-up reliability rebuild (Build 57)

The user reported that punch-time capture and Admin “Fetch current location” still did not return fixes. Build 57 adds these reliability changes locally:

- Admin requests are held until active-session, punch, leave/holiday, and required exception snapshots have loaded. This prevents the phone from treating startup timing as “outside work hours.”
- Admin fetch first validates the high-accuracy one-shot result. If it is empty, stale, or too inaccurate, the app waits for a fresh high-accuracy location callback within the existing request timeout.
- A live request is canceled with the service as soon as the permitted location window ends. Requests remain correlated to their exact request ID.
- The service start path now verifies background-location and notification permissions, reports the exact reason it could not start, retries when the employee returns from Android settings, and can resume a valid, unexpired exception that was enabled before checkout.
- The post-checkout exception is still bound to employee/work date, must predate checkout, expires within 24 hours, and stops on logout/session revocation.
- Check-in starts the service immediately after the app accepts the punch, including an offline-queued punch. The native service still waits for its authenticated session and attendance snapshot before collecting.
- App logout stops monitoring before revoking the active session. App sign-in/sign-out themselves do not capture coordinates; work location remains tied to attendance punches and an active permitted shift.
- The unused native `startLocation` path was removed so the app has one session-bound monitoring entry point.

Build 57 is local only. No Firebase rules, web portal, MilesWeb endpoint, email, or APK update center was published. Physical Android and production tests are still required.

## Pre-change findings

The Build 55 source had a foreground Android location service, attendance punch captures, manual admin fetch, Firestore history/current-location collections, failure alerts, and administrator location screens. The audit found that the pieces did not share a complete lifecycle: there was no auditable per-employee exception record; manual requests lacked a durable full event history; old failures could be confused with a closed tracking window; and the support-mail payload could include the latest coordinates. Seven-minute tracking was a requested interval, not a device guarantee. No physical phone was connected for an end-to-end check.

## Implemented locally

| Area | Source | Local candidate behavior |
| --- | --- | --- |
| Punch capture and freshness | `lib/main.dart`, `lib/location_policy.dart` | Keeps separate check-in/check-out punch records; validates coordinate bounds, provider timestamp age, and configured accuracy; location records carry the exact authenticated app session; attendance remains possible when location is unavailable. |
| Android lifecycle and offline queue | `android/app/src/main/kotlin/in/echelbee/fsm/EmployeeLocationService.kt` | Starts from confirmed active attendance; observes session, shift, permission, settings, request, and exception state; stops after checkout unless a pre-checkout exception is active; keeps the Android foreground notice while collection is active; encrypts offline captures using Android Keystore AES-GCM and binds replay to the original authenticated session. |
| Manual fetch and event history | `lib/location_fetch_requests.dart`, Android service | Uses random request IDs, one pending request per employee, exact-ID response handling, configurable timeout, explicit `fulfilled` / `unavailable` / `timed_out` / `outside_window` outcomes, consecutive failure accounting, and durable request/attempt history. A scheduled capture cannot fulfill a manual request. |
| Per-employee exception | `lib/admin_features.dart`, Android service, `firestore.rules` | Admin can arm a reasoned, audited 24-hour exception only before checkout. It is scoped to employee, work date, and attendance session; it has a fixed expiry and can be revoked. App and Firestore both enforce the boundary. |
| Admin location UI | `lib/admin_features.dart` | Shows employee/attendance context, stale/fresh status, last capture time and accuracy, failure state, manual fetch state, exception expiry, request history, location history, and coordinates with map/copy actions and export controls. |
| Firestore authorization | `firestore.rules`, `firestore.indexes.json` | Adds bounded settings, identity/session/window checks, immutable history, monotonic latest-fix updates, request/history transition checks, admin-only exception controls, and required request-history index. Location writes must match the exact active login session. Ten local emulator cases pass. |
| Support escalation | `api/support-alert.php`, Flutter and Android callers | Support email request omits coordinates. It includes employee identity, attempt facts, incident ID, known diagnostic state, and timestamps; uses incident-ID deduplication and supports retry. Failed delivery remains visible in the portal. |
| Shared policy | `lib/location_policy.dart`, `test/location_policy_test.dart` | Centralizes bounded settings, location-window rules, fix validation, and latest-capture ordering. |

## Data records and flow

1. Attendance uses `attendance/{uid}_{workDate}_in` and `_out`, keeping each punch and any actual punch-time fix distinct.
2. Each successful fix gets an immutable `locations/{eventId}` record with employee ID, exact `authSessionId`, attendance session, source, coordinates, accuracy, provider capture time, server sync time, and device/network/sync diagnostics. Captured time and authenticated session are retained through offline replay.
3. `currentLocations/{uid}` is only a latest-fix view and cannot be replaced by an older capture.
4. `locationRequests/{uid}` is the single in-flight coordinator. `locationRequestEvents/{requestId}` retains the request timeline, and `locationAttemptEvents/{attemptId}` records failures separately. A stale or superseded app session cannot create a location capture.
5. `locationOverrides/{uid}` holds the pre-checkout, fixed-expiry exception and audit details. `supportAlerts/{incidentId}` holds escalation and email retry state. `appSettings/organization` holds bounded cadence, timeout, thresholds, freshness, accuracy, and movement values.
6. Android queues only fixes actually received. The queue is encrypted in app-private storage, retains a stable ID/capture time, and is removed only after server confirmation. Offline time does not extend the exception window; server rules decide whether the capture time was inside it.

## Lifecycle contract

| State | Event / guard | Result |
| --- | --- | --- |
| Not checked in | Valid server-backed check-in, active account/session, eligible day | Tracking starts and the Android-required foreground notice is shown. |
| Tracking active | Valid checkout, no exception armed before checkout | Checkout fix is attempted independently; ongoing tracking stops and the notice is removed. |
| Tracking active | Admin arms exception before checkout | Audit employee, admin, reason, activation time, work date, session, and fixed expiry (at most 24 hours). |
| Exception armed | Checkout before expiry | Continue only for the remaining fixed period; no renewal. |
| Any tracked state | Expiry, revocation, sign-out/session change, disabled account, lost permission, approved leave or holiday | Stop collection; rules reject writes outside the allowed window. |
| Any allowed state | No fix, stale/inaccurate fix, GPS/network failure | Record the actual failure; never synthesize coordinates or claim a fix. |

## Known limits and unverified behavior

- No Android device is attached, so GPS behavior, permission prompts, screen-off behavior, OEM battery limits, reboot/update handling, actual mobile-data-off diagnostics, offline queue upload, checkout notice removal, and 24-hour expiry have not been physically exercised.
- No live rules, PHP endpoint, portal, or email was deployed during this work. Email acceptance/delivery and current production compatibility remain unverified.
- Build 57 web assets and APK were built locally. The APK was inspected and matches Build 54/55's signing certificate, but it has not been installed on a real phone or deployed.
- Android requires an ongoing user-visible foreground-service notification for location collection. This implementation retains it during active collection and removes it when collection stops; it does not hide Android's privacy indicator.
- A seven-minute requested interval is not guaranteed by Android or device manufacturers. Admin views show actual capture/sync time and freshness.
- Existing historical data is not migrated, deleted, or purged by this source change. New writes use the rebuilt schema; the deployment guide describes the safe order and rollback boundary.
- Old encrypted offline-queue items from app versions that did not save `authSessionId` are deliberately retained and not replayed, because their original login session cannot be proven. New queue entries are session-bound.
- `android/app/build.gradle.kts` currently signs `release` using the machine's debug signing configuration. A locally built APK is only suitable for a continuous upgrade if its signing certificate matches the installed production APK; production signing must be verified before any push.

## Validation snapshot

- Flutter suite: 48 passed.
- Focused location policy tests: 11 passed (included in the Flutter suite).
- Android pure-policy unit tests: 3 passed (offline queue session binding, failure counters, stale request IDs).
- Firestore emulator: rules loaded; 10 allow/deny lifecycle, session binding, monotonic latest-fix, and request-history tests passed using a demo project only.
- Targeted Dart analysis: no compile errors; existing warnings/style notices remain in the touched legacy UI files.
- Android Build 57 release APK: built successfully; package `in.echelbee.fsm`, version `1.1.41` / code `57`; verified with APK Signature Scheme v2; signing SHA-256 matches Build 54/55/56; APK SHA-256 is `a348df7c23f992f92dd5a21d74fcf75a9cc42d3f73e46b93e42bad004c73db78`.
- Flutter web release: built successfully. Flutter's optional WebAssembly dry-run reported two dependency lint warnings in the existing `image` package; the JavaScript web release build completed.
- Targeted Dart analysis: no errors, but 61 legacy warning/info findings remain across the large existing UI files. The new location policy/fetch helpers have no remaining analyzer findings.
- PHP CLI was not installed at the checked common paths, so `php -l` could not be run.
- Production Firestore/MilesWeb and physical-device verification: not performed.

See [location-rebuild-deployment.md](location-rebuild-deployment.md) for the deployment bundle layout, deployment order, and rollback plan.
