# Automatic project source backup

Destination: [kautikbhardwaj/Echelbee-FSM](https://github.com/kautikbhardwaj/Echelbee-FSM), branch `main`.

The local backup process checks saved project changes every 30 seconds. It groups nearby saves into commits, pushes them with the existing GitHub CLI sign-in and verifies the remote commit. There is no recurring AI job, paid API or additional service subscription. The laptop must be powered on; an Internet connection and valid GitHub sign-in are required to push.

## What is included

The active FSM source folder is the repository. Current website files, the Pixel Tools plugin, public marketing assets and the original specification are mirrored from the existing working folders into the paths listed in the root README. The original website repository and its remote are left unchanged.

Machine-specific mirror paths and progress records stay under `.git/`. They contain no authentication tokens and are not published. Another checkout does not automatically start pushing; installation is explicit.

## Protection and failure handling

- Runtime `.env` files, private keys, recordings, database dumps, dependency/build caches and old output archives are excluded.
- Before a commit, candidate files and the actual staged content are scanned for high-confidence credential patterns. A detected secret blocks publication; only the file name and type are logged.
- A second backup process cannot run concurrently. A manual staged change, merge, rebase or different branch pauses automatic commits.
- If both an original website file and its repository mirror changed, neither edit is overwritten. Resolve the named conflict before resuming.
- A missing/disconnected source folder never deletes its mirror. A deliberate source-file deletion removes only an unchanged mirrored copy, preserving its Git history.
- Offline changes can be committed locally. A failed push is retried on the next check. The process never force-pushes or silently resolves remote divergence.
- The process does not publish MilesWeb files, edit Firebase data/rules, send mail or activate APK updates.

## Local operation

The installer creates a current-user Windows Startup shortcut named **Echelbee FSM Git Auto Sync** and starts a hidden `pythonw.exe` process. It restarts automatically at the next Windows sign-in. No administrator account, new access token or visible console window is needed.

From the repository:

```powershell
python scripts/git_autosync.py --audit
python scripts/git_autosync.py --once
Get-Content .git/echelbee-autosync-status.json
Get-Content .git/echelbee-autosync.log -Tail 10
```

Pause by setting `enabled` to `false` in `.git/echelbee-autosync.json`; restore it to `true` to resume. To remove automatic startup, delete the named shortcut from the Windows Startup folder. This does not delete source files or remote commits. The running process can also be stopped in Task Manager by identifying its `git_autosync.py --watch` command line.

To reinstall the startup entry using an existing local configuration:

```powershell
./scripts/Install-GitAutoSync.ps1 -StartNow
```

The configuration must name the expected repository and branch. It is intentionally local: copying the repository does not copy an instruction to upload another machine's files.

## Validation

Twelve local tests exercise Git commit/push against disposable bare repositories, deletion backups, offline retry, secret blocking, manual-index preservation, remote-divergence protection, mirrored updates/deletes, conflicting edits, unavailable folders and path-boundary checks.

```powershell
python -m unittest discover -s scripts/tests -v
```
