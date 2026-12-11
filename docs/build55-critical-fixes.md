# Build 55 critical-fix candidate: findings and release gate

This document records what the local Build 55 candidate changes and what still requires production and Android-device proof. It is not a production acceptance certificate.

## Confirmed source-level defects

| Reported symptom | Finding in the existing source | Build 55 change |
| --- | --- | --- |
| A manual fetch says it was sent, then fails | The portal reported a Firestore request creation as device delivery. There is no delivery acknowledgement at that point. | The message now says the request was created and awaits the device. |
| Some manual failures cannot be recorded | Android reports `request_timeout`, `stale_location_fix`, and `inaccurate_location_fix`, while the Firestore rule permitted none of these failure reasons. | The rule accepts these bounded reasons. This rule must be deployed before the new app relies on it. |
| Configured request timeout does not match the rule | The administrator can set 5–300 seconds; the rule hardcoded 45 seconds. | Each new request records its chosen timeout. The rule checks that value, with 45 seconds as a fallback for prior requests. |
| A valid automatic location can appear to answer a manual request | The Android history-save callback used `requestId ?: pendingRequestId` and could complete a pending manual request from an unrelated automatic capture. | Only a capture with the exact manual request ID can complete it; a transaction checks the pending record before updating. |
| Requests may share an identifier | Request IDs were derived only from the local clock's microsecond value. | New requests use 128 bits from a secure random generator. |
| A location escalation email can arrive without its portal incident | Android started the mail request immediately after starting an asynchronous Firestore incident write, and sent a different alert ID to the mail endpoint. | Mail starts only after the incident write succeeds; an existing incident is confirmed on the server before retrying mail, and both systems use the same incident ID. |
| Checkout appears as “Just now” with no timestamp | `_eventTime` returned “Just now” for a null or non-timestamp value. | Missing values display “Not checked in”, “Not checked out”, or a dash as appropriate. |
| Location Inactivity is not a direct module tab | The source exposed it through an icon that pushed a separate page. | It is now a direct tab within Location Tracking. |
| Two captures at the same millisecond may replace a history entry | Automatic location history IDs consisted only of employee ID and capture millisecond. | Each new automatic capture ID also includes a UUID; an offline replay retains the original ID. |

## Other reported issues still requiring investigation or implementation

- Same-device login after update: Build 54 uses a stable Android identity and a secure-storage compatibility fallback, but the failure has not been reproduced on the user's phone. An install-over-existing test and account-session inspection are required before declaring it fixed. Reinstall/data-clear recovery remains an administrator action.
- Background seven-minute tracking: the service uses Android location updates and a foreground service, but no real-device locked-screen soak test has been run. Device restart, app update, force-stop, permission changes, and OEM restrictions remain unverified. A seven-minute interval is a target, not an Android guarantee.
- Timestamp accuracy beyond the null-checkout defect: compare actual provider capture time, Firestore UTC values, and displayed IST across real records, offline replay, and midnight before declaring this fixed.
- Manual request delivery and status history: the current implementation uses a per-employee Firestore request document and a foreground-service listener. It does not yet prove delivery to a stopped app, persist every request transition, or provide a complete historical request log. A successful end-to-end manual request is still required.
- Admin notification persistence: `supportAlerts` is the durable incident source, but live Firestore rules, email delivery, portal refresh, and second-admin visibility have not been verified for this build.
- Logout From Everywhere: the UI deletes the active session record and writes an audit entry; the app watches that record and protected Firestore rules check sessions. Firebase refresh-token revocation and a push logout signal still need a trusted backend implementation and testing.
- Full Location Tracking module: Live, History, Inactivity, and Settings exist in the local portal. The requested map, complete request logs, diagnostics, and health heartbeat are not complete.
- Leave/payroll: Build 54 has pending late-penalty approvals and ledger/LOP policy logic, but full payroll reconciliation, reversal flows, and real-record acceptance are not complete.

## What was checked locally

- The Flutter unit suite passed 37 tests after the final Build 55 source changes.
- Dart analysis reported no errors; existing warnings and style notices remain.
- The final Build 55 signed release APK and web release both compiled. Its Android signing configuration matches Build 54, and its version code is 55.
- `adb devices` reported no connected Android device. No physical-device upgrade, location soak, GPS/manual-fetch, or notification test was possible in this session.

## Deployment gate

Do not upload Build 54 or this Build 55 candidate as the live app on the strength of local compilation alone. First deploy and validate its compatible Firestore rules in a controlled environment, build the final APK and portal bundle, install the APK over the existing signed release on a real phone, and verify the full Android → Firestore → portal → incident/email flow. Preserve production data and a rollback copy of rules and portal assets.
