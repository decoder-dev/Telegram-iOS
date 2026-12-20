"""Reject stale IPA outputs before uploading them to either CI service."""
import plistlib
import re
import sys
import zipfile


def check_version(path, version, build):
    with zipfile.ZipFile(path) as archive:
        roots = [name for name in archive.namelist()
                 if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
        if len(roots) != 1:
            raise ValueError("Expected exactly one main app in the IPA")
        info = plistlib.loads(archive.read(roots[0]))
    actual = info.get("CFBundleShortVersionString"), info.get("CFBundleVersion")
    if actual != (version, build):
        raise ValueError(f"Expected {version} ({build}), got {actual}")
    print(f"Verified IPA version {version} ({build})")


if __name__ == "__main__":
    check_version(*sys.argv[1:])
