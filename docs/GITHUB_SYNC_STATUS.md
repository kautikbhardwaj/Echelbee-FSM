# GitHub source backup status

Repository: https://github.com/kautikbhardwaj/Echelbee-FSM

Branch: `main`.

The complete current source, public assets, blank report templates and architecture documents were uploaded. The signed Build 60 APK, web bundle and Android release manifest are attached to the GitHub `build-60` release rather than stored as oversized Git blobs.

The Windows background backup is installed for the current user and starts again at sign-in. It checks saved changes every 30 seconds, commits eligible edits, retries offline pushes, and verifies the remote commit. It does not automatically deploy production or publish employee APK updates.

The twelve local backup regression tests passed. Runtime credentials, live databases, recordings, generated caches and old deployment archives are excluded from the public repository.

This document was created after the background process started, as an end-to-end check that a newly saved file reaches GitHub without a manual commit or push. Machine-specific status, logs and mirror progress are kept inside `.git/`.

See [operation and pause instructions](GITHUB_AUTO_SYNC.md).
