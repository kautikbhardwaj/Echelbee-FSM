# Location module rebuild: deployment and rollback

This is a deployment runbook for the local candidate. **No production deployment has been performed.** Back up existing production rules, indexes, website files, and app-release metadata before any cutover. Do not deploy rules until the corresponding portal endpoint and compatible application package are staged.

## Build 57 follow-up

The current local candidate is app version `1.1.41` / build code `57`. It adds request-readiness gating, fresh-fix fallback for Admin fetch, explicit Android permission/service status, session-bound startup retry, and correct pre-checkout 24-hour exception recovery. Android background tracking requires location permission set to “Allow all the time” and notification permission for the active-work service notice. This candidate has not been deployed or pushed.

## Candidate contents

- Flutter/Android source in this project; package ID remains `in.echelbee.fsm`.
- `firestore.rules` and `firestore.indexes.json`.
- `api/support-alert.php` for the existing WordPress/MilesWeb endpoint.
- The Flutter web release output generated under `build/web` (if included in the final bundle).
- `outputs/android-release/EchElBeeFSM_build_57.apk` (if successfully built and inspected).
- `docs/location-rebuild-current-state.md` and this runbook.

The bundle must exclude credentials, local signing keys, `.env` files, `rules-tests/node_modules`, build caches, and unrelated historical APKs.

### Compatibility gate

Build 55 and earlier location writers do not provide `authSessionId`. The new rules intentionally reject their location writes while still allowing attendance punches to proceed without location. Do not publish the strict rules and leave old app versions as the only installed client; coordinate the Build 57 app rollout with the rules cutover. The release APK uses the same signing certificate as the existing Build 54/55 artifacts, but that certificate is Android's debug certificate and is only continuous for builds signed with this same local key.

## Pre-deployment checks

1. Confirm the target Firebase project and live hosting path with the current release records; never infer production from a demo emulator project.
2. Export/record the current Firestore rules and indexes, portal assets, support endpoint, and latest app update metadata. Preserve these outside the web root.
3. Confirm the live employee app's package ID and signing-certificate SHA-256. The current Gradle release variant uses the local debug signing configuration; do not distribute it as an upgrade unless its certificate matches the installed app. Prefer the established production signing key if available.
4. Verify that the endpoint's WordPress mail configuration is present and that its support mailbox is `support@echelbee.in`. Never put mailbox or Firebase credentials in this bundle.
5. Run the emulator rules suite, Flutter tests, web build, Android build, artifact metadata inspection, and checksum generation. Perform the physical-phone checklist before production approval.

## Recommended deployment order

1. **Rules/indexes:** deploy reviewed rules and indexes to a staging Firebase project first. Run the positive and negative emulator cases there. For production, deploy only after the current rules snapshot and rollback copy are confirmed.
2. **Support endpoint:** back up `public_html/fsm-portal/api/support-alert.php`; replace only this endpoint; verify authenticated incident delivery, duplicate suppression, failed-send status, retry, and that no coordinates appear in email.
3. **Portal:** upload the tested contents of `build/web` to the existing FSM portal's correct web root. Keep the existing URL and routing configuration. Verify history, employee privacy boundaries, fresh/stale state, request timeline, exception audit and expiry, map links, and export.
4. **Employee app:** release only after signing continuity is verified and the portal/rules are compatible. APK publication is a separate, explicit action; this local candidate has not been pushed to Firebase or an update center.
5. **Post-deployment:** create one test employee/work session; verify check-in fix, automatic capture, manual request exact-ID completion, checkout stop, pre-checkout exception expiry/revoke, offline sync, alert retry, and admin history. Confirm no location is collected outside allowed work windows.

## Rollback

1. Pause new app distribution and note the production release/build currently installed.
2. Restore the backed-up portal files and support endpoint from the same snapshot.
3. Restore the previous Firestore rules. Keep new history documents; do not delete or rewrite employee location history during rollback.
4. If rules/indexes are incompatible, return the portal/app to the prior compatible version before re-enabling the prior rules. Do not roll back by purging data.
5. Confirm old clients still function and verify production incident/email status before closing the rollback.

## Physical-device acceptance checklist

- Check in with permission granted; verify the visible Android service notice, actual capture time, accuracy and history record.
- Lock the phone and observe updates over an extended interval; compare actual cadence rather than assuming seven minutes is guaranteed.
- Disable GPS, deny/revoke permission, disable mobile data, then restore each; verify distinct failure state, bounded prompts, three-attempt escalation, and no fabricated point.
- Go offline after a valid fix; verify encrypted pending queue, reconnect, same event ID/capture timestamp, server confirmation before local deletion, and no stale overwrite.
- Send two successive manual fetches; verify request IDs, timeout, late-response rejection, and successful counter reset.
- Check out with no exception; verify continuous callbacks stop and the foreground notice is removed. Check out with an exception armed beforehand; verify admin audit and hard expiry no later than 24 hours after activation. Verify no exception can be armed after checkout.
- Verify session change/logout/account disable/approved leave/holiday all stop collection and do not upload one employee's queue as another employee.
- Verify support email has employee and attempt metadata only, no coordinates, and that retry uses the same incident ID.

## Local commands

From the project root, run:

```powershell
flutter test
dart analyze lib/main.dart lib/location_fetch_requests.dart lib/admin_features.dart lib/location_policy.dart test/location_policy_test.dart
npx firebase-tools@14.16.0 emulators:exec --only firestore --project demo-echelbee-location-rules --config firebase.json "npm --prefix rules-tests test"
flutter build web --release
flutter build apk --release
```

The demo project ID is emulator-only. Do not replace it with a production project ID unless intentionally performing an approved deployment.
