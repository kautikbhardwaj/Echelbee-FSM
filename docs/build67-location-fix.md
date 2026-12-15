# Build 67 — background location delivery

Date: 2026-12-15 (IST)

## Changes

- Active permitted tracking holds a bounded partial CPU wake lock with renewal while the attendance/session policy allows collection. Checkout, revoked sessions and service teardown release it. The screen is never held on.
- Automatic fused location requests use high accuracy, reject cached first results, and disable batching. Existing configured sampling intervals still apply.
- Every accepted new fix is encrypted for crash recovery and immediately submitted to Firestore if connected. A prior failed capture no longer gates a fresh admin or automatic fix.
- Each upload attempt has a 45-second acknowledgement deadline. The record is retained when unconfirmed, and outbox draining continues past failed items, with newer records first.
- Network capability recovery triggers a queue retry and requests a fresh fix during an active permitted session.
- A previously dismissed background permission setup message no longer suppresses setup forever: it can be shown at most once daily while access is still only “while using”. Android settings remain controlled by the device user.
- Startup waits for server confirmation before treating a cached prior login or checkout as a stop signal. Session and checkout listeners include metadata changes so the confirmed server state is processed even when values are unchanged.
- No Firestore rules, backend schema or collection permissions were relaxed.

## Verification

- Native debug compilation and six LocationQueuePolicy unit tests passed.
- The isolated Android instrumented lifecycle test passed: server-confirmed admin fetch while PowerManager reported the display asleep, a subsequent automatic upload while still asleep, a rejected old outbox item retained without blocking fresh delivery, three GPS-off attempts and local mock email acceptance, recovery resetting failures, checkout notification removal and no post-checkout capture. Synthetic GPS and local emulators were used; this is not a physical phone or production email delivery test.
- The test database was restarted after returning CANCELLED errors during fixture creation. The successful final run used a clean local emulator database.
- Admin requests now start non-batched live high accuracy updates immediately, validating candidate accuracy in the application rather than waiting for the provider cache or its optimal-accuracy delay.
- Both foreground-service retry draining and the recovery worker continue past a rejected record; server acknowledgement is still required before removing each encrypted item.
- Dart analysis: no errors; 24 existing warning/info findings in main.dart.
- Extended the isolated native lifecycle test to request location with the display off, await a server-confirmed automatic fix without waking the screen, and retain an intentionally rejected old queue item without blocking fresh captures. The test uses synthetic accounts and loopback Firebase only.
- Physical device/OEM testing is still required. Android force-stop, revoked permissions, GPS disabled and unavailable network cannot be overridden by application code. Doze network availability requires the device user's appropriate background/battery settings.

Release package: `outputs/android-release/EchElBeeFSM_build_67.apk`, version 1.1.51, build 67, 155944845 bytes. APK SHA-256: `ad4bd56400039f15e3ff1c823b2fd32493e6a08a17cb73767131b61e440091ef`. Release preparation verified package identity, increasing version, size limit and matching signing certificate with build 66. Release notes are empty. Published to the update center on 2026-12-15 after restoring the MilesWeb login session and uploading the APK. A complete public download matched the manifest size and SHA-256, and the admin release screen confirmed build 67 is available to employees. Test evidence is in `outputs/build67-location-test-results.txt`.
