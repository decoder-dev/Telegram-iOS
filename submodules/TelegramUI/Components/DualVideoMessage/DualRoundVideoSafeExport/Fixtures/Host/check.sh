#!/bin/bash
# Linux only. Stubs cover raw padded BGRA, times, and 2D affine transforms; NO native AVFoundation/QuartzCore test.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; unit="$(cd "$here/../.." && pwd)"
model="${MODEL_SOURCES:-$unit/../DualRoundVideoModel/Sources}"
S="${SWIFTC:-swiftc}"
temp="$(mktemp -d)"; trap 'rm -rf -- "$temp"' EXIT
cd "$temp"
compile(){ n=$1; shift; "$S" -O -swift-version 5 -emit-module -emit-library -module-name "$n" -I . -L . "$@" -o "lib$n.so"; }
compile CoreGraphics "$here/CoreGraphics.swift"
compile QuartzCore "$here/QuartzCore.swift" -lCoreGraphics
compile CoreVideo "$here/CoreVideo.swift"
compile CoreMedia "$here/CoreMedia.swift"
compile DualRoundVideoModel "$model"/*.swift -lCoreGraphics -lQuartzCore
"$S" -O -swift-version 5 -I . -L . -lCoreGraphics -lCoreVideo -lCoreMedia -lQuartzCore -lDualRoundVideoModel "$unit/Sources/DisplayRaster.swift" "$here/main.swift" -o raster-check
LD_LIBRARY_PATH=".:${LD_LIBRARY_PATH:-}" ./raster-check
