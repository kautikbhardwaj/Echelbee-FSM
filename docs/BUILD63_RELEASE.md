# Ech El Bee FSM — build 63 release record

Updated 15 December 2026 (IST).

## Artifact

- Version: **1.1.47 (build 63)**
- Direct APK: [Download EchElBeeFSM_build_63.apk](https://github.com/kautikbhardwaj/Echelbee-FSM/releases/download/build63/EchElBeeFSM_build_63.apk)
- Size: 155,912,037 bytes
- SHA-256: `5c2eb1925d457e3417ec6aac807e0d6b0c3afa7c21d77f0a124b3c17134cb556`
- The signing certificate matches the previously installed release certificate.
- Release notes in the application remain empty.

## Change and verification

Build 63 fixes XLSX worksheet extent metadata so spreadsheet readers recognize all populated rows and columns. The generated worksheet range was verified against an XLSX reader. The Flutter suite passed **58/58**. Dart analysis reported no errors in the touched portal file; it reported informational/style notices. The release APK was built for Android ARM and ARM64 and its local SHA-256 matched the manifest.

The earlier build62 production acceptance record remains the baseline: 12/12 production checks passed, with physical-device location behavior and mailbox Inbox placement explicitly outside that check. The full production build62 receipt remains `outputs/deploy/build62-live-verification.json`.

## Deployment boundary

The APK asset is published on the public GitHub repository and its direct download URL responds with HTTP 200 and the exact expected content length. MilesWeb's file manager reached 100% on the attempted build63 APK transfer, then returned “Upload error”; a subsequent directory read showed no build63 APK. The expected MilesWeb path currently returns a small HTML response instead of an APK. Therefore:

- The MilesWeb portal/backend is still build62.
- `appReleases/android` remains at its previous release. It was not advanced because the current in-app update page hard-codes the MilesWeb APK path and would send employees to a missing build63 file.
- `outputs/deploy/Echelbee_build63_portal_backend.zip` is prepared but not installed on MilesWeb.
- Production promotion requires signing in to MilesWeb again, uploading/deploying the portal/backend bundle, uploading the APK to `/public_html/fsm-portal/app-updates/`, then verifying health, version JSON and exact APK response before updating Firebase.

## Receipts

- APK manifest: `outputs/android-release/milesweb-build63/android-release-63.json`
- Portal/backend bundle manifest: `outputs/deploy/build63-bundle-manifest.json`
- Build62 production baseline: `outputs/deploy/build62-live-verification.json`

