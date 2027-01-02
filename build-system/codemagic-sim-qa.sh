#!/bin/bash
# Codemagic Simulator QA: build the sim app and capture first-launch + signed-in screenshots/recordings.
# Mirrors the core of .github/workflows/simulator-qa.yml (priority stills + key navigation videos).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

export BAZEL_USER_ROOT=/private/var/tmp/_bazel_telegram_ios_qa
export BAZEL_CACHE_DIR="${BAZEL_CACHE_DIR:-$HOME/banana-bazel-qa-actions}"
export BAZEL_REPO_CACHE="${BAZEL_REPO_CACHE:-$HOME/banana-bazel-qa-repositories}"
export LIBXRAY_CACHE="${LIBXRAY_CACHE:-$HOME/banana-libxray}"
export BAZEL_DISK_CACHE_MAX_SIZE="${BAZEL_DISK_CACHE_MAX_SIZE:-1800M}"
export BAZEL_REPO_CACHE_MAX_SIZE="${BAZEL_REPO_CACHE_MAX_SIZE:-700M}"
export SIM_CONFIGURATION=debug_sim_arm64
QA_OUT="${QA_OUT:-qa-artifacts}"
QA_PHASE="${BANANA_QA_PHASE:-full}"
case "$QA_PHASE" in full|static|light|dark|signature|gift|round-gallery|saved-profile|archive-containment) ;; *) echo "Invalid QA phase" >&2; exit 2 ;; esac
# Each bounded shard must fail rather than claim success when time runs out.
# Leave ~20 minutes of script-time headroom for final ZIP/upload; the scheduler's
# independent 120-minute limit can still interrupt an exceptionally slow build.
if [ "$QA_PHASE" != full ]; then
  if [ "${GITHUB_ACTIONS:-}" = true ]; then
    # Standard ARM64 hosted Macs are slower than the Codemagic M4.
    export BANANA_QA_DEADLINE_EPOCH="$(( $(date +%s) + 18000 ))"
  else
  export BANANA_QA_DEADLINE_EPOCH="$(( $(date +%s) + 6000 ))"
  fi
fi
check_qa_budget() {
  if [ -n "${BANANA_QA_DEADLINE_EPOCH:-}" ] && [ "$(date +%s)" -ge "$BANANA_QA_DEADLINE_EPOCH" ]; then
    echo "QA shard soft deadline exceeded; preserve partial evidence, do not pass." >&2
    return 1
  fi
}
mkdir -p "$BAZEL_CACHE_DIR" "$BAZEL_REPO_CACHE" "$LIBXRAY_CACHE" "$QA_OUT/screens" "$QA_OUT/navigation" artifacts
python3 build-system/prune_bazel_caches.py "$BAZEL_CACHE_DIR" "$BAZEL_DISK_CACHE_MAX_SIZE"
python3 build-system/prune_bazel_caches.py "$BAZEL_REPO_CACHE" "$BAZEL_REPO_CACHE_MAX_SIZE"

APP_VERSION="$(python3 -c 'import json; print(json.load(open("versions.json"))["app"])')"
BUILD_NUMBER="${PROJECT_BUILD_NUMBER:-${BUILD_NUMBER:-0}}"
git rev-parse HEAD > "$QA_OUT/commit.txt"
printf '%s\n' "$QA_PHASE" > "$QA_OUT/phase.txt"
actual_commit="$(cat "$QA_OUT/commit.txt")"
if [ -n "${CM_COMMIT:-}" ] && [ "$actual_commit" != "$CM_COMMIT" ]; then
  echo "Checked-out commit does not match Codemagic CM_COMMIT" >&2; exit 1
fi
if [ -n "${BANANA_QA_EXPECTED_COMMIT:-}" ] && [ "$actual_commit" != "$BANANA_QA_EXPECTED_COMMIT" ]; then
  echo "Checked-out commit does not match requested QA candidate" >&2; exit 1
fi
if [ "$QA_PHASE" != full ]; then
  source build-system/qa/native_provider.sh
  banana_native_identity "$QA_PHASE" "$actual_commit"
  banana_native_provider_receipt "$QA_OUT" "$QA_PHASE" "$actual_commit"
fi
# Preserve partial evidence on early build or capture errors, too. Keep the failing exit code.
qa_stage=setup
active_recorder=""
finish_qa() {
  local status=$?
  trap - EXIT
  # A shell failure (including an unset variable on macOS Bash 3.2) can
  # enter the EXIT trap with status 0 before the interaction suite runs.
  if [ "$status" -eq 0 ] && [ "$qa_stage" != complete ]; then
    echo "QA stopped during $qa_stage before completing all checks" >&2
    status=1
  fi
  if [ -n "$active_recorder" ]; then
    kill -INT "$active_recorder" 2>/dev/null || true
    wait "$active_recorder" || true
  fi
  if [ -f "$QA_OUT/qa-started" ] && [ -n "${APP:-}" ]; then
    # Collect only crash reports for the app tested on this disposable machine.
    reports="$HOME/Library/Logs/DiagnosticReports"
    if [ -d "$reports" ]; then
      executable=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$APP/Info.plist" 2>/dev/null || true)
      if [ -n "$executable" ]; then
        mkdir -p "$QA_OUT/crashes"
        find "$reports" -maxdepth 1 -type f -newer "$QA_OUT/qa-started" \
          \( -name "$executable-*.ips" -o -name "$executable*.crash" \) -exec cp {} "$QA_OUT/crashes/" \; || true
      fi
    fi
    if [ "$status" -eq 0 ] && [ -n "$(ls -A "$QA_OUT/crashes" 2>/dev/null || true)" ]; then
      echo "Telegram crashed during QA. See crashes/ in the evidence bundle." >&2
      status=1
    fi
  fi
  printf 'stage=%s\nstatus=%s\n' "$qa_stage" "$status" > "$QA_OUT/status.txt"
  python3 build-system/prune_bazel_caches.py "$BAZEL_CACHE_DIR" "$BAZEL_DISK_CACHE_MAX_SIZE" || true
  python3 build-system/prune_bazel_caches.py "$BAZEL_REPO_CACHE" "$BAZEL_REPO_CACHE_MAX_SIZE" || true
  if [ "$QA_PHASE" = full ]; then
    ZIP_NAME="BananaGram-$APP_VERSION-$BUILD_NUMBER-sim-qa.zip"
  else
    ZIP_NAME="BananaGram-$APP_VERSION-$BUILD_NUMBER-$QA_PHASE-sim-qa.zip"
  fi
  (
    cd "$QA_OUT"
    zip -q -r -n .mp4:.png "../artifacts/$ZIP_NAME" .
  )
  shasum -a 256 "artifacts/$ZIP_NAME" | tee "artifacts/$ZIP_NAME.sha256"
  echo "Wrote artifacts/$ZIP_NAME"
  exit "$status"
}
trap finish_qa EXIT

