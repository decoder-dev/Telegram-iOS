#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
out="$(mktemp -d)"
trap 'rm -rf -- "$out"' EXIT
"${SWIFTC:-swiftc}" -O -swift-version 5 "$root/submodules/SaveToCameraRoll/Sources/VisibleRoundExportHandoff.swift" "$here/main.swift" -o "$out/handoff"
"$out/handoff"
