#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing macOS host triplet}
source=$(cd -- "${2:?Missing JBR source tree}" && pwd -P)
output=${3:?Missing JBR build directory}
boot=$(cd -- "${BOOT_JDK:?Set BOOT_JDK to the ARM64 OpenJDK 25 home}" && pwd -P)
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]]
if [[ -z ${DEVELOPER_DIR:-} && -d /Applications/Xcode_27.2.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
fi
if [[ $(xcodebuild -version) != $'Xcode 27.2\nBuild version 27B52' ]]; then
    printf '%s\n' 'Select Xcode 27.2 (27B52) with DEVELOPER_DIR.' >&2
    exit 1
fi
test -x "$boot/bin/javac"
xcrun lipo -verify_arch arm64 "$boot/bin/java"

cross=()
case $target in
    aarch64-macos) ;;
    x86_64-macos) cross=(--openjdk-target=x86_64-apple-darwin) ;;
    *) exit 2 ;;
esac
unset SDKROOT MACOSX_DEPLOYMENT_TARGET TOOLCHAINS
sdk=macosx27.2
sysroot=$(xcrun --sdk "$sdk" --show-sdk-path)
clang=$(xcrun --sdk "$sdk" --find clang)
metal=$(xcrun --sdk "$sdk" --find metal)
metallib=$(xcrun --sdk "$sdk" --find metallib)
make=$(command -v gmake)
epoch=$(awk -F '\t' '$1 == "tools/idea" { print $4 }' "$root/locks/projects.tsv")
mkdir -p -- "$output"
cd -- "$output"
output=$(pwd -P)
bash "$source/configure" --with-boot-jdk="$boot" --with-sysroot="$sysroot" \
    --with-toolchain-path="${clang%/*}" --with-debug-level=release \
    --with-native-debug-symbols=none --without-macosx-codesign --disable-cds-archive \
    --disable-warnings-as-errors --disable-javac-server --without-version-pre \
    --with-version-opt=aosstudio --with-vendor-name="JetBrains s.r.o." \
    --with-source-date="$epoch" --with-build-user=aosstudio \
    "${cross[@]+"${cross[@]}"}" MAKE="$make" \
    METAL="$metal -fmodules-cache-path=$output/metal-cache" METALLIB="$metallib"
env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL "$make" JOBS="${BUILD_JOBS:-6}" jdk-image
test -x "$output/images/jdk/bin/java"
