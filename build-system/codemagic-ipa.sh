#!/bin/bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
export BAZEL_USER_ROOT=/private/var/tmp/_bazel_telegram_ios
export BAZEL_CACHE_DIR="$HOME/banana-bazel-actions"
export BAZEL_REPO_CACHE="$HOME/banana-bazel-repositories"
export BUILD_CONFIGURATION=release_arm64
export DSYM_FLAG=--skipDsym EXTENSION_FLAG=
xcodebuild -version
df -h /
# Use the same selected Xcode for installation and for the unprivileged Bazel worker.
if ! xcrun --no-cache metal -v >/dev/null 2>&1; then
  xcodebuild -downloadComponent MetalToolchain
  for delay in 0 2 5 10 20; do
    sleep "$delay"
    xcrun --kill-cache
    if xcrun --no-cache metal -v; then
      break
    fi
  done
fi
xcrun --find metal
xcrun metal -v
git config --file=.gitmodules submodule.submodules/rlottie/rlottie.url \
  https://github.com/TelegramMessenger/rlottie.git
git config --file=.gitmodules submodule.submodules/TgVoipWebrtc/tgcalls.url \
  https://github.com/TelegramMessenger/tgcalls.git
git submodule sync --recursive

git submodule update --init --recursive --depth 1 --jobs 8
mkdir -p third-party/libxray
if [ ! -d third-party/libxray/LibXray.xcframework ]; then
  # The release's download link answered 504 for hours on 2026-11-08 while the API served the same
  # asset (id 552003020); the checksum below covers either source.
  curl -fsSL --retry 3 --retry-delay 10 --retry-all-errors -o /tmp/libxray-apple-cgo.zip "https://github.com/XTLS/libxray/releases/download/v26.9.9/libxray-apple-cgo.zip" || \
    curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors -H "Accept: application/octet-stream" \
      -o /tmp/libxray-apple-cgo.zip "https://api.github.com/repos/XTLS/libxray/releases/assets/552003020"
  echo "84a11f0923efb65be7631b3c4cac75bd4351fc13b9cc2394def6af5c1696e9fa  /tmp/libxray-apple-cgo.zip" | shasum -a 256 -c -
  unzip -q -o /tmp/libxray-apple-cgo.zip -d /tmp/libxray-extract
  XCFW=$(find /tmp/libxray-extract -name "LibXray.xcframework" -type d | head -1)
  if [ -z "$XCFW" ]; then
    echo "LibXray.xcframework not found in the archive"; exit 1
  fi
  # Keep only the slices the iOS app build needs (device + simulator).
  # gomobile names the simulator slice ios-arm64_x86_64-simulator (fat);
  # accept both known spellings.
  mkdir -p third-party/libxray/LibXray.xcframework
  cp "$XCFW/Info.plist" third-party/libxray/LibXray.xcframework/
  for slice in ios-arm64 ios-arm64-simulator ios-arm64_x86_64-simulator; do
    if [ -d "$XCFW/$slice" ]; then
      cp -R "$XCFW/$slice" third-party/libxray/LibXray.xcframework/
    fi
  done
  ls third-party/libxray/LibXray.xcframework
fi
(
python3 Tests/Upstream13/webrtc_compat.py
cd submodules/TgVoipWebrtc/tgcalls
git apply --check ../patches/m159-managed-media.patch
git apply ../patches/m159-managed-media.patch
python3 ../../../Tests/Upstream13/m159_media.py .
)
set -euo pipefail
python3 <<'PY'
import json, os
path = "build-system/ci-configuration.json"
with open("build-system/sideload-configuration.json") as f:
    cfg = json.load(f)
# Bundle/team MUST match build-system/fake-codesigning profiles.
# Do not override from secrets unless real Apple profiles are also provided.
cfg["bundle_id"] = "ph.teleg.Telegrapf"
cfg["team_id"] = "C67CF9S4VU"
cfg["enable_siri"] = False
cfg["enable_icloud"] = False
api_id = os.environ.get("TELEGRAM_API_ID") or ""
api_hash = os.environ.get("TELEGRAM_API_HASH") or ""
if api_id and api_hash:
    cfg["api_id"] = api_id
    cfg["api_hash"] = api_hash
with open(path, "w") as f:
    json.dump(cfg, f, indent="\t")
    f.write("\n")
PY
APP_VERSION="$(python3 -c 'import json; print(json.load(open("versions.json"))["app"])')"
# The last published GitHub build was 4715. Codemagic's workflow counter starts at 1.
: "${PROJECT_BUILD_NUMBER:?Missing Codemagic project build index}"
BUILD_NUMBER="$((4715 + PROJECT_BUILD_NUMBER))"
IPA_NAME="BananaGram-$APP_VERSION-$BUILD_NUMBER-codemagic.ipa"
set -euo pipefail
mkdir -p "$BAZEL_CACHE_DIR" "$BAZEL_REPO_CACHE" artifacts build/artifacts

python3 build-system/Make/ImportCertificates.py \
  --path build-system/fake-codesigning/certs

set -o pipefail
python3 -u build-system/Make/Make.py \
  --overrideXcodeVersion \
  --bazelUserRoot="$BAZEL_USER_ROOT" \
  --cacheDir="$BAZEL_CACHE_DIR" \
  build \
  --configurationPath=build-system/ci-configuration.json \
  --codesigningInformationPath=build-system/fake-codesigning \
  --configuration="$BUILD_CONFIGURATION" \
  --buildNumber="$BUILD_NUMBER" \
  --disableExtensions \
  $EXTENSION_FLAG \
  $DSYM_FLAG \
  --ciFast \
  --continueOnError \
  --outputBuildArtifactsPath=build/artifacts \
  2>&1 | tee release-build.log

python3 - "$IPA_NAME" <<'PY'
from pathlib import Path
import plistlib, shutil, sys, zipfile
ipa = Path('build/artifacts/Telegram.ipa')
if not ipa.is_file():
    ipa = Path('bazel-bin/Telegram/Telegram.ipa')
with zipfile.ZipFile(ipa) as z:
    if z.testzip() is not None:
        sys.exit('Corrupt IPA')
    [root] = [n[:-len('Info.plist')] for n in z.namelist() if n.startswith('Payload/') and n.count('/') == 2 and n.endswith('.app/Info.plist')]
    info = plistlib.loads(z.read(root + 'Info.plist'))
    if info['CFBundleIdentifier'] != 'ph.teleg.Telegrapf':
        sys.exit('Unexpected bundle identifier')
    z.getinfo(root + info['CFBundleExecutable'])
    z.getinfo(root + 'embedded.mobileprovision')
    z.getinfo(root + '_CodeSignature/CodeResources')
shutil.copyfile(ipa, Path('artifacts') / sys.argv[1])
PY
python3 build-system/check_ipa_version.py "artifacts/$IPA_NAME" "$APP_VERSION" "$BUILD_NUMBER"
(cd artifacts && shasum -a 256 "$IPA_NAME" > "$IPA_NAME.sha256")
