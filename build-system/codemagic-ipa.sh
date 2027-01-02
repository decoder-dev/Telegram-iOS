#!/bin/bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
export BAZEL_USER_ROOT=/private/var/tmp/_bazel_telegram_ios
export BAZEL_CACHE_DIR="$HOME/banana-bazel-actions"
export BAZEL_REPO_CACHE="$HOME/banana-bazel-repositories"
export LIBXRAY_CACHE="$HOME/banana-libxray"
# Personal Codemagic accounts keep 3 GB of workflow cache; teams keep 10 GB.
# Stay under the personal cap so the upload is not dropped and the next build
# does not start cold. Override when the account is known to be a team.
export BAZEL_DISK_CACHE_MAX_SIZE="${BAZEL_DISK_CACHE_MAX_SIZE:-1800M}"
export BAZEL_REPO_CACHE_MAX_SIZE="${BAZEL_REPO_CACHE_MAX_SIZE:-700M}"
export BUILD_CONFIGURATION=release_arm64
export DSYM_FLAG=--skipDsym EXTENSION_FLAG=
bash build-system/codemagic-prepare.sh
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
# Published v13.5 build 4851 is the upgrade floor; a new Codemagic app
# starts its project counter at one, independent of the old account's counter.
: "${PROJECT_BUILD_NUMBER:?Missing Codemagic project build index}"
BUILD_NUMBER="$(python3 -c 'import sys; n = sys.argv[1]; assert n.isascii() and n.isdecimal() and 1 <= int(n) <= 1000000, "Invalid project build index"; print(4851 + int(n))' "$PROJECT_BUILD_NUMBER")"
IPA_NAME="BananaGram-$APP_VERSION-$BUILD_NUMBER-codemagic.ipa"
set -euo pipefail
mkdir -p "$BAZEL_CACHE_DIR" "$BAZEL_REPO_CACHE" "$LIBXRAY_CACHE" artifacts build/artifacts
python3 build-system/prune_bazel_caches.py "$BAZEL_CACHE_DIR" "$BAZEL_DISK_CACHE_MAX_SIZE"
python3 build-system/prune_bazel_caches.py "$BAZEL_REPO_CACHE" "$BAZEL_REPO_CACHE_MAX_SIZE"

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
python3 build-system/prune_bazel_caches.py "$BAZEL_CACHE_DIR" "$BAZEL_DISK_CACHE_MAX_SIZE"
python3 build-system/prune_bazel_caches.py "$BAZEL_REPO_CACHE" "$BAZEL_REPO_CACHE_MAX_SIZE"
