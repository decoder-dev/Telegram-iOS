#!/bin/bash
# Dedicated disposable Mac (NOT a 120-minute Codemagic workflow). Build both
# revisions before measuring, then run same native XCTest source on same host,
# two disposable devices on one runtime. Raw evidence only; no peak/battery claims.
set -euo pipefail
if [ "$#" -ne 7 ]; then
    echo "Usage: $0 BASELINE_CHECKOUT CANDIDATE_CHECKOUT CANDIDATE_SHA RUNTIME_ID NARROW_DEVICE_TYPE LARGE_DEVICE_TYPE NEW_OUTPUT_DIRECTORY" >&2
    exit 2
fi
test "$(uname -s)" = Darwin
base="$(cd "$1" && pwd -P)"
candidate="$(cd "$2" && pwd -P)"
expected="$3"
runtime="$4"
narrow_type="$5"
large_type="$6"
out="$7"
base_sha=a36002eea45e7cd40bf597867d6403a83da244a0
source_path=Telegram/Tests/Sources/BananaGramUXPerformanceUITests.swift
fixture_path=submodules/TelegramCore/Sources/Utils/TestOfflineFixture.swift
test "$base" != "$candidate"
test "$narrow_type" != "$large_type"
class="${BANANA_PERF_CLASS:-both}"
case "$class" in both|narrow|large) ;; *) exit 2 ;; esac
test "$expected" != "$base_sha"
test "$(git -C "$base" rev-parse HEAD)" = "$base_sha"
test "$(git -C "$candidate" rev-parse HEAD)" = "$expected"
git -C "$base" diff --quiet
git -C "$base" diff --cached --quiet
git -C "$candidate" diff --quiet
git -C "$candidate" diff --cached --quiet
cmp "$base/$source_path" "$candidate/$source_path"
mkdir "$out"
out="$(cd "$out" && pwd -P)"
case "$out/" in "$base/"*|"$candidate/"*) echo "Output must be outside both checkouts" >&2; exit 2;; esac
{
    date -u
    xcodebuild -version
    xcode-select -p
    sysctl -n hw.model
    sysctl -n hw.memsize
    sysctl -n hw.ncpu
    sw_vers
    printf 'runtime=%s\nnarrow=%s\nlarge=%s\n' "$runtime" "$narrow_type" "$large_type"
    printf 'baseline=%s\ncandidate=%s\nconfiguration=Debug\nnetwork=offline-fixture\n' "$base_sha" "$expected"
    shasum -a 256 "$candidate/$source_path"
} > "$out/context.txt"
cp "$candidate/$source_path" "$out/workload.swift"
# Preserve both default fixture sources for semantic comparability review.
cp "$base/$fixture_path" "$out/baseline-fixture.swift"
cp "$candidate/$fixture_path" "$out/candidate-fixture.swift"
xcrun simctl list runtimes -j > "$out/runtimes.json"
xcrun simctl list devicetypes -j > "$out/device-types.json"
# Two fresh devices; no other device is erased or deleted.
narrow=''
large=''
cleanup() {
    local rc=$?
    trap - EXIT
    for udid in "$narrow" "$large"; do
        if [ -n "$udid" ]; then
            xcrun simctl shutdown "$udid" || true
            xcrun simctl delete "$udid" || true
        fi
    done
    printf 'exit=%s\n' "$rc" > "$out/status.txt"
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 124' TERM INT
if [ "$class" != large ]; then narrow="$(xcrun simctl create Banana-Perf-Narrow "$narrow_type" "$runtime")"; fi
if [ "$class" != narrow ]; then large="$(xcrun simctl create Banana-Perf-Large "$large_type" "$runtime")"; fi
build_udid="${large:-$narrow}"
printf '%s\n%s\n' "$narrow" "$large" > "$out/disposable-udids.txt"
export LIBXRAY_CACHE="${LIBXRAY_CACHE:-$HOME/banana-libxray}"
export BAZEL_REPO_CACHE="${BAZEL_REPO_CACHE:-$HOME/banana-bazel-qa-repositories}"
cache="${BAZEL_CACHE_DIR:-$HOME/banana-bazel-qa-actions}"
mkdir -p "$LIBXRAY_CACHE" "$BAZEL_REPO_CACHE" "$cache"
# Make.py creates and opens a project (and quits Xcode); use only a dedicated Mac.
# Prepare each exact checkout once; submodule patches intentionally match existing build scripts.
prepare() (
    set -euo pipefail
    label="$1"
    repo="$2"
    cd "$repo"
    bash build-system/codemagic-prepare.sh 2>&1 | tee "$out/$label-prepare.log"
    python3 -u build-system/Make/Make.py --overrideXcodeVersion \
      --bazelUserRoot="/private/var/tmp/_bazel_banana_perf_$label" --cacheDir="$cache" \
      generateProject --configurationPath=build-system/sideload-configuration.json \
      --disableProvisioningProfiles --disableExtensions --buildNumber=10000 2>&1 | tee "$out/$label-project.log"
    test -d Telegram.xcodeproj
    xcodebuild -project Telegram.xcodeproj -list -json > "$out/$label-schemes.json"
    # Freeze scheme; don't silently select another test bundle.
    python3 - "$out/$label-schemes.json" <<'PY'
import json,sys
assert "Telegram" in json.load(open(sys.argv[1]))["project"]["schemes"], "Expected Telegram scheme missing"
PY
    # Build first, measure only after both revisions are compiled.
    xcodebuild -project Telegram.xcodeproj -scheme Telegram -configuration Debug \
      -destination "platform=iOS Simulator,id=$build_udid" \
      -derivedDataPath "$out/$label-derived" \
      -only-testing:iOSAppUITestSuite/BananaGramUXPerformanceUITests \
      -parallel-testing-enabled NO -collect-test-diagnostics never \
      build-for-testing 2>&1 | tee "$out/$label-build.log"
)
prepare baseline "$base"
prepare candidate "$candidate"
# Cold-start same model and OS build, same recorded UDID after erasing specifically
# created disposable test device. No installed personal app or real account.
run() (
    set -euo pipefail
    label="$1"
    repo="$2"
    class="$3"
    udid="$4"
    prefix="$out/$label-$class"
    cd "$repo"
    xcrun simctl shutdown "$udid" 2>/dev/null || true
    xcrun simctl erase "$udid"
    xcrun simctl bootstatus "$udid" -b
    # Fixed measured idle before each run; thermal state still requires review.
    sleep 300
    date -u > "$prefix-context.txt"
    pmset -g therm >> "$prefix-context.txt" 2>&1 || true
    xcrun simctl list devices "$runtime" -j > "$prefix-devices.json"
    defaults read com.apple.iphonesimulator ConnectHardwareKeyboard >> "$prefix-context.txt" 2>&1 || true
    xcodebuild -project Telegram.xcodeproj -scheme Telegram -configuration Debug \
      -destination "platform=iOS Simulator,id=$udid" \
      -derivedDataPath "$out/$label-derived" \
      -only-testing:iOSAppUITestSuite/BananaGramUXPerformanceUITests \
      -parallel-testing-enabled NO -collect-test-diagnostics never \
      -resultBundlePath "$prefix.xcresult" test-without-building 2>&1 | tee "$prefix-test.log"
    test -d "$prefix.xcresult"
    xcrun xcresulttool get test-results tests --path "$prefix.xcresult" > "$prefix-tests.json"
    xcrun xcresulttool get test-results summary --path "$prefix.xcresult" > "$prefix-summary.json"
    python3 - "$prefix-test.log" <<'PY'
from pathlib import Path
import re,sys
log=Path(sys.argv[1]).read_text(errors="replace")
methods=("testResponsiveColdLaunch","testScrollAppMetrics","testTypingAppMetrics","testSearchAppMetrics","testIdleForegroundAppMetrics")
for method in methods:
    if not re.search(r"Test Case ['\"].*BananaGramUXPerformanceUITests[ .]"+method+r"\]?[\"'] passed",log):
        raise SystemExit("Missing actual pass for "+method)
if not re.search(r"Executed 5 tests, with 0 failures",log):
    raise SystemExit("Missing exact five-test suite summary")
# XCTest prints measured values; retain them (the xcresult is authoritative).
for line in log.splitlines():
    if "measured" in line.lower() and ("values:" in line.lower() or "average:" in line.lower()):
        print(line)
PY
    xcrun simctl shutdown "$udid"
)
# Fixed balanced order across classes; no simultaneous tests/compilation.
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
if [ "$class" != narrow ]; then
    run baseline "$base" large "$large"
    run candidate "$candidate" large "$large"
fi
if [ "$class" != large ]; then
    run candidate "$candidate" narrow "$narrow"
    run baseline "$base" narrow "$narrow"
fi
printf 'Native XCTest A/B capture complete; requires raw metric comparability, peak RSS, idle/background traces and thermal review.\n' > "$out/measurement-note.txt"
