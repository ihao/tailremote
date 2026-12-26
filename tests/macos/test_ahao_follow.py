"""Exercise the fork check on synthetic, local-only histories."""
import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("follow", ROOT / "scripts/ahao-follow.py")
follow = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(follow)


class FollowTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        follow.ROOT = self.root
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "test")
        self.git("config", "user.email", "test@example.test")
        self.git("config", "commit.gpgsign", "false")
        self.commit("base")
        self.git("update-ref", follow.MAIN, "HEAD")
        self.git("switch", "-qc", "ahao")
        self.commit("custom")
        self.git("update-ref", follow.CUSTOM, "HEAD")
        self.git("switch", "-q", "main")

    def git(self, *args):
        return subprocess.check_output(["git", "-c", "core.hooksPath=/dev/null", *args], cwd=self.root)

    def commit(self, data, name="device.txt"):
        (self.root / name).write_text(data)
        self.git("add", "--", name)
        self.git("commit", "-qm", data)

    def test_current(self):
        self.assertEqual(follow.status()["state"], "current")

    def test_incoming(self):
        self.commit("new", "media.txt")
        self.git("update-ref", follow.MAIN, "HEAD")
        report = follow.status()
        self.assertEqual((report["state"], report["pending"], report["incoming"]), ("review", 1, ["media.txt"]))

    def test_conflict_preserves_worktree(self):
        self.commit("upstream")
        self.git("update-ref", follow.MAIN, "HEAD")
        (self.root / "pending").write_text("untracked")
        before = self.git("status", "--porcelain")
        report = follow.status()
        self.assertEqual(report["state"], "conflicts")
        self.assertEqual(report["overlap"], ["device.txt"])
        self.assertEqual(report["conflicts"], ["device.txt"])
        self.assertEqual(self.git("status", "--porcelain"), before)
        self.assertEqual((self.root / "device.txt").read_text(), "upstream")

    def test_reject_other_remote(self):
        self.git("remote", "add", "origin", "https://example.test/other.git")
        with self.assertRaises(ValueError):
            follow.status(fetch=True)