# Run Apple SDK fixtures on the same Mac as the simulator. Keep the log in the
# evidence archive even when a test fails before the application is built.
qa_stage=tests
bash build-system/codemagic-qa-tests.sh 2>&1 | tee "$QA_OUT/preflight.log"

if [ "$QA_PHASE" = signature ]; then
  # Same Settings-only physical gates before the expensive app build.
  # These devices are destroyed; their evidence cannot substitute for the
  # actual app interactions on the final fresh Signature layout devices.
  qa_stage=signature-settings-preflight
  mkdir -p "$QA_OUT/settings-preflight"
  bash build-system/codemagic-signature-settings-preflight.sh "$QA_OUT/settings-preflight" "$actual_commit"     2>&1 | tee "$QA_OUT/settings-preflight.log"
  check_qa_budget
fi

qa_stage=prepare
bash build-system/codemagic-prepare.sh
qa_stage=build
python3 build-system/Make/ImportCertificates.py --path build-system/fake-codesigning/certs

set -o pipefail
python3 -u build-system/Make/Make.py \
  --overrideXcodeVersion \
  --bazelUserRoot="$BAZEL_USER_ROOT" \
  --cacheDir="$BAZEL_CACHE_DIR" \
  build --ciFast --continueOnError \
  --configurationPath=build-system/sideload-configuration.json \
  --codesigningInformationPath=build-system/fake-codesigning \
  --buildNumber=10000 \
  --configuration="$SIM_CONFIGURATION" \
  --disableExtensions \
  2>&1 | tee "$QA_OUT/simulator-build.log"

# Bind per-shard evidence to the source, actual freshly built archive and
# independent native builder. Binary hashes may differ between rebuilds.
if [ "$QA_PHASE" != full ]; then
  test -n "${BANANA_NATIVE_BUILD_ID:-}"
  ipa_sha="$(shasum -a 256 bazel-bin/Telegram/Telegram.ipa | awk '{print $1}')"
  python3 - "$QA_OUT/shard-provenance.json" "$actual_commit" "$QA_PHASE" "$BANANA_NATIVE_BUILD_ID" "$ipa_sha" <<'PYPROVENANCE'
import json,sys
from pathlib import Path
Path(sys.argv[1]).write_text(json.dumps(dict(commit=sys.argv[2],phase=sys.argv[3],buildId=sys.argv[4],ipaSha256=sys.argv[5]))+"\n")
PYPROVENANCE
fi
check_qa_budget

# --- Boot a plain numbered iPhone on the newest available iOS runtime ---
RUNTIMES="$(xcrun simctl list runtimes -j)"
PICK="$(echo "$RUNTIMES" | jq -r '
  [.runtimes[] | select(.isAvailable and (.name | startswith("iOS")))
   | {runtime: .identifier, version: .version,
      devices: [.supportedDeviceTypes[]? | select(.productFamily == "iPhone" and (.name | test("^iPhone [0-9]+( Pro)?$")))]}
   | select(.devices | length > 0)]
  | sort_by(.version | split(".") | map(tonumber))
  | last
  | if . == null then empty else "\(.runtime) \(.devices | sort_by(.name | capture("(?<n>[0-9]+)").n | tonumber) | last | .identifier)" end')"
test -n "$PICK"
RUNTIME="${PICK%% *}"
DEVICE_TYPE="${PICK##* }"
# On this disposable macOS builder, keep text input tests on the software keyboard.
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
echo "Runtime: $RUNTIME"
echo "Device type: $DEVICE_TYPE"
for attempt in 1 2; do
  UDID="$(xcrun simctl create "Telegram-CM-QA-$attempt" "$DEVICE_TYPE" "$RUNTIME")"
  if xcrun simctl bootstatus "$UDID" -b; then
    break
  fi
  xcrun simctl shutdown "$UDID" || true
  if [ "$attempt" = 2 ]; then
    echo "Failed to boot $DEVICE_TYPE on $RUNTIME twice" >&2
    exit 1
  fi
done
echo "UDID=$UDID"
# Attach the Simulator audio host to this disposable phone. A headless boot
# can leave the first audio queue waiting for HAL device registration.
simulator_app="$(xcode-select -p)/Applications/Simulator.app"
if /usr/bin/open -g "$simulator_app" --args -CurrentDeviceUDID "$UDID"; then
  echo "Simulator host requested for $UDID" > "$QA_OUT/audio-host.txt"
else
  echo "Simulator host unavailable, continuing headless with full checks" > "$QA_OUT/audio-host.txt"
fi
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
xcrun simctl spawn "$UDID" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
apply_status_bar() {
  xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
}
apply_status_bar

