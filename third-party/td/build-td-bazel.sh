#!/bin/sh

set -e
set -x

ARCH="$1"

SOURCE_DIR="$2"
BUILD_DIR=$(echo "$(cd "$(dirname "$3")"; pwd -P)/$(basename "$3")")
OPENSSL_DIR="$4"

# Bazel genrules strip PATH to /bin:/usr/bin:/usr/local/bin. CMake's find_program still
# searches Homebrew (/opt/homebrew/bin), so TD may set RULE_LAUNCH_COMPILE=ccache (bare
# name) while make cannot resolve it → /bin/sh: ccache: command not found (Exit 127).
# /usr/sbin is required for sysctl (same pattern as svt-av1 / ffmpeg hermetic builds).
PATH="/usr/sbin:/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin:${PATH:-}"
export PATH

JOBS="$(/usr/sbin/sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)"

# If ccache is still missing after PATH fix, strip TD's bare RULE_LAUNCH_* from the
# generated Makefiles so the compile proceeds without a launcher.
clear_td_ccache_launchers() {
  if command -v ccache >/dev/null 2>&1; then
    return 0
  fi
  find . -type f \( -name Makefile -o -name build.make -o -name flags.make -o -name link.txt \) \
    2>/dev/null | while IFS= read -r f; do
      if grep -q '^RULE_LAUNCH_COMPILE = ccache$' "$f" 2>/dev/null \
        || grep -q '^RULE_LAUNCH_LINK = ccache$' "$f" 2>/dev/null; then
        sed -e 's/^RULE_LAUNCH_COMPILE = ccache$/RULE_LAUNCH_COMPILE =/' \
            -e 's/^RULE_LAUNCH_LINK = ccache$/RULE_LAUNCH_LINK =/' \
            "$f" > "$f.tmp" && mv "$f.tmp" "$f"
      fi
    done
}

openssl_crypto_library="${OPENSSL_DIR}/lib/libcrypto.a"
options=""
options="$options -DOPENSSL_FOUND=1"
options="$options -DOPENSSL_CRYPTO_LIBRARY=${openssl_crypto_library}"
options="$options -DOPENSSL_INCLUDE_DIR=${OPENSSL_DIR}/src/include"
options="$options -DCMAKE_BUILD_TYPE=Release"
options="$options -DIOS_DEPLOYMENT_TARGET=13.0"

cd "$BUILD_DIR"

# Generate source files
mkdir native-build
cd native-build
cmake -DTD_GENERATE_SOURCE_FILES=ON ../td
clear_td_ccache_launchers
cmake --build . -- -j"$JOBS"
cd ..

if [ "$ARCH" = "arm64" ]; then
  IOS_PLATFORMDIR="$(xcode-select -p)/Platforms/iPhoneOS.platform"
  IOS_SYSROOT=($IOS_PLATFORMDIR/Developer/SDKs/iPhoneOS*.sdk)
  export CFLAGS="-arch arm64 --target=arm64-apple-ios13.0 -miphoneos-version-min=13.0 -w"
elif [ "$ARCH" = "sim_arm64" ]; then
  IOS_PLATFORMDIR="$(xcode-select -p)/Platforms/iPhoneSimulator.platform"
  IOS_SYSROOT=($IOS_PLATFORMDIR/Developer/SDKs/iPhoneSimulator*.sdk)
  export CFLAGS="-arch arm64 --target=arm64-apple-ios13.0-simulator -miphonesimulator-version-min=13.0 -w"
elif [ "$ARCH" = "x86_64" ]; then
  IOS_PLATFORMDIR="$(xcode-select -p)/Platforms/iPhoneSimulator.platform"
  IOS_SYSROOT=($IOS_PLATFORMDIR/Developer/SDKs/iPhoneSimulator*.sdk)
  export CFLAGS="-arch x86_64 --target=x86_64-apple-ios13.0-simulator -miphonesimulator-version-min=13.0 -w"
elif [ "$ARCH" = "macos_arm64" ]; then
  IOS_PLATFORMDIR="$(xcode-select -p)/Platforms/MacOSX.platform"
  IOS_SYSROOT=($IOS_PLATFORMDIR/Developer/SDKs/MacOSX*.sdk)
  export CFLAGS="-arch arm64 --target=arm64-apple-macosx14.0 -mmacosx-version-min=14.0 -w"
else
  echo "Unsupported architecture $ARCH"
  exit 1
fi
export CXXFLAGS="$CFLAGS"

# Common build steps
mkdir build
cd build

touch toolchain.cmake
echo "set(CMAKE_SYSTEM_NAME Darwin)" >> toolchain.cmake
if [ "$ARCH" = "x86_64" ]; then
  echo "set(CMAKE_SYSTEM_PROCESSOR x86_64)" >> toolchain.cmake
else
  echo "set(CMAKE_SYSTEM_PROCESSOR aarch64)" >> toolchain.cmake
fi
echo "set(CMAKE_C_COMPILER $(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang)" >> toolchain.cmake

cmake -G"Unix Makefiles" -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake -DCMAKE_OSX_SYSROOT=${IOS_SYSROOT[0]} ../td $options
clear_td_ccache_launchers
make tde2e -j"$JOBS"
