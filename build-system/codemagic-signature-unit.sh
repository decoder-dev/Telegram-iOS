#!/bin/bash
# Separate Mac lane: genuine cached-user flag XCTest via the repository's real unit target.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=signature-unit-artifacts
mkdir -p "$out" artifacts
sha="$(git rev-parse HEAD)"
source build-system/qa/native_provider.sh
banana_native_identity signature-unit "$sha"
banana_native_provider_receipt "$out" signature-unit "$sha"
printf '%s\n' "$sha" > "$out/commit.txt"
printf '%s\n' "$BANANA_NATIVE_BUILD_ID" > "$out/build-id.txt"
stage=setup
finish() {
    local rc=$?
    trap - EXIT
    if [ "$stage" != complete ] && [ "$rc" -eq 0 ]; then rc=1; fi
    printf 'stage=%s\nstatus=%s\n' "$stage" "$rc" > "$out/status.txt"
    (cd "$out" && zip -qr "../artifacts/BananaGram-$sha-signature-unit.zip" .)
    shasum -a 256 "artifacts/BananaGram-$sha-signature-unit.zip" > "artifacts/BananaGram-$sha-signature-unit.zip.sha256"
    exit "$rc"
}
trap finish EXIT
xcodebuild -version > "$out/environment.txt"
xcrun simctl list runtimes >> "$out/environment.txt"
export LIBXRAY_CACHE="${LIBXRAY_CACHE:-$HOME/banana-libxray}"
export BAZEL_REPO_CACHE="${BAZEL_REPO_CACHE:-$HOME/banana-bazel-qa-repositories}"
cache="$HOME/banana-bazel-qa-actions"
mkdir -p "$LIBXRAY_CACHE" "$BAZEL_REPO_CACHE" "$cache"
stage=prepare
bash build-system/codemagic-prepare.sh 2>&1 | tee "$out/prepare.log"
stage=test
python3 -u build-system/Make/Make.py --overrideXcodeVersion \
    --bazelUserRoot=/private/var/tmp/_bazel_signature_units \
    --cacheDir="$cache" --bazelArguments="--test_output=all --cache_test_results=no" \
    test --configurationPath=build-system/sideload-configuration.json \
    --codesigningInformationPath=build-system/fake-codesigning \
    --target=//submodules/TelegramUIPreferences:MessageSavingStoreTests \
    --testFilter=SmartShelfProtectionTests 2>&1 | tee "$out/unit.log"
test_dir=bazel-testlogs/submodules/TelegramUIPreferences/MessageSavingStoreTests
cp -R "$test_dir" "$out/bazel-testlogs"
# Bazel success alone does not prove the filter matched. Require real method pass
# and exact 1-test suite count, not merely the target's PASS summary.
python3 - "$out/bazel-testlogs/test.log" <<'PY'
from pathlib import Path
import re,sys
log=Path(sys.argv[1]).read_text(errors="replace")
if not re.search(r"Test Case ['\"].*SmartShelfProtectionTests[ .][Tt]?estCachedRestrictionTransitionsFailClosed\]?[\"'] passed", log):
    raise SystemExit("Actual SmartShelfProtectionTests method pass absent")
if not re.search(r"Executed 1 test[s]?, with 0 failures", log):
    raise SystemExit("Missing exact one-test, zero-failure XCTest summary")
PY
stage=renderer-test
python3 -u build-system/Make/Make.py --overrideXcodeVersion \
    --bazelUserRoot=/private/var/tmp/_bazel_signature_units \
    --cacheDir="$cache" --bazelArguments="--test_output=all --cache_test_results=no" \
    test --configurationPath=build-system/sideload-configuration.json \
    --codesigningInformationPath=build-system/fake-codesigning \
    --target=//submodules/TelegramUI/Components/NavigationExpansionTransition:NavigationExpansionTransitionTests \
    --testFilter=NavigationExpansionRendererTests/testDestinationReturnReportsActualOutcomeAndRestoresViews 2>&1 | tee "$out/renderer-unit.log"