STAGE="$(mktemp -d /tmp/cm-sim-qa.XXXXXX)"
unzip -q bazel-bin/Telegram/Telegram.ipa -d "$STAGE"
APP="$STAGE/Payload/Telegram.app"
test -x "$APP/Telegram"
BUNDLE_ID="$(jq -r .bundle_id build-system/sideload-configuration.json)"
{
  git rev-parse HEAD
  xcodebuild -version
  xcrun simctl list runtimes
} > "$QA_OUT/environment.txt"
system_profiler SPAudioDataType 2>/dev/null | grep -E 'Default (Input|Output) Device|Channels|SampleRate' > "$QA_OUT/audio-routes.txt" || true

if ! xcrun simctl install "$UDID" "$APP"; then
  xcrun simctl bootstatus "$UDID" -b
  xcrun simctl install "$UDID" "$APP"
fi

launch_and_wait() {
  local settle="$1" started pid
  shift
  for attempt in 1 2; do
    if started="$(xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE_ID" "$@")"; then
      echo "$started"
      pid="${started##*: }"
      sleep "$settle"
      if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
        return 0
      fi
    fi
    echo "Simulator launch attempt $attempt did not keep Telegram running"
    sleep 5
  done
  echo "Telegram did not stay running for the first-launch capture" >&2
  return 1
}

touch "$QA_OUT/qa-started"
# First-launch light + recording, then dark
xcrun simctl ui "$UDID" appearance light
qa_stage=first-launch
xcrun simctl io "$UDID" recordVideo --codec h264 --force "$QA_OUT/first-launch.mp4" \
  > "$QA_OUT/first-launch.recording.log" 2>&1 &
VIDEO_PID=$!
active_recorder="$VIDEO_PID"
for _ in $(seq 1 50); do
  if grep -q 'Recording started' "$QA_OUT/first-launch.recording.log"; then break; fi
  sleep 0.1
done
grep -q 'Recording started' "$QA_OUT/first-launch.recording.log"
launch_and_wait 20 --ui-test
xcrun simctl io "$UDID" screenshot "$QA_OUT/welcome-light.png"
kill -INT "$VIDEO_PID"
wait "$VIDEO_PID" || true
active_recorder=""

xcrun simctl ui "$UDID" appearance dark
launch_and_wait 12 --ui-test --ui-test-keep-data --ui-test-theme night
xcrun simctl io "$UDID" screenshot "$QA_OUT/welcome-dark.png"
test -s "$QA_OUT/welcome-light.png"
test -s "$QA_OUT/welcome-dark.png"
test -s "$QA_OUT/first-launch.mp4"

wait_for_marker() {
  local name="$1" seconds="$2" data
  data="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null || true)"
  for i in $(seq 1 "$seconds"); do
    if [ -n "$data" ] && [ -f "$data/Documents/$name" ]; then
      return 0
    fi
    sleep 1
  done
  echo "$name did not appear within ${seconds}s" >&2
  xcrun simctl io "$UDID" screenshot "$QA_OUT/diagnostics-$name.png" || true
  return 1
}

xcrun simctl ui "$UDID" appearance light
qa_stage=fixture
xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE_ID" --ui-test --ui-test-fixture
wait_for_marker ui-test-login.done 180
sleep 2
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true

# The interaction driver already reseeds each isolated scenario. Give both
# appearance shards the same fixture and actual gallery image; don't run static
# palettes first. The default full path below retains its original ordering.
run_interaction_phase() {
  local interaction_status=0
  check_qa_budget || return $?
  df -h "$QA_OUT" > "$QA_OUT/disk-before.txt" || return $?
  qa_stage=interactions
  touch "$QA_OUT/interactions-started" || return $?
  bash build-system/codemagic-interactions.sh "$UDID" "$BUNDLE_ID" "$QA_OUT" || interaction_status=$?
  df -h "$QA_OUT" > "$QA_OUT/disk-after.txt" || return $?
  echo "$interaction_status" > "$QA_OUT/interaction-status.txt" || return $?
  return "$interaction_status"
}
if [ "$QA_PHASE" = saved-profile ]; then
  export BANANA_QA_SCOPE=saved-profile
  export BANANA_QA_SAVED_PROFILE_LAYOUT=mobile
  echo "saved-profile mobile $DEVICE_TYPE $UDID" >> "$QA_OUT/environment.txt"
  run_interaction_phase
  jq -e 'type == "array" and length == 1 and all(.[]; .passed == true and .failure == null)' "$QA_OUT/interactions/results.json" >/dev/null
  xcrun simctl shutdown "$UDID"
  check_qa_budget
  qa_stage=saved-profile-layout:narrow
  devices="$(echo "$RUNTIMES" | jq -e --arg runtime "$RUNTIME" '.runtimes[] | select(.identifier == $runtime) | .supportedDeviceTypes')"
  model="$(echo "$devices" | jq -er '[.[] | select(.name | test("^iPhone (SE|1[23] mini|1[234]$|16e$|17e$)"))] | sort_by(if .name | contains("SE") then 0 elif .name | contains("mini") then 1 else 2 end) | first | .identifier')"
  export BANANA_QA_SAVED_PROFILE_LAYOUT=narrow
  UDID="$(xcrun simctl create "BananaGram-SavedProfile-Narrow" "$model" "$RUNTIME")"
  echo "saved-profile narrow $model $UDID" >> "$QA_OUT/environment.txt"
  xcrun simctl bootstatus "$UDID" -b
  apply_status_bar
  xcrun simctl install "$UDID" "$APP"
  layout_out="$QA_OUT/layouts/narrow"
  mkdir -p "$layout_out"
  bash build-system/codemagic-interactions.sh "$UDID" "$BUNDLE_ID" "$layout_out"
  jq -e 'type == "array" and length == 1 and all(.[]; .passed == true and .failure == null)' "$layout_out/interactions/results.json" >/dev/null
  xcrun simctl shutdown "$UDID"
  qa_stage=complete
  exit 0
