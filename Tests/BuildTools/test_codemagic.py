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
    def test_simulator_aac_decoder_is_scoped(self):
        source = (ROOT / "submodules/ffmpeg/Sources/FFMpeg/build-ffmpeg-bazel.sh").read_text(encoding="utf8")
        subprocess.run([BASH, "-n"], input=source, text=True, check=True)
        selection = source[source.index('ARCH_CONFIGURE_FLAGS="$CONFIGURE_FLAGS"'):source.index('CONFIGURED_MARKER="$THIN/$RAW_ARCH/configured_marker"')]
        for platform, decoder in (("iPhoneSimulator", "aac"), ("iPhoneOS", "aac_at"), ("MacOSX", "aac_at"), ("linux", None)):
            with self.subTest(platform=platform):
                script = f"CONFIGURE_FLAGS=base\nPLATFORM={platform}\n" + selection + '\necho "$ARCH_CONFIGURE_FLAGS"'
                result = subprocess.run([BASH], input=script, text=True, capture_output=True, check=True)
                expected = "base" + (f" --enable-decoder={decoder}" if decoder else "")
                self.assertEqual(result.stdout.strip(), expected)

    def test_codemagic_caches_libxray_with_the_bazel_caches(self):
        workflow = (ROOT / "codemagic.yaml").read_text(encoding="utf8")
        self.assertEqual(workflow.count("$HOME/banana-libxray"), 2)
        self.assertIn("$HOME/banana-bazel-actions", workflow)
        self.assertIn("$HOME/banana-bazel-qa-actions", workflow)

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
                    self.assertIn("prune_bazel_caches.py", script)
                    self.assertIn("LIBXRAY_CACHE=", script)
                    self.assertIn("BAZEL_DISK_CACHE_MAX_SIZE", script)
                if target == "prepare":
                    self.assertIn("LIBXRAY_CACHE", script)
                    self.assertIn("restore_xray_cache", script)

    @staticmethod
    def qa_budget_function(script):
        start = script.index("check_qa_budget() {")
        end = script.index("\n}\n", start) + len("\n}\n")
        return script[start:end]

    def test_qa_budget_stops_when_deadline_is_reached(self):
        script = (BUILD / "codemagic-sim-qa.sh").read_text(encoding="utf8")
        budget = self.qa_budget_function(script)
        for deadline, expected in (("", 0), ("101", 0), ("100", 1), ("99", 1)):
            with self.subTest(deadline=deadline):
                result = subprocess.run([BASH], input='set -euo pipefail\ndate() { echo 100; }\n' + budget + 'check_qa_budget\n',
                                        text=True, capture_output=True, timeout=5,
                                        env=dict(os.environ, BANANA_QA_DEADLINE_EPOCH=deadline))
                self.assertEqual(result.returncode, expected, result.stderr)
                if expected:
                    self.assertIn("QA shard soft deadline exceeded", result.stderr)

    def test_capture_reboots_only_a_stopped_phone_once(self):
        script = (BUILD / "codemagic-sim-qa.sh").read_text(encoding="utf8")
        capture = script[script.index(': > "$QA_OUT/captures.txt"'):script.index("\ncapture_documents=")]
        stubs = r"""
set -euo pipefail
QA_OUT="$PWD"
capture_documents="$PWD/Documents"
mkdir -p screens navigation Documents
UDID=qa
BUNDLE_ID=app
active_recorder=""
apply_status_bar() { echo status >> events; }
sleep() { :; }
jq() { if [ "$1" = -e ]; then return 0; fi; cat; }
xcrun() {
  case "$2" in
    list) echo "$STATE" ;;
    bootstatus) echo reboot >> events ;;
    ui) echo "$5" >> events ;;
    get_app_container) pwd ;;
    launch) echo '{}' > Documents/ui-test-traits.json; echo 'chat:user:1001' > Documents/ui-test-screen.started ;;
    io)
      echo shot >> events
      echo partial > "$5"
      if [ "$FAIL" = always ] || ! grep -q reboot events; then return 149; fi
      echo complete > "$5" ;;
    terminate) echo terminated >> events ;;
    *) return 5 ;;
  esac
}
"""
        for state, failure, expected in (("Shutdown", "once", 0), ("Shutdown", "always", 149), ("Booted", "once", 149)):
            with self.subTest(state=state, failure=failure), tempfile.TemporaryDirectory() as tmp:
                run = subprocess.run([BASH], cwd=tmp, capture_output=True, timeout=90, text=True,
                                     env=dict(os.environ, STATE=state, FAIL=failure, BANANA_QA_DEADLINE_EPOCH=""),
                                     input=stubs + self.qa_budget_function(script) + capture + "\ncapture graphite graphite chat:user:1001\n")
                self.assertEqual(run.returncode, expected, run.stderr)
                events = Path(tmp, "events").read_text().splitlines()
                self.assertEqual(events.count("reboot"), int(state == "Shutdown"))
                self.assertEqual(events.count("shot"), 2 if state == "Shutdown" else 1)
                if expected == 0:
                    self.assertEqual(events, ["shot", "reboot", "status", "dark", "shot", "terminated"])
                    frame = Path(tmp, "screens/graphite-chat-user-1001.png")
                    self.assertEqual(frame.read_text().strip(), "complete")
                    self.assertEqual(frame.with_suffix(".png.interrupted").read_text().strip(), "partial")

    def test_first_launch_needs_no_signed_in_capture_state(self):
        script = (BUILD / "codemagic-sim-qa.sh").read_text()
        launch = script[script.index("launch_and_wait() {"):script.index('touch "$QA_OUT/qa-started"')]
        stubs = """
set -euo pipefail
UDID=qa
BUNDLE_ID=app
QA_OUT=qa-artifacts
xcrun() { echo "app: $$"; }
sleep() { :; }
"""
        subprocess.run([BASH], input=stubs + launch + "launch_and_wait 20 --ui-test\n",
                       text=True, check=True, capture_output=True, timeout=5)
        guard = script[script.index("finish_qa() {"):script.index('  if [ -n "$active_recorder"')]
        for stage, expected in (("first-launch", 1), ("interactions", 1), ("complete", 0)):
            result = subprocess.run([BASH], input=guard + '  exit "$status"\n}\nqa_stage=' + stage + '\nfinish_qa\n',
                                    text=True, capture_output=True, timeout=5)
            self.assertEqual(result.returncode, expected, result.stderr)

    def test_simulator_capture_inventory(self):
        script = (BUILD / "codemagic-sim-qa.sh").read_text()
        capture = script[script.index("capture() {"):script.index("  if capture_once")]
        plan = script[script.index("capture_started="):script.index("# Static shard completes all layouts")]
        stubs = r"""
set -euo pipefail
QA_OUT="$PWD"
mkdir -p screens
UDID=qa
: > captures.txt
xcrun() { :; }
jq() { return 0; }
echo stale > screens/extra.png
echo stale > screens/xl-ru-search.png
touch -t 200001010000 screens/xl-ru-search.png
touch -t 200101010000 qa-started
"""
        fake = r"""
  if [ "$appearance-$name" != "$MISSING" ]; then echo captured > "screens/$appearance-$name.png"; fi
}
"""
        for missing in ("", "xl-ru-search"):
            with self.subTest(missing=missing), tempfile.TemporaryDirectory() as tmp:
                result = subprocess.run([BASH], cwd=tmp, input=stubs + self.qa_budget_function(script) + capture + fake + plan,
                                        text=True, capture_output=True, env=dict(os.environ, MISSING=missing, BANANA_QA_DEADLINE_EPOCH=""))
                if missing:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("Missing screenshot: xl-ru-search", result.stderr)
                    continue
                self.assertEqual(result.returncode, 0, result.stderr)
                names = Path(tmp, "captures.txt").read_text().splitlines()
                self.assertEqual(len(names), len(set(names)))
                # Preserve every earlier capture, not only their count. The two profile-layout
                # captures were added in 8e5059be; 1d13f0a9 added the two custom theme pickers.
                baseline = set((ROOT / "Tests/BuildTools/fixtures/simulator-captures-0c1c9bb0.txt").read_text().splitlines())
                self.assertEqual(len(baseline), 157)
                self.assertEqual(set(names), baseline | {
                    "saved-profile-light-chat-user-1001-profile",
                    "saved-profile-dark-chat-user-1001-profile",
                    "customLight-customization",
                    "customDark-customization",
                })
                self.assertIn("xl-contrast-dark-ru-chat-user-1001-profile", names)
                self.assertIn("xl-contrast-dark-ru-chat-user-1002-reply", names)
                self.assertEqual(sum(name.endswith("-ru-customization") for name in names), 11)
                self.assertIn("neutralNight-ru-customization", names)
                self.assertIn("xl-ru-customization", names)
                self.assertIn("ru-extras-ghost", names)
                self.assertIn("dark-ru-extras-tabSearch", names)
                self.assertIn("contrast-ru-chats", names)
                self.assertEqual(sum(name.endswith("-chats-folders") for name in names[-10:]), 10)

    def test_device_layout_inventory(self):
        script = (BUILD / "codemagic-sim-qa.sh").read_text()
        capture = script[script.index("capture() {"):script.index("  if capture_once")]
        layouts = script[script.index("capture_device_layouts() {"):script.index("capture_started=")]
        stubs = """
set -euo pipefail
QA_OUT="$PWD"
UDID=original
RUNTIMES=fixture
RUNTIME=ios
APP=telegram
BUNDLE_ID=qa
: > captures.txt
xcrun() { echo simulated; }
jq() { cat; }
sleep() { :; }
wait_for_marker() { :; }
apply_status_bar() { :; }
"""
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run([BASH], cwd=tmp, input=stubs + self.qa_budget_function(script) + capture + "}\n" + layouts + "capture_device_layouts\n",
                           env=dict(os.environ, BANANA_QA_DEADLINE_EPOCH=""),
                           text=True, capture_output=True, check=True)
            names = Path(tmp, "captures.txt").read_text().splitlines()
            self.assertEqual(len(names), 16)
            for layout in ("narrow", "tablet", "landscape"):
                self.assertIn(layout + "-chat-user-1002-reply", names)
                self.assertIn(layout + "-chats", names)
        self.assertIn("capture_device_layouts\n  verify_screens\n  qa_stage=complete", script)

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
