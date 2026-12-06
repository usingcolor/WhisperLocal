import importlib.util
import shutil
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load(name, filename):
    spec = importlib.util.spec_from_file_location(name, ROOT / "scripts" / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


repo = load("check_repo", "check-repo.py")
release = load("check_release", "check-release.py")

COPIED = [
    "project.yml",
    "README.md",
    ".github/release-notes.md",
    "Benchmarks/README.md",
    "Benchmarks/ContextBench/README.md",
    "Benchmarks/cases/transcripts.json",
    "Benchmarks/ContextBench/cases/sessions.json",
    "Benchmarks/PolishBench/Bench.swift",
]


class CopiedRepo(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for rel in COPIED:
            (self.root / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / rel, self.root / rel)

    def edit(self, rel, old, new):
        path = self.root / rel
        text = path.read_text()
        self.assertIn(old, text)
        path.write_text(text.replace(old, new, 1))

    def failures(self):
        return repo.run(self.root)


class RepoChecksTests(CopiedRepo):
    def test_the_repository_passes(self):
        self.assertEqual(repo.run(ROOT), [])

    def test_copy_passes(self):
        self.assertEqual(self.failures(), [])

    def test_rejects_a_committed_team_id(self):
        self.edit("project.yml", "    CODE_SIGN_STYLE: Automatic\n",
                  "    CODE_SIGN_STYLE: Automatic\n    DEVELOPMENT_TEAM: ABCDE12345\n")
        self.assertTrue(any("check_no_team_id" in f for f in self.failures()))

    def test_rejects_a_real_looking_key(self):
        (self.root / "leak.txt").write_text("key = sk-proj-" + "A1b2C3d4" * 6)
        self.assertTrue(any("check_no_secrets" in f for f in self.failures()))

    def test_allows_short_fixture_keys(self):
        (self.root / "fixture.txt").write_text("paste sk-proj-abcdefghijklmnopqrstuvwx1234 here")
        self.assertEqual(self.failures(), [])

    def test_rejects_an_intel_slice(self):
        self.edit("project.yml", "ARCHS: arm64", "ARCHS: arm64 x86_64")
        self.assertTrue(any("check_arm64_only" in f for f in self.failures()))

    def test_rejects_transformers_bump_without_whisperkit(self):
        self.edit("project.yml", "minorVersion: 1.1.6", "minorVersion: 1.3.0")
        self.assertTrue(any("check_transformers_pin" in f for f in self.failures()))

    def test_rejects_a_stale_case_count(self):
        self.edit("Benchmarks/README.md", "125 hand-written cases", "120 hand-written cases")
        self.assertTrue(any("check_benchmark_counts" in f for f in self.failures()))

    def test_rejects_a_command_missing_from_usage(self):
        self.edit("Benchmarks/PolishBench/Bench.swift", "      probe    ", "      xprobe   ")
        self.assertTrue(any("check_bench_usage" in f for f in self.failures()))


class ReleaseNotesTests(CopiedRepo):
    def check(self):
        release.check(self.root)

    def test_release_metadata_passes(self):
        self.check()

    def test_rejects_html_comments(self):
        self.edit(".github/release-notes.md", "## ", "<!-- maintainer note -->\n\n## ")
        with self.assertRaisesRegex(ValueError, "HTML comment"):
            self.check()

    def test_rejects_a_hand_written_signing_state(self):
        self.edit(".github/release-notes.md", "{{SIGNING_SECTION}}",
                  "{{SIGNING_SECTION}}\n\nThis DMG is Developer ID signed, Apple-notarized, and stapled.")
        with self.assertRaisesRegex(ValueError, "signing state"):
            self.check()


if __name__ == "__main__":
    unittest.main()
