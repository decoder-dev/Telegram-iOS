#!/bin/bash
# Independent prerequisites for the device and simulator builds.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

prepare_metal() {
  if ! xcrun --no-cache metal -v >/dev/null 2>&1; then
    xcodebuild -downloadComponent MetalToolchain || true
    for delay in 0 2 5 10 20; do
      sleep "$delay"
      xcrun --kill-cache
      if xcrun --no-cache metal -v; then return 0; fi
    done
  fi
  xcrun --find metal
  xcrun metal -v
}

prepare_submodules() {
  git config --file=.gitmodules submodule.submodules/rlottie/rlottie.url \
    https://github.com/TelegramMessenger/rlottie.git
  git config --file=.gitmodules submodule.submodules/TgVoipWebrtc/tgcalls.url \
    https://github.com/TelegramMessenger/tgcalls.git
  git submodule sync --recursive
  # Large submodules can be unpacked in parallel, but avoid 8 x CPU workers.
  git -c checkout.workers=2 submodule update --init --recursive --depth 1 --jobs 8
  python3 Tests/Upstream13/webrtc_compat.py
  (
    cd submodules/TgVoipWebrtc/tgcalls
    git apply --check ../patches/m159-managed-media.patch
    git apply ../patches/m159-managed-media.patch
    python3 ../../../Tests/Upstream13/m159_media.py .
  )
}

prepare_xray() {
  local dest=third-party/libxray/LibXray.xcframework
  if [ -f "$dest/Info.plist" ] && [ -d "$dest/ios-arm64" ] && \
     { [ -d "$dest/ios-arm64-simulator" ] || [ -d "$dest/ios-arm64_x86_64-simulator" ]; }; then
    return 0
  fi

  local tmp archive framework slice
  tmp="$(mktemp -d)"
  archive="$tmp/libxray-apple-cgo.zip"
  curl -fsSL --retry 3 --retry-delay 10 --retry-all-errors -o "$archive" \
    "https://github.com/XTLS/libxray/releases/download/v26.9.9/libxray-apple-cgo.zip" || \
    curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors -H "Accept: application/octet-stream" \
      -o "$archive" "https://api.github.com/repos/XTLS/libxray/releases/assets/552003020"
  echo "84a11f0923efb65be7631b3c4cac75bd4351fc13b9cc2394def6af5c1696e9fa  $archive" | shasum -a 256 -c -
  unzip -q "$archive" -d "$tmp/extracted"
  framework="$(find "$tmp/extracted" -name 'LibXray.xcframework' -type d -print -quit)"
  test -n "$framework"
  mkdir -p "$dest"
  cp "$framework/Info.plist" "$dest/"
  for slice in ios-arm64 ios-arm64-simulator ios-arm64_x86_64-simulator; do
    if [ -d "$framework/$slice" ]; then
      cp -R "$framework/$slice" "$dest/"
    fi
  done
  test -d "$dest/ios-arm64"
  test -d "$dest/ios-arm64-simulator" || test -d "$dest/ios-arm64_x86_64-simulator"
}

# Keep failures visible. A failed prerequisite must never start Bazel.
xcodebuild -version
df -h /
prepare_metal &
metal=$!
prepare_xray &
xray=$!
prepare_submodules &
modules=$!
status=0
wait "$metal" || { echo "Metal setup failed" >&2; status=1; }
wait "$xray" || { echo "LibXray setup failed" >&2; status=1; }
wait "$modules" || { echo "Submodule preparation failed" >&2; status=1; }
echo "Codemagic preparation took $SECONDS s"
exit "$status"
