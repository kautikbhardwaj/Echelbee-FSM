# Publish an Ech El Bee FSM Android update

Employees install build 34 once to get the **Check for app updates** icon. For later releases, they tap the icon, review the available build, and confirm the installation in Android. Android may ask them to allow app installs from Ech El Bee FSM the first time.

## Prepare a new release

1. Increase the `version` build number in `pubspec.yaml`. Build the signed release APK with the same signing key as the employee app.
2. Run the release preparation script from the project folder. Pass the last signed APK as the signing reference and the new APK as the release to publish.

```powershell
.\scripts\Prepare-AndroidRelease.ps1 `
    -ApkPath '.\build\app\outputs\flutter-apk\app-release.apk' `
    -SigningReferenceApk 'C:\path\to\previous-release.apk' `
    -OutputDirectory '.\outputs\android-release' `
    -ReleaseNotes 'Summarize the changes employees will see.'
```

3. Upload the generated `EchElBeeFSM_build_<number>.apk` to `public_html/fsm-portal/app-updates/` in MilesWeb. Use the generated filename and a new build number for every APK.
4. In the FSM admin portal, open **Settings → Android releases**. Load `android-release-<number>.json` and select **Publish update**. The portal checks the hosted file size before publishing it.

Firestore keeps only the latest release. Each publication replaces the release record in the same write. **Withdraw** stops the current offer and preserves its build number. Publish a higher build number to resume updates after a withdrawal.

The Android app verifies the published checksum, build number, package name, and signing certificate before opening the installer. APKs are served by the existing HTTPS hosting, and Firestore holds the release details.