renderer_dir=bazel-testlogs/submodules/TelegramUI/Components/NavigationExpansionTransition/NavigationExpansionTransitionTests
cp -R "$renderer_dir" "$out/renderer-bazel-testlogs"
python3 - "$out/renderer-bazel-testlogs/test.log" <<'PYRENDERER'
from pathlib import Path
import re,sys
log=Path(sys.argv[1]).read_text(errors="replace")
if not re.search(r"Test Case ['\"].*NavigationExpansionRendererTests[ .]testDestinationReturnReportsActualOutcomeAndRestoresViews\]?[\"'] passed",log):
    raise SystemExit("Actual profile expansion renderer lifecycle XCTest method pass absent")
if not re.search(r"Executed 1 test[s]?, with 0 failures",log):
    raise SystemExit("Missing exact one-test, zero-failure renderer XCTest summary")
PYRENDERER
stage=photo-contrast-tint-test
python3 -u build-system/Make/Make.py --overrideXcodeVersion \
    --bazelUserRoot=/private/var/tmp/_bazel_signature_units \
    --cacheDir="$cache" --bazelArguments="--test_output=all --cache_test_results=no" \
    test --configurationPath=build-system/sideload-configuration.json \
    --codesigningInformationPath=build-system/fake-codesigning \
    --target=//submodules/TelegramUI/Components/NavigationBarComponent:NavigationBarComponentTests \
    --testFilter=NavigationBarComponentViewTests/test_photoContrastBackingOnlyGenericControls 2>&1 | tee "$out/photo-contrast-unit.log"
contrast_dir=bazel-testlogs/submodules/TelegramUI/Components/NavigationBarComponent/NavigationBarComponentTests
cp -R "$contrast_dir" "$out/photo-contrast-bazel-testlogs"
python3 - "$out/photo-contrast-bazel-testlogs/test.log" <<'PYCONTRAST'
from pathlib import Path
import re,sys
log=Path(sys.argv[1]).read_text(errors="replace")
if not re.search(r"Test Case ['\"].*NavigationBarComponentViewTests[ .]test_photoContrastBackingOnlyGenericControls\]?[\"'] passed",log):
    raise SystemExit("Actual photo navigation tint mapping native XCTest method pass absent")
if not re.search(r"Executed 1 test[s]?, with 0 failures",log):
    raise SystemExit("Missing exact one-test, zero-failure photo tint XCTest summary")
PYCONTRAST
stage=legacy-photo-contrast-test
python3 -u build-system/Make/Make.py --overrideXcodeVersion \
    --bazelUserRoot=/private/var/tmp/_bazel_signature_units \
    --cacheDir="$cache" --bazelArguments="--test_output=all --cache_test_results=no" \
    test --configurationPath=build-system/sideload-configuration.json \
    --codesigningInformationPath=build-system/fake-codesigning \
    --target=//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode:PeerInfoPaneNodeTests \
    --testFilter=PeerInfoNavigationThemeTests/test_legacyExpandedPhotoUsesRealBackingAndKeepsWhiteKeys 2>&1 | tee "$out/legacy-photo-unit.log"
legacy_dir=bazel-testlogs/submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode/PeerInfoPaneNodeTests
cp -R "$legacy_dir" "$out/legacy-photo-bazel-testlogs"
python3 - "$out/legacy-photo-bazel-testlogs/test.log" <<'PYLEGACY'
from pathlib import Path
import re,sys
log=Path(sys.argv[1]).read_text(errors="replace")
if not re.search(r"Test Case ['\"].*PeerInfoNavigationThemeTests[ .]test_legacyExpandedPhotoUsesRealBackingAndKeepsWhiteKeys\]?[\"'] passed",log):
    raise SystemExit("Actual legacy photo navigation theme XCTest method pass absent")
if not re.search(r"Executed 1 test[s]?, with 0 failures",log):
    raise SystemExit("Missing exact one-test, zero-failure legacy photo theme XCTest summary")
PYLEGACY
# Separate production-session/settings harness. Do not count these as the
# existing four Bazel XCTest methods or as app-hosted interaction evidence.
stage=archive-lock-unit
python3 -u Tests/ArchiveLock/run.py 2>&1 | tee "$out/archive-lock-unit.log"
python3 Tests/IndependentRelease/archive_lock_unit_evidence.py "$out/archive-lock-unit.log"
stage=archive-password-flow
python3 -u Tests/ArchiveLock/password_flow.py 2>&1 | tee "$out/archive-password-flow.log"
stage=archive-wiring
python3 -u Tests/ArchiveLock/wiring.py 2>&1 | tee "$out/archive-wiring.log"
stage=complete
