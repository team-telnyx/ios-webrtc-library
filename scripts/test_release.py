"""Tests for scripts/release.py. Run from the repository root:

    python3 -m unittest discover -s scripts -p 'test_*.py'

Makes no network or git changes.
"""

import os
import shutil
import sys
import tempfile
import types
import unittest

# release.py imports `requests` at module level; the tests never use it.
try:
    import requests  # noqa: F401
except ImportError:
    sys.modules["requests"] = types.ModuleType("requests")

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import release  # noqa: E402

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class ParseReleaseVersionTests(unittest.TestCase):
    def test_defaults_to_milestone_dot_zero(self):
        self.assertEqual(release.parseReleaseVersion(None, 150), "150.0.0")
        self.assertEqual(release.parseReleaseVersion("  ", 150), "150.0.0")

    def test_accepts_patch_release(self):
        self.assertEqual(release.parseReleaseVersion("150.0.1", 150), "150.0.1")
        self.assertEqual(release.parseReleaseVersion(" 150.1.12 ", 150), "150.1.12")

    def test_rejects_shell_metacharacters(self):
        for value in [
            "150.0.1; printf RELEASE_VERSION_SHELL_PROBE",
            "150.0.1 && rm -rf ~",
            "150.0.1|cat",
            "$(id)",
            "`id`",
            "150.0.1\n150.0.2",
            "150.0.1 --force",
            "-150.0.1",
        ]:
            with self.subTest(value=value):
                with self.assertRaises(ValueError):
                    release.parseReleaseVersion(value, 150)

    def test_rejects_malformed_versions(self):
        for value in ["150", "150.0", "v150.0.0", "150.0.0-beta", "150.0.0.0", "１５０.0.0"]:
            with self.subTest(value=value):
                with self.assertRaises(ValueError):
                    release.parseReleaseVersion(value, 150)

    def test_rejects_version_of_another_milestone(self):
        with self.assertRaises(ValueError):
            release.parseReleaseVersion("151.0.0", 150)


class ParseMilestoneTests(unittest.TestCase):
    def test_accepts_number(self):
        self.assertEqual(release.parseMilestone(" 150 "), 150)

    def test_rejects_non_numbers(self):
        for value in [None, "", "M150", "150;id", "１５０", "-1"]:
            with self.subTest(value=value):
                with self.assertRaises(ValueError):
                    release.parseMilestone(value)


class RunTests(unittest.TestCase):
    def test_arguments_are_not_interpreted_by_a_shell(self):
        # With a shell, `;` would split this into two commands and `test` would fail.
        self.assertTrue(release.run(["test", "a; echo probe", "=", "a; echo probe"]))
        self.assertFalse(release.run(["false"]))


class UpdatePackageFilesTests(unittest.TestCase):
    def test_patch_release_updates_package_files(self):
        workdir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, workdir)
        for name in ["Package.swift", release.PODSPEC, "README.md"]:
            shutil.copy(os.path.join(REPO_ROOT, name), workdir)

        checksum = "ab" * 32
        metadata = release.BuildMetadata(filename="x.zip", checksum=checksum, commit="c", branch="branch-heads/7871", dsym="d.zip")
        rel = release.Release(milestone=150, version=release.parseReleaseVersion("150.0.1", 150), branch="branch-heads/7871")

        cwd = os.getcwd()
        os.chdir(workdir)
        self.addCleanup(os.chdir, cwd)
        release.updatePackageFiles(rel, metadata)

        with open("Package.swift") as f:
            package = f.read()
        self.assertIn("/releases/download/150.0.1/TelnyxWebRTC-M150.xcframework.zip", package)
        self.assertIn(f'checksum: "{checksum}"', package)
        with open(release.PODSPEC) as f:
            self.assertRegex(f.read(), r'spec\.version\s+= "150\.0\.1"')
        with open("README.md") as f:
            readme = f.read()
        self.assertIn('.upToNextMajor(from: "150.0.1")', readme)
        self.assertIn("pod 'Telnyx-WebRTC-lib', '~> 150.0.1'", readme)


if __name__ == "__main__":
    unittest.main()
