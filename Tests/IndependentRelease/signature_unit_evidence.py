"""Verify both actual native protection and profile renderer XCTest logs."""
import argparse
import hashlib
import json
from pathlib import Path
import re
from zipfile import ZipFile, BadZipFile
try:
    from .archive_lock_unit_evidence import verify_archive_lock_log
except ImportError:
    from archive_lock_unit_evidence import verify_archive_lock_log

METHOD = re.compile(r"Test Case ['\"].*SmartShelfProtectionTests[ .]testCachedRestrictionTransitionsFailClosed\]?[\"'] passed")
RENDERER = re.compile(r"Test Case ['\"].*NavigationExpansionRendererTests[ .]testDestinationReturnReportsActualOutcomeAndRestoresViews\]?[\"'] passed")
PHOTO = re.compile(r"Test Case ['\"].*NavigationBarComponentViewTests[ .]test_photoContrastBackingOnlyGenericControls\]?[\"'] passed")
LEGACY = re.compile(r"Test Case ['\"].*PeerInfoNavigationThemeTests[ .]test_legacyExpandedPhotoUsesRealBackingAndKeepsWhiteKeys\]?[\"'] passed")
SUMMARY = re.compile(r"Executed 1 test[s]?, with 0 failures")


def verify(archive, digest, sha, build_id):
    if not re.fullmatch("[0-9a-f]{40}", sha) or not re.fullmatch("[0-9a-f]{64}", digest) or not build_id.strip():
        raise ValueError("Expected full source SHA, archive SHA256, and external native build ID")
    hasher = hashlib.sha256()
    with Path(archive).open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            hasher.update(chunk)
    if hasher.hexdigest() != digest:
        raise ValueError("Unit archive digest mismatch")
    with ZipFile(archive) as zipped:
        names = zipped.namelist()
        if len(set(names)) != len(names):
            raise ValueError("Duplicate archive paths")
        def read(name):
            return zipped.read(name).decode("utf-8", errors="strict")
        if read("commit.txt").strip() != sha:
            raise ValueError("Unit archive commit mismatch")
        if read("build-id.txt").strip() != build_id:
            raise ValueError("Unit archive native build ID mismatch")
        if read("status.txt").splitlines() != ["stage=complete", "status=0"]:
            raise ValueError("Native unit lane not complete")
        if not read("environment.txt").strip() or not read("prepare.log").strip():
            raise ValueError("Missing native setup evidence")
        log = read("bazel-testlogs/test.log")
        if not METHOD.search(log) or not SUMMARY.search(log):
            raise ValueError("Actual exact XCTest method pass and count missing")
        if not METHOD.search(read("unit.log")):
            raise ValueError("Missing Make/Bazel execution log")
        renderer_log=read("renderer-bazel-testlogs/test.log")
        if not RENDERER.search(renderer_log) or not SUMMARY.search(renderer_log) or not RENDERER.search(read("renderer-unit.log")):
            raise ValueError("Missing actual separate exact renderer XCTest pass/count/execution")
        photo_log=read("photo-contrast-bazel-testlogs/test.log")
        if not PHOTO.search(photo_log) or not SUMMARY.search(photo_log) or not PHOTO.search(read("photo-contrast-unit.log")):
            raise ValueError("Missing actual separate photo navigation tint XCTest pass/count/execution")
        legacy_log=read("legacy-photo-bazel-testlogs/test.log")
        if not LEGACY.search(legacy_log) or not SUMMARY.search(legacy_log) or not LEGACY.search(read("legacy-photo-unit.log")):
            raise ValueError("Missing actual separate legacy photo navigation theme XCTest pass/count/execution")
        archive_lock_tests = verify_archive_lock_log(read("archive-lock-unit.log"))
        password_flow = read("archive-password-flow.log")
        for marker in (
            "Owner reset: rejected/stale authentication, cancellation, persistence failure/retry and replacement: passed",
            "Full-screen unlock: wrong password, cooldown, success, close, 20 release cycles, no host and owner reset: passed",
            "Archive password persistence failure/retry, mismatches and 20 prompt release cycles: passed",
            "First chat lock protects only the selected chat: passed",
            "Credential confirmation waits for durable policy; exact presentation fence survives account switch and rolls back storage failure: passed",
            "Fresh generic enrollment normalizes only an empty target set; valid prior scopes and existing individual/owner behavior preserved: passed",
            "Obsolete confirmation cannot write/unlock; management-only proof does not open session: passed",
        ):
            if marker not in password_flow:
                raise ValueError("Missing extracted password flow regression proof")
        if not all(marker in read("archive-wiring.log") for marker in ("V2 protected rows, strict authorization, reference-only menus and scoped relock wiring: passed", "Initial enrollment presentation fence and exact durable render receipt: passed")):
            raise ValueError("Missing Archive lock structural regression proof")
    return {"status": "VERIFIED_UNIT", "commit": sha, "build_id": build_id,
            "native_test": "SmartShelfProtectionTests/testCachedRestrictionTransitionsFailClosed",
            "native_tests": ["SmartShelfProtectionTests/testCachedRestrictionTransitionsFailClosed",
                             "NavigationExpansionRendererTests/testDestinationReturnReportsActualOutcomeAndRestoresViews",
                             "NavigationBarComponentViewTests/test_photoContrastBackingOnlyGenericControls",
                             "PeerInfoNavigationThemeTests/test_legacyExpandedPhotoUsesRealBackingAndKeepsWhiteKeys"], "tests": 4, "archive_lock_tests": archive_lock_tests}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("archive", type=Path)
    ap.add_argument("--sha256", required=True)
    ap.add_argument("--commit", required=True)
    ap.add_argument("--build-id", required=True)
    args = ap.parse_args()
    try:
        result = verify(args.archive, args.sha256, args.commit, args.build_id)
    except (OSError, ValueError, KeyError, BadZipFile) as exc:
        result = {"status": "NOT_VERIFIED", "issue": str(exc)}
    print(json.dumps(result))
    return 0 if result["status"] == "VERIFIED_UNIT" else 1


if __name__ == "__main__":
    raise SystemExit(main())