fi
if [ "$QA_PHASE" = round-gallery ]; then
  export BANANA_QA_SCOPE=round-gallery
  export BANANA_QA_ROUND_LAYOUT=mobile
  echo "round-gallery mobile $DEVICE_TYPE $UDID" >> "$QA_OUT/environment.txt"
  run_interaction_phase
  jq -e 'type == "array" and length == 2 and all(.[]; .passed == true and .failure == null)' "$QA_OUT/interactions/results.json" >/dev/null
  xcrun simctl shutdown "$UDID"
  devices="$(echo "$RUNTIMES" | jq -e --arg runtime "$RUNTIME" '.runtimes[] | select(.identifier == $runtime) | .supportedDeviceTypes')"
  for layout in narrow tablet; do
    check_qa_budget
    qa_stage="round-gallery-layout:$layout"
    if [ "$layout" = narrow ]; then
      model="$(echo "$devices" | jq -er '[.[] | select(.name | test("^iPhone (SE|1[23] mini|1[234]$|16e$|17e$)"))] | sort_by(if .name | contains("SE") then 0 elif .name | contains("mini") then 1 else 2 end) | first | .identifier')"
    else
      model="$(echo "$devices" | jq -er '[.[] | select(.productFamily == "iPad" and (.name | startswith("iPad")))] | first | .identifier')"
    fi
    export BANANA_QA_ROUND_LAYOUT="$layout"
    UDID="$(xcrun simctl create "BananaGram-RoundGallery-$layout" "$model" "$RUNTIME")"
    echo "round-gallery $layout $model $UDID" >> "$QA_OUT/environment.txt"
    xcrun simctl bootstatus "$UDID" -b
    apply_status_bar
    xcrun simctl install "$UDID" "$APP"
    layout_out="$QA_OUT/layouts/$layout"
    mkdir -p "$layout_out"
    bash build-system/codemagic-interactions.sh "$UDID" "$BUNDLE_ID" "$layout_out"
    jq -e 'type == "array" and length == 1 and all(.[]; .passed == true and .failure == null)' "$layout_out/interactions/results.json" >/dev/null
    xcrun simctl shutdown "$UDID"
  done
  qa_stage=complete
  exit 0
fi
if [ "$QA_PHASE" = gift ]; then
  export BANANA_QA_SCOPE=gift
  export BANANA_QA_GIFT_LAYOUT=mobile
  echo "gift mobile $DEVICE_TYPE $UDID" >> "$QA_OUT/environment.txt"
  export BANANA_QA_GIFT_LANGUAGE=en
  export BANANA_QA_APPEARANCE=light
  run_interaction_phase
  jq -e 'type == "array" and length == 3 and all(.[]; .passed == true and .failure == null)' "$QA_OUT/interactions/results.json" >/dev/null
  xcrun simctl shutdown "$UDID"
  devices="$(echo "$RUNTIMES" | jq -e --arg runtime "$RUNTIME" '.runtimes[] | select(.identifier == $runtime) | .supportedDeviceTypes')"
  for layout in narrow tablet; do
    check_qa_budget
    qa_stage="gift-layout:$layout"
    if [ "$layout" = narrow ]; then
      model="$(echo "$devices" | jq -er '[.[] | select(.name | test("^iPhone (SE|1[23] mini|1[234]$|16e$|17e$)"))] | sort_by(if .name | contains("SE") then 0 elif .name | contains("mini") then 1 else 2 end) | first | .identifier')"
      export BANANA_QA_APPEARANCE=dark
      export BANANA_QA_GIFT_LANGUAGE=ru
    else
      model="$(echo "$devices" | jq -er '[.[] | select(.productFamily == "iPad" and (.name | startswith("iPad")))] | first | .identifier')"
      export BANANA_QA_APPEARANCE=light
      export BANANA_QA_GIFT_LANGUAGE=en
    fi
    export BANANA_QA_GIFT_LAYOUT="$layout"
    UDID="$(xcrun simctl create "BananaGram-Gift-$layout" "$model" "$RUNTIME")"
    echo "gift $layout $model $UDID" >> "$QA_OUT/environment.txt"
    xcrun simctl bootstatus "$UDID" -b
    apply_status_bar
    xcrun simctl install "$UDID" "$APP"
    layout_out="$QA_OUT/layouts/$layout"
    mkdir -p "$layout_out"
    cp "$QA_OUT/welcome-light.png" "$layout_out/welcome-light.png"
    bash build-system/codemagic-interactions.sh "$UDID" "$BUNDLE_ID" "$layout_out"
    jq -e 'type == "array" and length == 3 and all(.[]; .passed == true and .failure == null)' "$layout_out/interactions/results.json" >/dev/null
    xcrun simctl shutdown "$UDID"
  done
  qa_stage=complete
  exit 0
