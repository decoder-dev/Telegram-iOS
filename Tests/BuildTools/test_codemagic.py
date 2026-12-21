"""Exercise the Codemagic bootstrap without a network, Xcode, or a signing identity."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / "build-system"
BASH = ("C:/Program Files/Git/bin/bash.exe" if os.name == "nt" else shutil.which("bash"))


@unittest.skipUnless(BASH and Path(BASH).exists(), "Bash is required")
class CodemagicBuild(unittest.TestCase):
    def test_workflows(self):
        for target in ("prepare", "sim-qa", "ipa", "interactions"):
            with self.subTest(target=target):
                script = (BUILD / f"codemagic-{target}.sh").read_text(encoding="utf8")
                subprocess.run([BASH, "-n"], input=script, text=True, check=True)
                if target in ("sim-qa", "ipa"):
                    self.assertIn("bash build-system/codemagic-prepare.sh", script)
                    self.assertIn("--ciFast", script)
                    self.assertIn('--cacheDir="$BAZEL_CACHE_DIR"', script)
                    self.assertIn("BAZEL_REPO_CACHE=", script)

    def test_independent_preparation_jobs_propagate_errors(self):
        # Simulate a successful download and extraction. A failed checksum must
        # stop extraction even when the parent shell is waiting on another job.
        stubs = r"""
git() {
  case "$1" in
    rev-parse) pwd ;;
    -c) echo modules >> "$root/jobs"; test "$FAIL" != modules ;;
    *) return 0 ;;
  esac
}
xcodebuild() { return 0; }
xcrun() { echo metal >> "$root/jobs"; test "$FAIL" != metal; }
python3() { echo checks >> "$root/jobs"; test "$FAIL" != checks; }
curl() { echo download >> "$root/jobs"; test "$FAIL" != download; }
shasum() { cat >/dev/null; echo checksum >> "$root/jobs"; test "$FAIL" != checksum; }
mktemp() { mkdir -p "$root/tmp"; echo "$root/tmp"; }
unzip() {
  echo extract >> "$root/jobs"
  local fw="$root/tmp/extracted/LibXray.xcframework"
  mkdir -p "$fw/ios-arm64" "$fw/ios-arm64_x86_64-simulator"
  touch "$fw/Info.plist"
}
sleep() { return 0; }
root="$PWD"
"""
        script = (BUILD / "codemagic-prepare.sh").read_text(encoding="utf8")
        for failure in ("", "metal", "modules", "download", "checksum", "checks"):
            with self.subTest(failure=failure), tempfile.TemporaryDirectory() as tmp:
                Path(tmp, "submodules/TgVoipWebrtc/tgcalls").mkdir(parents=True)
                run = subprocess.run([BASH], input=stubs + script, cwd=tmp,
                                     env=dict(os.environ, FAIL=failure), capture_output=True,
                                     text=True, timeout=20)
                self.assertEqual(run.returncode, int(bool(failure)), run.stderr)
                jobs = Path(tmp, "jobs").read_text().splitlines()
                self.assertTrue({"modules", "metal", "download"}.issubset(jobs))
                if failure in ("checksum", "download"):
                    self.assertNotIn("extract", jobs)
                if not failure:
                    self.assertIn("checks", jobs)
                    self.assertIn("extract", jobs)
