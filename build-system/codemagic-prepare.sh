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

xray_ready() {
  local dest="$1"
  [ -f "$dest/Info.plist" ] && [ -d "$dest/ios-arm64" ] && \
    { [ -d "$dest/ios-arm64-simulator" ] || [ -d "$dest/ios-arm64_x86_64-simulator" ]; }
}

restore_xray_cache() {
  local dest=third-party/libxray/LibXray.xcframework
  local cache="${LIBXRAY_CACHE:-}"
  [ -n "$cache" ] || return 0
  if xray_ready "$dest"; then
    return 0
  fi
  if xray_ready "$cache/LibXray.xcframework"; then
    mkdir -p third-party/libxray
    rm -rf "$dest"
    cp -R "$cache/LibXray.xcframework" "$dest"
  fi
}

save_xray_cache() {
  local dest=third-party/libxray/LibXray.xcframework
  local cache="${LIBXRAY_CACHE:-}"
  [ -n "$cache" ] || return 0
  xray_ready "$dest" || return 0
  mkdir -p "$cache"
  rm -rf "$cache/LibXray.xcframework"
  cp -R "$dest" "$cache/LibXray.xcframework"
}

prepare_xray() {
  local dest=third-party/libxray/LibXray.xcframework
  if [ "${BANANA_STRICT_GITHUB_CACHE:-}" != 1 ]; then
    restore_xray_cache
    if xray_ready "$dest"; then
      save_xray_cache
      return 0
    fi
  fi

  local tmp archive framework slice cached=""
  tmp="$(mktemp -d)"
  archive="$tmp/libxray-apple-cgo.zip"
  if [ "${BANANA_STRICT_GITHUB_CACHE:-}" = 1 ]; then
    test "${GITHUB_ACTIONS:-}" = true
    test "${RUNNER_ENVIRONMENT:-}" = github-hosted
    cached="$HOME/banana-libxray-verified/libxray-v26.9.9-apple-cgo.zip"
    mkdir -p "$(dirname "$cached")"
    if [ -f "$cached" ] && [ ! -L "$cached" ] && echo "84a11f0923efb65be7631b3c4cac75bd4351fc13b9cc2394def6af5c1696e9fa  $cached" | shasum -a 256 -c -; then
      cp "$cached" "$archive"
    fi
  fi
  if [ ! -f "$archive" ]; then
    curl -fsSL --retry 3 --retry-delay 10 --retry-all-errors -o "$archive" \
      "https://github.com/XTLS/libxray/releases/download/v26.9.9/libxray-apple-cgo.zip" || \
      curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors -H "Accept: application/octet-stream" \
        -o "$archive" "https://api.github.com/repos/XTLS/libxray/releases/assets/552003020"
  fi
  echo "84a11f0923efb65be7631b3c4cac75bd4351fc13b9cc2394def6af5c1696e9fa  $archive" | shasum -a 256 -c -
  if [ -n "$cached" ]; then
    # Atomic replacement only after pin verification. No unverified expanded framework restoration.
    cp "$archive" "$cached.tmp"
    mv -f "$cached.tmp" "$cached"
    rm -rf -- "$dest"
  fi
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
  if [ "${BANANA_STRICT_GITHUB_CACHE:-}" != 1 ]; then
    save_xray_cache
  fi
  rm -rf -- "$tmp"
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
