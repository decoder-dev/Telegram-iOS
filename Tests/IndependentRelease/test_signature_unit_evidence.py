"""Synthetic archives test verification policy; these are not native results."""
import hashlib
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

from Tests.IndependentRelease.signature_unit_evidence import verify


class SignatureUnitEvidenceTest(unittest.TestCase):
    def test_native_archive_binding(self):
        sha = "a" * 40
        files = {
            "commit.txt": sha,
            "build-id.txt": "native-id",
            "status.txt": "stage=complete\nstatus=0\n",
            "environment.txt": "Xcode\n",
            "prepare.log": "Prepared\n",
            "unit.log": "Test Case '-[Module.SmartShelfProtectionTests testCachedRestrictionTransitionsFailClosed]' passed (0.001 seconds).\n",
            "bazel-testlogs/test.log": "Test Case '-[Module.SmartShelfProtectionTests testCachedRestrictionTransitionsFailClosed]' passed (0.001 seconds).\nExecuted 1 test, with 0 failures (0 unexpected)\n",
            "renderer-unit.log": "Test Case '-[Module.NavigationExpansionRendererTests testDestinationReturnReportsActualOutcomeAndRestoresViews]' passed (0.001 seconds).\n",
            "renderer-bazel-testlogs/test.log": "Test Case '-[Module.NavigationExpansionRendererTests testDestinationReturnReportsActualOutcomeAndRestoresViews]' passed (0.001 seconds).\nExecuted 1 test, with 0 failures (0 unexpected)\n",
            "photo-contrast-unit.log": "Test Case '-[Module.NavigationBarComponentViewTests test_photoContrastBackingOnlyGenericControls]' passed (0.001 seconds).\n",
            "photo-contrast-bazel-testlogs/test.log": "Test Case '-[Module.NavigationBarComponentViewTests test_photoContrastBackingOnlyGenericControls]' passed (0.001 seconds).\nExecuted 1 test, with 0 failures (0 unexpected)\n",
            "legacy-photo-unit.log": "Test Case '-[Module.PeerInfoNavigationThemeTests test_legacyExpandedPhotoUsesRealBackingAndKeepsWhiteKeys]' passed (0.001 seconds).\n",
            "legacy-photo-bazel-testlogs/test.log": "Test Case '-[Module.PeerInfoNavigationThemeTests test_legacyExpandedPhotoUsesRealBackingAndKeepsWhiteKeys]' passed (0.001 seconds).\nExecuted 1 test, with 0 failures (0 unexpected)\n",
        }
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / "unit.zip"
            def archive(data):
                with ZipFile(path, "w") as zipped:
                    for name, value in data.items():
                        zipped.writestr(name, value)
                return hashlib.sha256(path.read_bytes()).hexdigest()
            digest = archive(files)
            self.assertEqual(verify(path, digest, sha, "native-id")["tests"], 4)
            for changed in ("commit.txt", "build-id.txt", "status.txt", "bazel-testlogs/test.log", "unit.log","renderer-bazel-testlogs/test.log","renderer-unit.log","photo-contrast-bazel-testlogs/test.log","photo-contrast-unit.log","legacy-photo-bazel-testlogs/test.log","legacy-photo-unit.log"):
                digest = archive({**files, changed: "invalid"})
                with self.assertRaises(ValueError):
                    verify(path, digest, sha, "native-id")
            digest = archive(files)
            with self.assertRaises(ValueError):
                verify(path, "f"*64, sha, "native-id")