fi
if [ "$QA_PHASE" = archive-containment ]; then
  echo "archive-containment mobile $DEVICE_TYPE $UDID" >> "$QA_OUT/environment.txt"
  export BANANA_QA_SCOPE=archive-containment
  export BANANA_QA_APPEARANCE=both
  run_interaction_phase
  jq -e 'type == "array" and length == 4 and all(.[]; .passed == true and .failure == null)' "$QA_OUT/interactions/results.json" >/dev/null
  xcrun simctl shutdown "$UDID"
  check_qa_budget
  qa_stage=archive-containment-tablet
  devices="$(echo "$RUNTIMES" | jq -e --arg runtime "$RUNTIME" '.runtimes[] | select(.identifier == $runtime) | .supportedDeviceTypes')"
  model="$(echo "$devices" | jq -er '[.[] | select(.productFamily == "iPad" and (.name | startswith("iPad")))] | first | .identifier')"
  UDID="$(xcrun simctl create "BananaGram-ArchiveContainment-Tablet" "$model" "$RUNTIME")"
  echo "archive-containment tablet $model $UDID" >> "$QA_OUT/environment.txt"
  export BANANA_QA_SCOPE=archive-containment-tablet
  export BANANA_QA_APPEARANCE=light
  xcrun simctl bootstatus "$UDID" -b
  apply_status_bar
  xcrun simctl install "$UDID" "$APP"
  layout_out="$QA_OUT/layouts/tablet"
  mkdir -p "$layout_out"
  cp "$QA_OUT/welcome-light.png" "$layout_out/welcome-light.png"
  bash build-system/codemagic-interactions.sh "$UDID" "$BUNDLE_ID" "$layout_out"
  jq -e 'type == "array" and length == 1 and all(.[]; .passed == true and .failure == null)' "$layout_out/interactions/results.json" >/dev/null
  xcrun simctl shutdown "$UDID"
  # Additive: never replace the four phone and one tablet containment cases.
  for scope in archive-settings-lock archive-settings-legacy-lock; do
    layout_name=archive-settings
    if [ "$scope" = archive-settings-legacy-lock ]; then layout_name=archive-settings-legacy; fi
    check_qa_budget
    qa_stage="$scope"
    (
      set -euo pipefail
      local_udid="$(xcrun simctl create "BananaGram-$scope" "$DEVICE_TYPE" "$RUNTIME")"
      [[ "$local_udid" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]
      # Only the isolated device created by this subshell may be destroyed.
      trap 'xcrun simctl shutdown "$local_udid" >/dev/null 2>&1 || true; xcrun simctl delete "$local_udid"' EXIT
      UDID="$local_udid"
      echo "$scope mobile $DEVICE_TYPE $UDID" >> "$QA_OUT/environment.txt"
      xcrun simctl bootstatus "$UDID" -b
      apply_status_bar
      xcrun simctl install "$UDID" "$APP"
      layout_out="$QA_OUT/layouts/$layout_name"
      mkdir -p "$layout_out"
      cp "$QA_OUT/welcome-light.png" "$layout_out/welcome-light.png"
      BANANA_QA_SCOPE="$scope" BANANA_QA_APPEARANCE=both \
        bash build-system/codemagic-interactions.sh "$UDID" "$BUNDLE_ID" "$layout_out"
      jq -e --arg dark "dark-${scope}-regression" --arg light "light-${scope}-regression" 'type == "array" and length == 2 and (map(.scenario) | sort) == [$dark,$light] and all(.[]; .passed == true and .failure == null)' "$layout_out/interactions/results.json" >/dev/null
    )
  done
  qa_stage=complete
  exit 0
fi
if [ "$QA_PHASE" = signature ]; then
  xcrun simctl ui "$UDID" content_size large
  xcrun simctl ui "$UDID" increase_contrast disabled
  export BANANA_QA_SCOPE=signature
  export BANANA_QA_APPEARANCE=both
  run_interaction_phase
  jq -e 'type == "array" and length == 8 and all(.[]; .passed == true and .failure == null)' "$QA_OUT/interactions/results.json" >/dev/null
  xcrun simctl shutdown "$UDID"
  devices="$(echo "$RUNTIMES" | jq -e --arg runtime "$RUNTIME" '.runtimes[] | select(.identifier == $runtime) | .supportedDeviceTypes')"
  for layout in narrow tablet; do
    check_qa_budget
    qa_stage="signature-layout:$layout"
    if [ "$layout" = narrow ]; then
      model="$(echo "$devices" | jq -er '[.[] | select(.name | test("^iPhone (SE|1[23] mini|1[234]$|16e$|17e$)"))] | sort_by(if .name | contains("SE") then 0 elif .name | contains("mini") then 1 else 2 end) | first | .identifier')"
      export BANANA_QA_APPEARANCE=light
    else
      model="$(echo "$devices" | jq -er '[.[] | select(.productFamily == "iPad" and (.name | startswith("iPad")))] | first | .identifier')"
      export BANANA_QA_APPEARANCE=dark
    fi
    export BANANA_QA_SCOPE=signature-layout
    export BANANA_QA_SIGNATURE_LAYOUT="$layout"
    UDID="$(xcrun simctl create "BananaGram-Signature-$layout" "$model" "$RUNTIME")"
    echo "signature $layout $model $UDID" >> "$QA_OUT/environment.txt"
    echo "signature-settings $layout $RUNTIME $model $UDID" >> "$QA_OUT/environment.txt"
    xcrun simctl bootstatus "$UDID" -b
    apply_status_bar
    xcrun simctl install "$UDID" "$APP"
    layout_out="$QA_OUT/layouts/$layout"
    mkdir -p "$layout_out"
    cp "$QA_OUT/welcome-light.png" "$layout_out/welcome-light.png"
    bash build-system/codemagic-interactions.sh "$UDID" "$BUNDLE_ID" "$layout_out"
    jq -e 'type == "array" and length == 1 and all(.[]; .passed == true and .failure == null)' "$layout_out/interactions/results.json" >/dev/null
    xcrun simctl shutdown "$UDID"
  done
  qa_stage=complete
  exit 0
fi
if [ "$QA_PHASE" = light ] || [ "$QA_PHASE" = dark ]; then
  xcrun simctl ui "$UDID" content_size large
  xcrun simctl ui "$UDID" increase_contrast disabled
  export BANANA_QA_APPEARANCE="$QA_PHASE"
  run_interaction_phase
  if [ "$QA_PHASE" = light ]; then expected=46; else expected=45; fi
  jq -e --argjson expected "$expected" 'type == "array" and length == $expected and all(.[]; .passed == true and .failure == null)' "$QA_OUT/interactions/results.json" >/dev/null
  qa_stage=complete
  exit 0
fi

# The same route can appear in both the priority and palette passes.
# Reuse only evidence produced during this run.
: > "$QA_OUT/captures.txt"
mkdir -p "$QA_OUT/traits"
# Only the first narrow Chats still can be obscured by the transient OS
# Apple Intelligence banner. Never change simulator notification/preferences.
guard_narrow_chats_capture() {
  local image="$1" proof="$QA_OUT/traits/narrow-chats-capture-guard.json" attempt=1 rc=0
  local ocr="$QA_OUT/traits/narrow-chats-ocr.json"
  mkdir -p "$QA_OUT/diagnostics"
  while [ "$attempt" -le 3 ]; do
    check_qa_budget || return $?
    if xcrun swift build-system/recognize-top-screenshot.swift "$image" > "$ocr" 2> "$QA_OUT/diagnostics/narrow-chats-ocr-$attempt.log"; then
      rc=0
      python3 Tests/IndependentRelease/static_capture_guard.py "$image" --attempt "$attempt" --ocr "$ocr" > "$proof" || rc=$?
      if [ "$rc" -eq 1 ]; then return "$rc"; fi
      if jq -e '.status == "verified_clean"' "$proof" >/dev/null; then return 0; fi
      if [ "$attempt" -eq 3 ]; then
        # A positively detected banner cannot pass. An inconclusive OCR has
        # an explicit marker and remains subject to independent visual review.
        [ "$rc" -ne 2 ] || return 1
        return 0
      fi
      cp "$image" "$QA_OUT/diagnostics/narrow-chats-attempt-$attempt.png" || return $?
      cp "$proof" "$QA_OUT/diagnostics/narrow-chats-attempt-$attempt.json" || return $?
      sleep 4
    else
      # Native Vision availability is not guaranteed. One bounded wait,
      # preserve the initial image, and mark the final screenshot unverified
      # by OCR rather than failing unrelated native captures.
      cp "$image" "$QA_OUT/diagnostics/narrow-chats-ocr-unavailable-$attempt.png" || return $?
      if [ "$attempt" -lt 3 ]; then
        attempt=$((attempt+1))
        sleep 8
        xcrun simctl io "$UDID" screenshot "$image" || return $?
      fi
      python3 Tests/IndependentRelease/static_capture_guard.py "$image" --attempt "$attempt" > "$proof" || return $?
      return 0
    fi
    attempt=$((attempt+1))
    xcrun simctl io "$UDID" screenshot "$image" || return $?
  done
  return 1
}
capture_once() {
  local name="$1"
  shift
  local appearance="$1" theme="$2" target="$3" language="${4:-}" video="${5:-}"
  qa_stage="capture:$appearance:$target"
  local recording marker settle=5 ready=false
  # The fixture stays installed until interaction testing. Poll its marker
  # rather than locating the same container on every launch.
  if [ -z "$video" ]; then
    case "$target" in
      chats|settings|accounts|recordings|local-news|bookmarks|archive-settings|banana-security|extras|extras:*) settle=2 ;;
      chats-folders|chat:user:1001|chat:user:1002|chat:channel:2001) settle=3 ;;
    esac
  fi
  # The roundtrip starts its animated pop at 4.5 s, after chat creation.
  # Capture the settled list as well as the animation on slower hosts.
  case "$target" in *:roundtrip|*:reply-roundtrip) settle=8 ;; esac
  marker="$capture_documents/ui-test-screen.started"
  rm -f "$marker" "$capture_documents/ui-test-traits.json" || return $?
  if [ -n "$video" ]; then
    local recording_path="$QA_OUT/navigation/$appearance-$name.mp4"
    xcrun simctl io "$UDID" recordVideo --codec h264 --force "$recording_path" \
      > "$recording_path.log" 2>&1 &
    recording=$!
    active_recorder="$recording"
    for _ in $(seq 1 50); do
      if grep -q 'Recording started' "$recording_path.log"; then break; fi
      sleep 0.1
    done
    grep -q 'Recording started' "$recording_path.log" || return $?
  fi
  local args=(--ui-test --ui-test-keep-data --ui-test-theme "$theme" --ui-test-screen "$target")
  local requested_profile="" profile_marker="$capture_documents/ui-test-profile-route.json"
  if [ -n "$language" ]; then args+=(--ui-test-language "$language"); fi
  # Exercise both layouts even though a clean install now defaults to v2.
  if [[ "$appearance" == saved-profile-* ]]; then
    args+=(--ui-test-profile-v2)
    requested_profile=v2
  elif [[ "$target" == chat:user:1001:profile && ( "$appearance" == light || "$appearance" == dark ) ]]; then
    args+=(--ui-test-profile-legacy)
    requested_profile=legacy
  fi
  if [ -n "$requested_profile" ]; then rm -f "$profile_marker" || return $?; fi
  if [ "$appearance" = landscape ]; then args+=(--ui-test-landscape); fi
  xcrun simctl launch "$UDID" "$BUNDLE_ID" "${args[@]}" >/dev/null || return $?
  for _ in $(seq 1 250); do
    if [ -f "$marker" ] && [ "$(cat "$marker")" = "$target" ]; then
      ready=true
      break
    fi
    sleep 0.2
  done
  if [ "$ready" != true ]; then
    echo "Telegram did not open $appearance-$name" >&2
    xcrun simctl io "$UDID" screenshot "$QA_OUT/waiting-$appearance-$name.png" || true
    return 1
  fi
  local traits="$QA_OUT/traits/$appearance-$name.json"
  cp "$capture_documents/ui-test-traits.json" "$traits" || return $?
  jq -e --arg target "$target" --arg appearance "$appearance" '
    .screen == $target and .width > 0 and .height > 0
    and (.largestText == ($appearance | startswith("xl-")))
    and (.highContrast == ($appearance | test("^(xl-)?contrast-")))
    and (if $appearance == "landscape" then .width > .height
         elif $appearance == "narrow" then .width <= 390 and (.tablet | not)
         elif $appearance == "tablet" then .tablet else true end)
  ' "$traits" >/dev/null || { echo "Unexpected simulator traits for $appearance-$name" >&2; return 1; }
  sleep "$settle"
  if [ -n "$requested_profile" ]; then
    for _ in $(seq 1 60); do
      [ -f "$profile_marker" ] && break
      sleep .25
    done
    local controller=ProfileScreen
    if [ "$requested_profile" = legacy ]; then controller=PeerInfoScreenImpl; fi
    jq -e --arg requested "$requested_profile" --arg controller "$controller" --arg target "$target" '
      .requested == $requested and .controller == $controller and .screen == $target
      and .viewAttached == true and .expandedRequested == false
    ' "$profile_marker" >/dev/null || { echo "Wrong actual visible profile controller for $appearance-$name" >&2; return 1; }
    cp "$profile_marker" "$QA_OUT/traits/$appearance-$name-route.json" || return $?
  fi
  local capture_path="$QA_OUT/screens/$appearance-$name.png"
  xcrun simctl io "$UDID" screenshot "$capture_path" || return $?
  if [ "$appearance" = narrow ] && [ "$target" = chats ]; then
    guard_narrow_chats_capture "$capture_path" || return $?
  fi
  if [ -n "$video" ]; then
    kill -INT "$recording" || return $?
    wait "$recording" || true
    active_recorder=""
    test -s "$recording_path" || return $?
  fi
  if ! xcrun simctl terminate "$UDID" "$BUNDLE_ID"; then
    echo "Telegram exited before the $appearance-$name capture finished" >&2
    return 1
  fi
}

