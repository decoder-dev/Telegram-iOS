#!/usr/bin/env bash
# Only known old Xcode installations on the disposable public Apple runner.
# Never remove the selected toolchain, any 26.x installation, or a runtime.
set -euo pipefail

reclaim_legacy_xcodes() {
    local applications="$1" developer="$2" selected app actual
    applications="$(cd "$applications" && pwd -P)"
    developer="$(cd "$developer" && pwd -P)"
    selected="$(dirname "$(dirname "$developer")")"
    test "$developer" = "$selected/Contents/Developer"
    test "$(dirname "$selected")" = "$applications"
    test -d "$developer"
    for app in "$applications"/Xcode_1*.app "$applications"/Xcode_2[0-5]*.app; do
        [ -d "$app" ] && [ ! -L "$app" ] || continue
        [[ "$(basename "$app")" =~ ^Xcode_(1[0-9]|2[0-5])(\.[0-9]+)*\.app$ ]] || continue
        [ -d "$app/Contents/Developer" ] && [ ! -L "$app/Contents/Developer" ] || continue
        actual="$(cd "$app" && pwd -P)"
        # Canonical exact direct child of the intended directory; never a link or
        # selected bundle even if a future image stores it under an old name.
        [ "$(dirname "$actual")" = "$applications" ] || return 1
        [ "$actual" != "$selected" ] || continue
        sudo rm -rf -- "$actual"
    done
    test -d "$selected/Contents/Developer"
}

# The fixture extracts the exact function; the executable is never run on Linux.
test "${GITHUB_ACTIONS:-}" = true
test "${RUNNER_ENVIRONMENT:-}" = github-hosted
test "${RUNNER_ARCH:-}" = ARM64
test "$(uname -s)" = Darwin
test "$(uname -m)" = arm64
developer=/Applications/Xcode_26.6.app/Contents/Developer
test -d "$developer"
test "$(cd "$developer" && pwd -P)" = "$(cd "${DEVELOPER_DIR:-$(xcode-select -p)}" && pwd -P)"
export DEVELOPER_DIR="$developer"
xcodebuild -version | grep -Fx 'Xcode 26.6'
xcodebuild -version | grep -Fx 'Build version 17F113'
df -h /
reclaim_legacy_xcodes /Applications "$developer"
# Known unused host SDKs, not iOS runtimes or the selected Xcode installation.
sudo rm -rf /usr/local/lib/android /Users/runner/Library/Android /usr/local/share/powershell || true
test -d "$DEVELOPER_DIR"
xcodebuild -version | grep -Fx 'Xcode 26.6'
xcodebuild -version | grep -Fx 'Build version 17F113'
df -h /
