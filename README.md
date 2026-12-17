# Ech El Bee FSM

Source repository for the Ech El Bee Field Management System, its administration portal, Android employee app, MilesWeb backend and supporting website tools.

Verified production state on **2026-12-17**: the web portal reports **1.1.52, Build 68** at `version.json`; the MilesWeb backend reports **1.1.56, Build 72** and is healthy. MySQL is configured and responding, but Firestore-to-MySQL reconciliation is paused by the Firebase no-cost read quota, with zero of 70 collections copied. The account-only target is `users`, `loginDirectory`, and `employeeCodes`. Production MySQL currently contains 17 user profiles, 6 login-directory records, and 6 employee-code records; their account fields and indexes match the available private Firestore projection. A fresh encrypted Firestore snapshot is still blocked by `RESOURCE_EXHAUSTED`, and three additional cached employee profiles lack usable login/code indexes and need identity review before import. Firebase Authentication remains the sign-in provider. Keep Firebase enabled and working workflows on the current hybrid path until a fresh source snapshot and account checks are complete.

- [FSM web portal](https://echelbee.in/fsm-portal/)
- [GitHub release downloads](https://github.com/kautikbhardwaj/Echelbee-FSM/releases)
- [Deployment and validation report](docs/build60-fix-report.md)
- [Automatic Git backup](docs/GITHUB_AUTO_SYNC.md)

## Repository map

| Path | Contents |
| --- | --- |
| `lib/` | Flutter HRM, attendance, payroll, field work, reports, machines/customers, sales, marketing and communications modules |
| `android/` | Native Android location, sessions, offline upload, calls, PDF handling and app updates |
| `web/` | Flutter web shell and assets |
| `milesweb-backend/` | Current Node.js session/monitoring backend, durable jobs and tests |
| `api/` | Portal PHP integrations, source discovery and support email |
| `website/` | FSM service-form and website adapters |
| `website/site/` | Current custom echelbee.in PHP, reporting, tracking, public brochures and images |
| `website/pixel-tools/` | Free Pixel Tools WordPress plugin source |
| `website/marketing-assets/` | Public company review QR and poster assets |
| `assets/` | Company graphics, blank report templates and field maps |
| `firestore.rules`, `firestore.indexes.json` | Firestore access rules and indexes |
| `test/`, `rules-tests/` | Flutter and Firestore regression tests |
| `scripts/` | Release, migration, deployment, verification and automatic backup tooling |
| `docs/` | Current operational documentation and validation evidence |
| `docs/original-specification/` | Original master specification and initial design documents |
| `docs/project-history/` | Historical architecture and business/implementation reference documents |
| `third_party/` | Vendored Whisper package and its upstream notices/licenses |
| `session-functions/` | Retained earlier Firebase Functions implementation; not deployed by the current Firebase configuration |

Historical planning documents describe earlier designs. Current runtime and deployment instructions take precedence for the deployed application. Original specification documents are preserved for traceability.

## Development

Install Flutter, the Android SDK/JDK required by `android/`, and Node.js 22 or later for backend development.

```sh
flutter pub get
flutter test
flutter build web --release --base-href /fsm-portal/
flutter build apk --release
```

The Firebase client configuration identifies the existing project; it does not contain a server credential. Database authorization is enforced by Firestore rules and server-verified sessions. Production secrets must be supplied privately. `website/site/.env.example` and `milesweb-backend/runtime.example.json` document configuration shape without containing live credentials.

See [MilesWeb backend operations](milesweb-backend/README.md) for deployment and emulator tests. Firebase remains on Spark, and server processing uses the existing MilesWeb subscription. Resource and free-tier quotas apply; this repository does not enable a billing upgrade or paid service.

## Source and release storage

The repository contains source, tests, configuration templates, public company assets, blank report templates and project documentation. APK/web bundles are attached to GitHub Releases because the signed APK exceeds GitHub's normal per-file Git limit. Reproducible caches, installed dependencies, old deployment archives, recordings, live databases, private keys and `.env` values are excluded.

This repository is public. The auto-backup checks candidate files for credentials and stops rather than publishing a detected secret or a conflicting edit. Generated database/business records remain in their existing private storage and are not Git backups.

Publication of source to GitHub does not deploy the website, change database rules, or push an APK to employee devices. Those production actions remain separate.