capture() {
  check_qa_budget
  local appearance="$1" theme="$2" target="$3" name status state system
  name="$(echo "$target" | sed -E 's#^url:##; s#^tg://##; s#[^A-Za-z0-9]+#-#g; s#-+$##')"
  if grep -Fxq "$appearance-$name" "$QA_OUT/captures.txt"; then return 0; fi
  echo "$appearance-$name" >> "$QA_OUT/captures.txt"
  if capture_once "$name" "$@"; then
    return 0
  else
    status=$?
  fi
  # A failed assertion, lost app process or recording on a live device is a real failure.
  state="$(xcrun simctl list devices -j | jq -r --arg udid "$UDID" '.devices[][] | select(.udid == $udid) | .state')" || return "$status"
  case "$state" in
    Shutdown|"Shutting Down") ;;
    *) return "$status" ;;
  esac
  echo "$appearance-$name: simulator $state (exit $status), restarting this capture once" | tee -a "$QA_OUT/interruptions.log"
  if [ -n "$active_recorder" ]; then
    kill -INT "$active_recorder" 2>/dev/null || true
    wait "$active_recorder" || true
    active_recorder=""
  fi
  local file
  for file in "$QA_OUT/screens/$appearance-$name.png" "$QA_OUT/navigation/$appearance-$name.mp4" "$QA_OUT/navigation/$appearance-$name.mp4.log"; do
    if [ -e "$file" ]; then mv "$file" "$file.interrupted"; fi
  done
  if [ "$state" = "Shutting Down" ]; then
    for _ in $(seq 1 30); do
      sleep 1
      state="$(xcrun simctl list devices -j | jq -r --arg udid "$UDID" '.devices[][] | select(.udid == $udid) | .state')"
      if [ "$state" != "Shutting Down" ]; then break; fi
    done
  fi
  xcrun simctl bootstatus "$UDID" -b
  apply_status_bar
  case "$theme" in
    day|dayModern|neutral|cream|snow|customLight) system=light ;;
    *) system=dark ;;
  esac
  xcrun simctl ui "$UDID" appearance "$system"
  capture_documents="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)/Documents"
  test -d "$capture_documents"
  capture_once "$name" "$@"
}

