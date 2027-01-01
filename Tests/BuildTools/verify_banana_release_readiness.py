"""Negative release guard for the 13.6 rollout. Candidate builds/tests remain available.

The source assertions are necessary, never evidence of a completed native test.
Do not lift the review hold until the reviewed exact candidate passed the
native camera/recipient/export, protocol/account and complete Signature QA
matrix. A successful parse, host fixture, or build is insufficient.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import re
import sys

# Source-controlled guard, not an environment, entitlement, or workflow input.
# Lift only in a reviewed change after exact native and protocol evidence.
RELEASE_REVIEW_APPROVED = False

# The explicitly reviewed Layer 240 TL byte inventory plus legacy video alias.
# If upstream changes the codec, review the new complete schema atomically.
EXPECTED_LAYER = 240
EXPECTED_SCHEMA_SHA256 = "5835fed62f2c2f92d71db507e3264abbc8202f8dca2f1317a8dab99ab83d613c"
LAYER_FILE = "submodules/TelegramCore/Sources/State/Serialization.swift"
SCHEMA_FILE = "submodules/TelegramApi/swift_scheme.tl"
FLAGS = {
    "rawAtlasDeliveryVerified": "submodules/TelegramUI/Components/DualVideoMessage/DualVideoMessageCamera/Sources/Capture/BananaDualVideoCapturePolicy.swift",
    "nativeExportVerified": "submodules/MediaPickerUI/Sources/BananaGalleryShapeSanitizer.swift",
    "composedExportHasNativeProof": "submodules/SaveToCameraRoll/Sources/ComposedRoundVideoExport.swift",
}


def version_needs_hold(value: str) -> bool:
    if not isinstance(value, str) or not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", value):
        raise ValueError("Unrecognized app version; refusing to publish")
    return tuple(map(int, value.split(".")[:2])) >= (13, 6)


def exactly_one(pattern: str, text: str, label: str) -> str:
    matches = re.findall(pattern, text, re.M)
    if len(matches) != 1:
        raise ValueError(f"{label}: expected exactly one literal source declaration")
    return matches[0]


def blockers(layer: int, schema: str, flags: dict[str, bool], approved: bool) -> list[str]:
    failures = []
    if layer != EXPECTED_LAYER:
        failures.append(f"Negotiated layer {layer} is not reviewed layer {EXPECTED_LAYER}.")
    if schema != EXPECTED_SCHEMA_SHA256:
        failures.append("TL bytes are not the reviewed Layer 240 schema and compatibility alias.")
    for field in FLAGS:
        if flags.get(field) is not True:
            failures.append(f"Native proof flag {field} remains closed.")
    if not approved:
        failures.append("Independent exact native/protocol release review is still on hold.")
    return failures


def inspect(root: Path) -> list[str]:
    version = json.loads((root / "versions.json").read_text(encoding="utf-8"))["app"]
    if not version_needs_hold(version):
        # Existing releases retain their original, independent workflow checks.
        return []
    layer = int(exactly_one(
        r'^\s*public func currentLayer\(\) -> UInt \{\s*return (\d+)\s*\}',
        (root / LAYER_FILE).read_text(encoding="utf-8"), "Negotiated layer"))
    schema = hashlib.sha256((root / SCHEMA_FILE).read_bytes()).hexdigest()
    flags = {}
    for field, name in FLAGS.items():
        flags[field] = exactly_one(
            r'^\s*(?:(?:public|private|internal|fileprivate) )?(?:static )?let '
            + re.escape(field) + r'\s*=\s*(true|false)\s*$',
            (root / name).read_text(encoding="utf-8"), field) == "true"
    return blockers(layer, schema, flags, RELEASE_REVIEW_APPROVED)


def main() -> int:
    try:
        failures = inspect(Path(__file__).resolve().parents[2])
    except (ValueError, TypeError, KeyError, OSError) as error:
        print(f"Refusing to publish: {error}", file=sys.stderr)
        return 1
    if failures:
        for failure in failures:
            print(f"Refusing to publish: {failure}", file=sys.stderr)
        return 1
    print("Source release hold check passed; independent release evidence is still required.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
