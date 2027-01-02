#!/bin/bash
# Fail early before the app compile if real simulator Settings interaction fails.
# The final Signature workflow still builds/runs its full original native matrix.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out="${1:?Missing Settings preflight output}"
commit="${2:?Missing exact source commit}"
build="${BANANA_NATIVE_BUILD_ID:-${CM_BUILD_ID:?Missing native build ID}}"
mkdir -p "$out"
test "$(git rev-parse HEAD)" = "$commit"
printf '%s\n' "$commit" > "$out/source-commit.txt"
axe_dir="$(mktemp -d)"
owned_udid=""
cleanup() {
  local status=$?
  trap - EXIT
  if [ -n "$owned_udid" ]; then
    xcrun simctl shutdown "$owned_udid" || true
    xcrun simctl delete "$owned_udid" || status=1
  fi
  rm -rf -- "$axe_dir"
  exit "$status"
}
trap cleanup EXIT
archive=AXe-macOS-v2.2.0-universal.tar.gz
curl -fsSL --retry 4 --retry-all-errors "https://github.com/cameroncooke/AXe/releases/download/v2.2.0/$archive" -o "$axe_dir/$archive"
(
  cd "$axe_dir"
  echo "456772eeec29cc3a4bcdf7f8fa46dfea39aa5e21350feea027e7e7c2f1c76922  $archive" | shasum -a 256 -c -
  tar -xzf "$archive"
)
shasum -a 256 "$axe_dir/$archive" | awk '{print $1}' > "$out/axe-archive.sha256"
runtimes="$(xcrun simctl list runtimes -j)"
# Match the original Signature workflow's exact runtime and model selection.
runtime="$(echo "$runtimes" | jq -er '
  [.runtimes[] | select(.isAvailable and (.name | startswith("iOS")))
   | {runtime: .identifier, version: .version,
      devices: [.supportedDeviceTypes[]? | select(.productFamily == "iPhone" and (.name | test("^iPhone [0-9]+( Pro)?$")))]}
   | select(.devices | length > 0)]
  | sort_by(.version | split(".") | map(tonumber))
  | last | .runtime')"
devices="$(echo "$runtimes" | jq -e --arg runtime "$runtime" '.runtimes[] | select(.identifier == $runtime) | .supportedDeviceTypes')"
for layout in narrow tablet; do
  if [ -n "${BANANA_QA_DEADLINE_EPOCH:-}" ] && [ "$(date +%s)" -ge "$BANANA_QA_DEADLINE_EPOCH" ]; then
    echo "QA shard deadline reached during Settings preflight" >&2
    exit 1
  fi
  if [ "$layout" = narrow ]; then
    model="$(echo "$devices" | jq -er '[.[] | select(.name | test("^iPhone (SE|1[23] mini|1[234]$|16e$|17e$)"))] | sort_by(if .name | contains("SE") then 0 elif .name | contains("mini") then 1 else 2 end) | first | .identifier')"
    appearance=light
  else
    model="$(echo "$devices" | jq -er '[.[] | select(.productFamily == "iPad" and (.name | startswith("iPad")))] | first | .identifier')"
    appearance=dark
  fi
  owned_udid="$(xcrun simctl create "BananaGram-Settings-Preflight-$layout" "$model" "$runtime")"
  xcrun simctl bootstatus "$owned_udid" -b
  mkdir -p "$out/$layout"
  xcrun simctl list devices -j | jq -e --arg r "$runtime" --arg id "$owned_udid" --arg model "$model" '
    [.devices[$r][] | select(.udid==$id and .deviceTypeIdentifier==$model and .state=="Booted")]
    | if length==1 then {runtime:$r,device:.[0]} else error("Missing exact booted owned preflight device") end
  ' > "$out/$layout/device.json"
  BANANA_QA_CREATED_UDID="$owned_udid" python3 -u tools/signature_settings_preflight.py \
    --udid "$owned_udid" --axe "$axe_dir/axe" --output "$out/$layout" --layout "$layout" \
    --model "$model" --runtime "$runtime" --commit "$commit" --build-id "$build" --appearance "$appearance"
  xcrun simctl shutdown "$owned_udid"
  xcrun simctl delete "$owned_udid"
  xcrun simctl list devices -j | jq -e --arg id "$owned_udid" '
    if ([.devices[][] | select(.udid==$id)] | length)==0 then {udid:$id,absent:true}
    else error("Owned preflight device still exists") end
  ' > "$out/$layout/cleanup.json"
  owned_udid=""
done