capture_documents="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)/Documents"
test -d "$capture_documents"
# Run on fresh devices after the touch suite so rotation cannot affect keyboard tests.
capture_device_layouts() {
  local layout model target devices
  devices="$(echo "$RUNTIMES" | jq -e --arg runtime "$RUNTIME" '.runtimes[] | select(.identifier == $runtime) | .supportedDeviceTypes')"
  xcrun simctl shutdown "$UDID"
  for layout in narrow tablet; do
    check_qa_budget
    qa_stage="boot-$layout"
    if [ "$layout" = narrow ]; then
      model="$(echo "$devices" | jq -er '[.[] | select(.name | test("^iPhone (SE|1[23] mini|1[234]$|16e$|17e$)"))] | sort_by(if .name | contains("SE") then 0 elif .name | contains("mini") then 1 else 2 end) | first | .identifier')"
    else
      model="$(echo "$devices" | jq -er '[.[] | select(.productFamily == "iPad" and (.name | startswith("iPad")))] | first | .identifier')"
    fi
    UDID="$(xcrun simctl create "BananaGram-CM-$layout" "$model" "$RUNTIME")"
    echo "$layout $model $UDID" >> "$QA_OUT/environment.txt"
    xcrun simctl bootstatus "$UDID" -b
    apply_status_bar
    xcrun simctl ui "$UDID" appearance light
    xcrun simctl install "$UDID" "$APP"
    capture_documents="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)/Documents"
    xcrun simctl launch "$UDID" "$BUNDLE_ID" --ui-test --ui-test-fixture
    wait_for_marker ui-test-login.done 180
    sleep 2
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
    for target in chats search settings extras:media local-news chat:user:1002:reply chat:user:1001:profile; do
      capture "$layout" day "$target" ru
    done
    if [ "$layout" = narrow ]; then
      capture landscape day chats ru
      capture landscape day chat:user:1002:reply ru
    fi
    xcrun simctl shutdown "$UDID"
  done
}

