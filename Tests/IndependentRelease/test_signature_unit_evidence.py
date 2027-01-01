"""Synthetic archives test verification policy; these are not native results."""
import hashlib
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

from Tests.IndependentRelease.signature_unit_evidence import verify
from Tests.IndependentRelease.archive_lock_unit_evidence import METHODS, verify_archive_lock_log


class SignatureUnitEvidenceTest(unittest.TestCase):
    def test_row_source_cases_are_mandatory_and_unique(self):
        # Synthetic method logs test only the evidence checker. A plausible
        # summary cannot compensate for an omitted, duplicated or extra case.
        new_cases = (
            "RowPreviewSourceTests/testRecognizesOnlyTheExactSourceAndItsCurrentAccount",
            "RowPreviewSourceTests/testReuseDoesNotKeepTheOldChatOrFollowAnotherRowsSource",
            "ArchiveSessionTests/testPresentationFenceIsSynchronousAndScopedToExactLogin",
            "ArchiveSettingsTests/testOpaqueProtectionPresentationRevisionSurvivesEveryOtherWrite",
        )
        def log(cases):
            return "".join(
                f"Test Case '-[ArchiveSessionTests.{suite} {method}]' passed (0.01 seconds).\n"
                for suite, method in (case.split("/") for case in cases)
            ) + "Executed 30 tests, with 0 failures (0 unexpected)\n"
        self.assertEqual(len(METHODS), 30)
        for case in new_cases:
            with self.subTest(case=case):
                self.assertEqual(METHODS.count(case), 1)
                without = [other for other in METHODS if other != case]
                for invalid in (without, [*without, without[0]], [*METHODS, case],
                                [*without, "RowPreviewSourceTests/testUnexpected"]):
                    with self.assertRaises(ValueError):
                        verify_archive_lock_log(log(invalid))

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
        files["archive-lock-unit.log"] = "".join(
            f"Test Case '-[ArchiveSessionTests.{suite} {method}]' passed (0.01 seconds).\n"
            for suite, method in (entry.split("/") for entry in METHODS)
        ) + f"Executed {len(METHODS)} tests, with 0 failures (0 unexpected)\n"
        files["archive-password-flow.log"] = "\n".join((
            "Owner reset: rejected/stale authentication, cancellation, persistence failure/retry and replacement: passed",
            "Full-screen unlock: wrong password, cooldown, success, close, 20 release cycles, no host and owner reset: passed",
            "Archive password persistence failure/retry, mismatches and 20 prompt release cycles: passed",
            "First chat lock protects only the selected chat: passed",
            "Obsolete confirmation cannot write/unlock; management-only proof does not open session: passed",
            "Credential confirmation waits for durable policy; exact presentation fence survives account switch and rolls back storage failure: passed",
            "Fresh generic enrollment normalizes only an empty target set; valid prior scopes and existing individual/owner behavior preserved: passed",
        ))
        files["archive-wiring.log"] = "V2 protected rows, strict authorization, reference-only menus and scoped relock wiring: passed\nInitial enrollment presentation fence and exact durable render receipt: passed"
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / "unit.zip"
            def archive(data):
                with ZipFile(path, "w") as zipped:
                    for name, value in data.items():
                        zipped.writestr(name, value)
                return hashlib.sha256(path.read_bytes()).hexdigest()
            digest = archive(files)
            result = verify(path, digest, sha, "native-id")
            self.assertEqual(result["tests"], 4)
            self.assertEqual(result["archive_lock_tests"], 30)
            for changed in ("commit.txt", "build-id.txt", "status.txt", "bazel-testlogs/test.log", "unit.log","renderer-bazel-testlogs/test.log","renderer-unit.log","photo-contrast-bazel-testlogs/test.log","photo-contrast-unit.log","legacy-photo-bazel-testlogs/test.log","legacy-photo-unit.log","archive-lock-unit.log","archive-password-flow.log","archive-wiring.log"):
                digest = archive({**files, changed: "invalid"})
                with self.assertRaises(ValueError):
                    verify(path, digest, sha, "native-id")
            digest = archive(files)
            with self.assertRaises(ValueError):
                verify(path, "f"*64, sha, "native-id")
