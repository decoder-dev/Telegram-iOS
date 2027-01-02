#!/bin/bash
set -euo pipefail
UDID="${1:?Missing disposable simulator}"
BUNDLE_ID="${2:?Missing app identifier}"
QA_OUT="${3:?Missing output directory}"
AXE_DIR="$(mktemp -d)"
AXE_ARCHIVE=AXe-macOS-v2.2.0-universal.tar.gz
curl -fsSL --retry 4 --retry-all-errors "https://github.com/cameroncooke/AXe/releases/download/v2.2.0/$AXE_ARCHIVE" -o "$AXE_DIR/$AXE_ARCHIVE"
(
  cd "$AXE_DIR"
  echo "456772eeec29cc3a4bcdf7f8fa46dfea39aa5e21350feea027e7e7c2f1c76922  $AXE_ARCHIVE" | shasum -a 256 -c
  tar -xzf "$AXE_ARCHIVE"
)
# Round QA owns its exact app-only photo grant after its keychain reset.
if [ "${BANANA_QA_SCOPE:-release}" != round-gallery ]; then
  xcrun simctl privacy "$UDID" grant photos "$BUNDLE_ID"
  xcrun simctl privacy "$UDID" grant contacts "$BUNDLE_ID"
fi
if [ "${BANANA_QA_SCOPE:-release}" = saved-profile ]; then
  printf '%s\n' '--saved-profile' > "$QA_OUT/interaction-scope.txt"
  BANANA_QA_CREATED_UDID="$UDID" python3 tools/saved_profile_scroll_qa.py \
    --udid "$UDID" --bundle-id "$BUNDLE_ID" --axe "$AXE_DIR/axe" \
    --layout "${BANANA_QA_SAVED_PROFILE_LAYOUT:?Missing saved profile device class}" --output "$QA_OUT/interactions" 2>&1 | tee "$QA_OUT/interactions.log"
  exit 0
fi
if [ "${BANANA_QA_SCOPE:-release}" = round-gallery ]; then
  # Only the exact generated 4-second synthetic video, not the usual welcome PNG.
  echo "4ea36ac8b4239b0542453cc23dad422dd0178cfe5c259a1c263b7a17fcfe5399  Tests/Camera/round-gallery-source.mp4" | shasum -a 256 -c -
  xcrun simctl addmedia "$UDID" Tests/Camera/round-gallery-source.mp4
  printf '%s\n' '--round-gallery' > "$QA_OUT/interaction-scope.txt"
  BANANA_QA_CREATED_UDID="$UDID" python3 tools/signature_round_gallery_qa.py \
    --udid "$UDID" --bundle-id "$BUNDLE_ID" --axe "$AXE_DIR/axe" \
    --layout "${BANANA_QA_ROUND_LAYOUT:?Missing round gallery device class}" --output "$QA_OUT/interactions" 2>&1 | tee "$QA_OUT/interactions.log"
  exit 0
fi
xcrun simctl addmedia "$UDID" "$QA_OUT/welcome-light.png"
case "${BANANA_QA_SCOPE:-release}" in
  release) scope_args=(--skip-round-video) ;;
  gift) scope_args=(--gift) ;;
  signature) scope_args=(--signature) ;;
  archive-containment) scope_args=(--archive-containment) ;;
  archive-settings-legacy-lock) scope_args=(--archive-settings-legacy-lock) ;;
  archive-settings-lock) scope_args=(--archive-settings-lock) ;;
  archive-containment-tablet) scope_args=(--archive-containment-tablet) ;;
  signature-layout) scope_args=(--signature-layout) ;;
  round-video) scope_args=(--scenarios round_video_playback) ;;
  *) echo "Unknown QA scope" >&2; exit 2 ;;
esac
appearance="${BANANA_QA_APPEARANCE:-both}"
case "$appearance" in both|light|dark) ;; *) echo "Invalid QA appearance" >&2; exit 2 ;; esac
printf '%s\n' "${scope_args[*]}" > "$QA_OUT/interaction-scope.txt"
BANANA_QA_CREATED_UDID="$UDID" python3 tools/simulator_interactions.py \
  --udid "$UDID" --bundle-id "$BUNDLE_ID" --axe "$AXE_DIR/axe" \
  --output "$QA_OUT/interactions" --appearance "$appearance" "${scope_args[@]}" 2>&1 | tee "$QA_OUT/interactions.log"