capture_started=$SECONDS
PRIORITY=(
  chats recordings local-news bookmarks saved saved-chats
  chat:user:1001 chat:user:1002 chat:channel:2001
  settings extras extras:appearance extras:messages extras:sending
  extras:privacy extras:ninja extras:ghost banana-security archive-settings accounts
  extras:tabBar extras:tabSearch extras:actions extras:messagesMore extras:voice
  extras:media extras:profile extras:profileMore extras:network chat:user:1001:file-actions
)

for appearance in light dark; do
  theme=day
  if [ "$appearance" = dark ]; then theme=night; fi
  xcrun simctl ui "$UDID" appearance "$appearance"
  for target in chats-sync chat:user:1001:roundtrip chat:user:1002:keyboard chat:user:1002:reply \
      saved-chats:roundtrip search chat:user:1001:profile extras:appearance; do
    capture "$appearance" "$theme" "$target" "" video
  done
  # The fixture has a forwarded Saved Messages link from user 1001.
  capture "saved-profile-$appearance" "$theme" chat:user:1001:profile ru video
done

xcrun simctl ui "$UDID" appearance light
for target in "${PRIORITY[@]}"; do capture light day "$target"; done
xcrun simctl ui "$UDID" appearance dark
for target in chats saved saved-chats chat:user:1001 settings extras banana-security chat:user:1001:file-actions; do
  capture dark night "$target"
done
# Check longer captions before chats-folders mutates the shared fixture.
for target in search chats settings extras:tabSearch chat:user:1002:reply; do
  capture dark-ru night "$target" ru
done
xcrun simctl ui "$UDID" appearance light
for target in search chats settings extras:tabSearch extras:ghost extras:chatList extras:profile local-news chat:user:1002:reply; do
  capture ru day "$target" ru
done
xcrun simctl ui "$UDID" content_size accessibility-extra-extra-extra-large
for target in chats settings extras:appearance chat:user:1002:reply search customization; do
  capture xl-ru day "$target" ru
done
xcrun simctl ui "$UDID" increase_contrast enabled
xcrun simctl ui "$UDID" appearance dark
for target in chats-sync search chat:user:1001:profile chat:user:1002:reply extras:chatList; do
  capture xl-contrast-dark-ru night "$target" ru
done
xcrun simctl ui "$UDID" appearance light
xcrun simctl ui "$UDID" content_size large
for target in chats search chat:user:1001; do capture contrast-ru day "$target" ru; done
xcrun simctl ui "$UDID" increase_contrast disabled

# Match the system appearance to each built-in palette, including native controls.
capture_palette() {
  local theme="$1" appearance system target
  shift
  appearance="$theme"
  case "$theme" in
    day) appearance=light ;;
    night) appearance=dark ;;
  esac
  case "$theme" in
    day|dayModern|neutral|cream|snow|customLight) system=light ;;
    *) system=dark ;;
  esac
  xcrun simctl ui "$UDID" appearance "$system"
  for target in "$@"; do capture "$appearance" "$theme" "$target"; done
}
# Compare custom overrides with their built-in bases before the folders pass restores them.
for pass in default folders; do
  if [ "$pass" = folders ]; then
    for palette in customLight customDark; do
      capture_palette "$palette" extras:chatList chat:user:1001:profile chat:user:1002:reply customization
      # The picker must open with the same saved palette as the conversation.
      jq -e -s '.[0].renderedThemeIndex == .[1].renderedThemeIndex and
        .[0].outgoingFill == .[1].outgoingFill and (.[0].outgoingFill | length) > 0 and
        .[0].listAccent == .[1].listAccent' \
        "$QA_OUT/traits/$palette-customization.json" "$QA_OUT/traits/$palette-chat-user-1002-reply.json" >/dev/null
      base=dayModern
      if [ "$palette" = customDark ]; then base=nightAccent; fi
      jq -e -s '.[0].outgoingFill != .[1].outgoingFill or .[0].listAccent != .[1].listAccent' \
        "$QA_OUT/traits/$palette-extras-chatList.json" "$QA_OUT/traits/$base-extras-chatList.json" >/dev/null
    done
  fi
  for theme in day dayModern neutral cream snow night nightAccent neutralNight graphite halloween; do
    if [ "$pass" = folders ]; then
      capture_palette "$theme" chats-folders
    else
      capture_palette "$theme" chats settings extras:appearance extras:chatList chat:user:1001:profile chat:user:1002:reply
      capture "$theme-ru" "$theme" customization ru
    fi
  done
done

echo "Screen capture took $((SECONDS - capture_started)) s"
verify_screens() {
  qa_stage=verify-screens
  while IFS= read -r name; do
    if [ ! -s "$QA_OUT/screens/$name.png" ] || [ ! "$QA_OUT/screens/$name.png" -nt "$QA_OUT/qa-started" ]; then
      echo "Missing screenshot: $name" >&2
      exit 1
    fi
  done < "$QA_OUT/captures.txt"
  wc -l < "$QA_OUT/captures.txt" | tee "$QA_OUT/screen-count.txt"
}
verify_screens

# Static shard completes all layouts even when an independent UI shard fails.
if [ "$QA_PHASE" = static ]; then
  capture_device_layouts
  verify_screens
  qa_stage=complete
  exit 0
fi

# Preserve the original full workflow, including its failure exit status.
interaction_status=0
run_interaction_phase || interaction_status=$?
if [ "$interaction_status" -eq 0 ]; then
  jq -e 'type == "array" and length > 0 and all(.[]; .passed == true)' "$QA_OUT/interactions/results.json" >/dev/null
  capture_device_layouts
  verify_screens
  qa_stage=complete
fi
exit "$interaction_status"
