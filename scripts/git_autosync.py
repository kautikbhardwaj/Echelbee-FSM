"""Commit and push saved project changes using existing Git credentials.

No token is stored here. Machine paths/configuration and logs stay inside .git.
Run --watch for continuous local backups or --once for one safe attempt.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

EXPECTED_REMOTE = "https://github.com/kautikbhardwaj/Echelbee-FSM.git"
SKIP_DIRS = {
    ".git", "node_modules", "build", ".dart_tool", ".gradle", ".cxx",
    ".idea", ".vscode", "__pycache__", "private", "secrets", "recordings",
    "wp-admin", "wp-content", "wp-includes", "qa-private",
}
SKIP_SUFFIXES = {
    ".apk", ".aab", ".zip", ".7z", ".tgz", ".pem", ".key", ".p12",
    ".pfx", ".jks", ".keystore", ".sql", ".sqlite", ".sqlite3", ".db",
    ".log", ".tmp", ".pyc",
}
SECRET_PATTERNS = {
    "private key": re.compile(rb"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----"),
    "GitHub token": re.compile(rb"\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{50,})"),
    "OAuth access token": re.compile(rb"\bya29\.[A-Za-z0-9_.-]{20,}"),
    "OAuth refresh token": re.compile(rb"\b1//[A-Za-z0-9_-]{25,}"),
    "AWS access key": re.compile(rb"\bAKIA[0-9A-Z]{16}\b"),
    "Stripe secret key": re.compile(rb"\bsk_live_[A-Za-z0-9]{20,}"),
}
LITERAL_SECRET = re.compile(
    rb"(?i)\b(?:password|client_secret|smtp_pass(?:word)?|mail_pass(?:word)?|api_secret|"
    rb"webhook_secret|token_key)\s*(?:=>|=|:)\s*[\x22\x27]([^\x22\x27\r\n]{8,})[\x22\x27]"
)


class SyncError(RuntimeError):
    pass


def run_git(repo: Path, *args: str, ok: tuple[int, ...] = (0,)) -> subprocess.CompletedProcess:
    environment = os.environ.copy()
    environment["GIT_TERMINAL_PROMPT"] = "0"
    environment["GCM_INTERACTIVE"] = "never"
    result = subprocess.run(
        ["git", "-C", str(repo), *args], capture_output=True,
        env=environment, timeout=120,
        creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0,
    )
    if result.returncode not in ok:
        # Never log remote output: a credential helper could include sensitive data.
        raise SyncError(f"git {args[0]} failed (exit {result.returncode}); retry pending")
    return result


def digest(path: Path) -> str:
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def private_path(relative: str) -> bool:
    p = Path(relative)
    if p.as_posix().replace("\\", "/") == "milesweb-backend/db/schema.sql":
        return False
    name = p.name.lower()
    if any(part.lower() in SKIP_DIRS for part in p.parts):
        return True
    if name.startswith(".env") and not name.endswith(".example"):
        return True
    if name in {"local.properties", "key.properties", ".flutter-plugins-dependencies"}:
        return True
    if p.suffix.lower() in SKIP_SUFFIXES:
        return True
    return any(s in name for s in ("service-account", "service_account", "credentials.json"))


def source_files(root: Path):
    for here, dirs, files in os.walk(root):
        dirs[:] = sorted(d for d in dirs if d.lower() not in SKIP_DIRS and not Path(here, d).is_symlink())
        for name in sorted(files):
            path = Path(here, name)
            relative = path.relative_to(root)
            if not path.is_symlink() and not private_path(str(relative)):
                yield relative, path


def save_json(path: Path, data) -> None:
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(data, indent=2), encoding="utf-8")
    temporary.replace(path)


def reconcile_mirrors(repo: Path, mirrors: list, state_path: Path) -> int:
    state = json.loads(state_path.read_text(encoding="utf-8")) if state_path.exists() else {}
    changed = 0
    for mirror in mirrors:
        source = Path(mirror["source"]).resolve()
        destination = (repo / mirror["destination"]).resolve()
        if not destination.is_relative_to(repo) or destination == repo:
            raise SyncError("Mirror destination must be a subfolder of this repository")
        if not source.is_dir():
            # A disconnected OneDrive/external disk is not a request to delete a mirror.
            continue
        key = mirror["destination"]
        previous = state.get(key, {})
        current = {}
        for relative, original in source_files(source):
            name = relative.as_posix()
            fingerprint = digest(original)
            target = destination / relative
            old = previous.get(name)
            current[name] = fingerprint
            if old == fingerprint:
                continue
            if target.exists():
                actual = digest(target)
                if actual != fingerprint and (old is None or actual != old):
                    raise SyncError(f"Both copies changed; resolve mirror conflict: {key}/{name}")
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(original, target)
            changed += 1
        for name, old in previous.items():
            if name in current:
                continue
            target = (destination / name).resolve()
            if not target.is_relative_to(destination):
                raise SyncError("Invalid mirror state path")
            if target.is_file():
                if digest(target) != old:
                    raise SyncError(f"Deleted source conflicts with edited repository file: {key}/{name}")
                # Only an unchanged generated mirror is removed; its Git history remains.
                target.unlink()
                changed += 1
        state[key] = current
    save_json(state_path, state)
    return changed


def inspect_bytes(name: str, data: bytes) -> list[str]:
    findings = []
    if private_path(name):
        findings.append("private/runtime file")
    if len(data) > 90 * 1024 * 1024:
        findings.append("file over the source backup limit; use GitHub Releases")
    for category, pattern in SECRET_PATTERNS.items():
        if pattern.search(data):
            findings.append(category)
    if b"\0" not in data[:8192] and not Path(name).name.endswith(".example"):
        for match in LITERAL_SECRET.finditer(data):
            value = match.group(1).lower()
            placeholders = (b"example", b"placeholder", b"your-", b"your_", b"change-me", b"test-", b"not-a-real", b"process.env", b"os.environ")
            if not any(marker in value for marker in placeholders):
                findings.append("embedded credential literal")
                break
    return findings


def scan_tree(repo: Path) -> int:
    listing = run_git(repo, "ls-files", "--cached", "--others", "--exclude-standard", "-z").stdout
    names = sorted(set(os.fsdecode(p) for p in listing.split(b"\0") if p))
    failures = []
    checked = 0
    for name in names:
        path = repo / name
        if not path.is_file():
            continue
        checked += 1
        for finding in inspect_bytes(name, path.read_bytes()):
            failures.append(f"{name}: {finding}")
    if failures:
        raise SyncError("Upload stopped by source safety check:\n" + "\n".join(failures))
    return checked


def validate(repo: Path, config: dict) -> None:
    if not config.get("enabled", False):
        raise SyncError("Automatic sync is disabled in local configuration")
    expected = config.get("remote", EXPECTED_REMOTE)
    origin = run_git(repo, "remote", "get-url", "origin").stdout.decode().strip()
    if origin != expected or expected != EXPECTED_REMOTE:
        raise SyncError("Unexpected repository destination; automatic push paused")
    branch = run_git(repo, "branch", "--show-current").stdout.decode().strip()
    if branch != config.get("branch", "main"):
        raise SyncError("A different branch is checked out; automatic push paused")
    git_dir = repo / ".git"
    for marker in ("index.lock", "MERGE_HEAD", "CHERRY_PICK_HEAD", "rebase-merge", "rebase-apply"):
        if (git_dir / marker).exists():
            raise SyncError("A manual Git operation is in progress; automatic push paused")
    if run_git(repo, "diff", "--cached", "--quiet", ok=(0, 1)).returncode == 1:
        raise SyncError("Manually staged files detected; automatic push paused")


def sync_once(repo: Path, config: dict, *, audit_only=False) -> dict:
    validate(repo, config)
    reconcile_mirrors(repo, config.get("mirrors", []), repo / ".git/echelbee-mirror-state.json")
    count = scan_tree(repo)
    if audit_only:
        return {"checkedFiles": count, "audit": "passed"}
    dirty = bool(run_git(repo, "status", "--porcelain", "--untracked-files=normal").stdout)
    if dirty:
        run_git(repo, "add", "-A", "--", ".")
        try:
            # Inspect what will actually be published, including binary/private paths.
            staged = run_git(repo, "diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z").stdout
            for raw in staged.split(b"\0"):
                if not raw:
                    continue
                name = os.fsdecode(raw)
                data = run_git(repo, "show", ":" + name).stdout
                if inspect_bytes(name, data):
                    raise SyncError(f"Staged file failed safety check: {name}")
            message = "Backup project changes " + time.strftime("%Y-%m-%d %H:%M:%S %z")
            run_git(repo, "commit", "-m", message)
        except BaseException:
            # validate() established that the index was empty before our staging.
            run_git(repo, "reset", "--quiet", ok=(0, 128))
            raise
    head = run_git(repo, "rev-parse", "HEAD").stdout.decode().strip()
    confirmed = repo / ".git/echelbee-last-pushed"
    if not dirty and confirmed.exists() and confirmed.read_text().strip() == head:
        return {"checkedFiles": count, "committedChanges": False, "head": head, "pushed": True}
    # Retry an offline push even when no additional files changed.
    run_git(repo, "push", "origin", config.get("branch", "main"))
    remote = run_git(repo, "ls-remote", "origin", "refs/heads/" + config.get("branch", "main")).stdout.decode().split()
    if not remote or remote[0] != head:
        raise SyncError("Remote commit verification did not match")
    confirmed.write_text(head + "\n", encoding="utf-8")
    return {"checkedFiles": count, "committedChanges": dirty, "head": head, "pushed": True}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--watch", action="store_true")
    parser.add_argument("--once", action="store_true")
    parser.add_argument("--audit", action="store_true")
    args = parser.parse_args()
    repo = args.repo.resolve()
    if not (repo / ".git").is_dir():
        raise SyncError("Expected a normal Git repository")
    config_path = repo / ".git/echelbee-autosync.json"
    if not config_path.is_file():
        raise SyncError("Run the installer to configure automatic sync on this laptop")
    lock = (repo / ".git/echelbee-autosync.lock").open("a+b")
    try:
        if os.name == "nt":
            import msvcrt
            lock.seek(0)
            if lock.read(1) == b"":
                lock.write(b"0"); lock.flush()
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except (OSError, BlockingIOError):
        return 0
    last_message = None
    while True:
        config = json.loads(config_path.read_text(encoding="utf-8-sig"))
        started = time.time()
        try:
            result = sync_once(repo, config, audit_only=args.audit)
            result["status"] = "ok"
            code = 0
        except Exception as error:
            result = {"status": "error", "message": str(error)}
            code = 1
        result["checkedAt"] = time.strftime("%Y-%m-%dT%H:%M:%S%z")
        save_json(repo / ".git/echelbee-autosync-status.json", result)
        message = json.dumps({k: v for k, v in result.items() if k != "checkedAt"})
        if message != last_message:
            with (repo / ".git/echelbee-autosync.log").open("a", encoding="utf-8") as log:
                log.write(result["checkedAt"] + " " + message + "\n")
            last_message = message
        if not args.watch:
            print(json.dumps(result, indent=2))
            return code
        # No model/API usage. Group nearby saves into a small, regular backup.
        time.sleep(max(5, int(config.get("intervalSeconds", 30)) - (time.time() - started)))


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except SyncError as error:
        if sys.stderr:
            print(str(error), file=sys.stderr)
        raise SystemExit(1)
