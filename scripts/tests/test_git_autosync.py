import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("git_autosync", Path(__file__).parents[1] / "git_autosync.py")
sync = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(sync)


class SafetyTests(unittest.TestCase):
    def test_runtime_credentials_excluded_but_template_allowed(self):
        for name in (".env", "website/site/.env.production", "private/runtime.json", "keys/key.pem", "service-account.json", "audio/recordings/call.wav"):
            self.assertTrue(sync.private_path(name), name)
        self.assertFalse(sync.private_path("website/site/.env.example"))
        self.assertFalse(sync.private_path("assets/report_templates/service.pdf"))

    def test_private_key_and_oauth_token_are_rejected(self):
        key = b"-----BEGIN " + b"PRIVATE KEY-----"
        self.assertIn("private key", sync.inspect_bytes("source.txt", key))
        token = b"ya" + b"29." + b"A" * 35
        self.assertIn("OAuth access token", sync.inspect_bytes("source.txt", token))

    def test_credential_literal_rejected_but_placeholder_allowed(self):
        self.assertIn("embedded credential literal", sync.inspect_bytes("config.php", b"password = '" + b"sensitive-value" + b"'"))
        self.assertFalse(sync.inspect_bytes("config.php", b"password = 'your-password'"))


class MirrorTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.repo = self.base / "repo"
        self.repo.mkdir()
        self.source = self.base / "external"
        self.source.mkdir()
        self.state = self.base / "mirror.json"
        self.mirrors = [{"source": str(self.source), "destination": "website/site"}]

    def reconcile(self):
        return sync.reconcile_mirrors(self.repo, self.mirrors, self.state)

    def test_copy_change_and_delete_preserve_private_environment(self):
        original = self.source / "index.php"
        original.write_text("first")
        (self.source / ".env").write_text("private configuration")
        self.assertEqual(self.reconcile(), 1)
        target = self.repo / "website/site/index.php"
        self.assertEqual(target.read_text(), "first")
        self.assertFalse((target.parent / ".env").exists())
        original.write_text("second")
        self.assertEqual(self.reconcile(), 1)
        original.unlink()
        self.assertEqual(self.reconcile(), 1)
        self.assertFalse(target.exists())

    def test_conflicting_edits_never_overwrite_repository(self):
        original = self.source / "index.php"
        original.write_text("first")
        self.reconcile()
        target = self.repo / "website/site/index.php"
        target.write_text("repository edit")
        original.write_text("external edit")
        with self.assertRaisesRegex(sync.SyncError, "Both copies changed"):
            self.reconcile()
        self.assertEqual(target.read_text(), "repository edit")

    def test_missing_external_folder_does_not_delete_mirror(self):
        (self.source / "index.php").write_text("first")
        self.reconcile()
        self.mirrors[0]["source"] = str(self.base / "disconnected")
        self.assertEqual(self.reconcile(), 0)
        self.assertTrue((self.repo / "website/site/index.php").exists())

    def test_mirror_cannot_escape_repository(self):
        self.mirrors[0]["destination"] = "../outside"
        with self.assertRaises(sync.SyncError):
            self.reconcile()


class GitIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.repo = self.base / "repo"
        self.repo.mkdir()
        self.remote = self.base / "origin.git"
        subprocess.run(["git", "init", "--bare", str(self.remote)], check=True, capture_output=True)
        self.git("init", "-b", "main")
        self.git("config", "user.name", "Synthetic sync test")
        self.git("config", "user.email", "sync-test@example.invalid")
        self.git("remote", "add", "origin", self.remote.as_uri())
        self.config = {"remote": self.remote.as_uri(), "enabled": True, "branch": "main"}
        self.remote_patch = patch.object(sync, "EXPECTED_REMOTE", self.remote.as_uri())
        self.remote_patch.start()
        self.addCleanup(self.remote_patch.stop)

    def git(self, *args):
        return subprocess.run(["git", "-C", str(self.repo), *args], check=True, capture_output=True).stdout.decode().strip()

    def test_commit_push_deletion_and_no_empty_commit(self):
        (self.repo / "main.txt").write_text("first")
        result = sync.sync_once(self.repo, self.config)
        first = result["head"]
        self.assertEqual(self.git("ls-remote", "origin", "refs/heads/main").split()[0], first)
        self.assertFalse(sync.sync_once(self.repo, self.config)["committedChanges"])
        (self.repo / "main.txt").unlink()
        result = sync.sync_once(self.repo, self.config)
        self.assertNotEqual(first, result["head"])
        self.assertEqual(self.git("ls-tree", "--name-only", "HEAD"), "")

    def test_manual_staging_is_left_untouched(self):
        (self.repo / "manual.txt").write_text("manual change")
        self.git("add", "manual.txt")
        with self.assertRaisesRegex(sync.SyncError, "Manually staged"):
            sync.sync_once(self.repo, self.config)
        self.assertEqual(self.git("diff", "--cached", "--name-only"), "manual.txt")

    def test_offline_push_retries_without_losing_local_commit(self):
        (self.repo / "main.txt").write_text("first")
        sync.sync_once(self.repo, self.config)
        offline = self.base / "offline-origin.git"
        self.assertTrue(self.remote.resolve().is_relative_to(self.base.resolve()))
        self.assertTrue(offline.resolve().is_relative_to(self.base.resolve()))
        self.remote.rename(offline)
        try:
            (self.repo / "main.txt").write_text("saved while offline")
            with self.assertRaisesRegex(sync.SyncError, "push failed"):
                sync.sync_once(self.repo, self.config)
            local_head = self.git("rev-parse", "HEAD")
        finally:
            offline.rename(self.remote)
        result = sync.sync_once(self.repo, self.config)
        self.assertFalse(result["committedChanges"])
        self.assertEqual(result["head"], local_head)
        self.assertEqual(self.git("ls-remote", "origin", "refs/heads/main").split()[0], local_head)

    def test_embedded_secret_blocks_commit(self):
        (self.repo / "credentials.txt").write_bytes(b"client_secret = '" + b"sensitive-value" + b"'")
        with self.assertRaisesRegex(sync.SyncError, "safety check"):
            sync.sync_once(self.repo, self.config)
        self.assertEqual(self.git("diff", "--cached", "--name-only"), "")

    def test_diverged_remote_is_not_force_pushed(self):
        (self.repo / "main.txt").write_text("first")
        sync.sync_once(self.repo, self.config)
        other = self.base / "other"
        subprocess.run(["git", "clone", "-b", "main", str(self.remote), str(other)], check=True, capture_output=True)
        subprocess.run(["git", "-C", str(other), "config", "user.name", "Other test"], check=True)
        subprocess.run(["git", "-C", str(other), "config", "user.email", "other@example.invalid"], check=True)
        (other / "remote.txt").write_text("remote edit")
        for args in (("add", "."), ("commit", "-m", "remote edit"), ("push", "origin", "main")):
            subprocess.run(["git", "-C", str(other), *args], check=True, capture_output=True)
        remote_head = self.git("ls-remote", "origin", "refs/heads/main").split()[0]
        (self.repo / "local.txt").write_text("local edit")
        with self.assertRaisesRegex(sync.SyncError, "push failed"):
            sync.sync_once(self.repo, self.config)
        self.assertEqual(self.git("ls-remote", "origin", "refs/heads/main").split()[0], remote_head)


if __name__ == "__main__":
    unittest.main()
