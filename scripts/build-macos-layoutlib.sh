#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source=$(cd -- "${1:?Supply the prepared macOS Layoutlib source directory}" && pwd -P)
jbr=$(cd -- "${2:?Supply the macOS ARM64 JDK 25 directory}" && pwd -P)
output=${3:?Supply the native Layoutlib output directory}
jobs=${BUILD_JOBS:-4}
read -r epoch < "$root/locks/layoutlib-source-date-epoch"
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]]
[[ $jobs =~ ^[1-9][0-9]*$ && $epoch =~ ^[0-9]+$ ]]
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
if [[ $(xcodebuild -version) != $'Xcode 27.2\nBuild version 27B52' ]]; then
    printf '%s\n' 'Select Xcode 27.2 (27B52) with DEVELOPER_DIR.' >&2
    exit 1
fi
test -x "$jbr/bin/java"
test ! -e "$source/external/dng_sdk"
mkdir -p -- "$output"
output=$(cd -- "$output" && pwd -P)
cd "$source"

java_home=prebuilts/jdk/jdk25/darwin-arm64
mkdir -p -- "${java_home%/*}" out/tmp
ln -sfn -- "$jbr" "$java_home"
export TMPDIR="$PWD/out/tmp" LC_ALL=C TZ=UTC COPYFILE_DISABLE=1
export SOURCE_DATE_EPOCH="$epoch" BUILD_DATETIME="$epoch" BUILD_NUMBER=AOSStudioLayoutlib OUT_DIR=out
export TARGET_PRODUCT=aosp_arm64 TARGET_RELEASE=aosp_current TARGET_BUILD_VARIANT=userdebug
export OVERRIDE_ANDROID_JAVA_HOME="$java_home" SOONG_NINJA=ninja USE_RBE=false
export SOONG_PARTIAL_ANALYSIS=layoutlib_jni SOONG_INCREMENTAL_ANALYSIS=false
export ALLOW_MISSING_DEPENDENCIES=true GOMAXPROCS="$jobs" GOMEMLIMIT=8GiB
unset SOONG_SPLIT_ALL_VARIANTS USE_HOST_MUSL HOST_CROSS_OS HOST_CROSS_ARCH

build/soong/soong_ui.bash --make-mode --soong-only --skip-ninja --skip-soong-tests -j"$jobs" layoutlib_jni
ninja=(env "PATH=$source/prebuilts/build-tools/path/darwin-x86:$PATH"
    prebuilts/build-tools/darwin-x86/bin/ninja)
graph=out/combined-aosp_arm64.ninja
host=out/host/darwin-arm64
libraries=("$host/lib64/layoutlib_jni.dylib" "$host/lib64/libandroid_runtime.dylib")
"${ninja[@]}" -f "$graph" -t commands "${libraries[@]}" |
    awk '/external\/dng_sdk|libdng_sdk|SkRawCodec[.]cpp|module .* missing dependencies/ {
        print
        invalid = 1
    } END { exit invalid }'
"${ninja[@]}" -f "$graph" -d keepdepfile -n -j"$jobs" "${libraries[@]}" > "$output/macos-dry-run.log"
"${ninja[@]}" -f "$graph" -d keepdepfile -j"$jobs" "${libraries[@]}" 2>&1 | tee "$output/macos-build.log"

for target in aarch64-macos x86_64-macos; do
    case $target in aarch64-macos) arch=arm64 ;; x86_64-macos) arch=x86_64 ;; esac
    variant="darwin_${arch}_shared"
    metadata=out/soong/.intermediates/frameworks
    layoutlib_lic="$metadata/layoutlib/layoutlib_jni/$variant/meta_lic"
    runtime_lic="$metadata/base/core/jni/libandroid_runtime/$variant/meta_lic"
    notice="$host/bin/textnotice"
    "${ninja[@]}" -f "$graph" -j"$jobs" "$notice" "$layoutlib_lic" "$runtime_lic"
    destination="$output/$target"
    mkdir -p "$destination"
    install -m644 prebuilts/clang/host/darwin-x86/clang-r596125/NOTICE "$destination/llvm-darwin.txt"
    install -m644 prebuilts/rust-toolchain/darwin/1.96.0/share/doc/rust/COPYRIGHT-library.html \
        "$destination/rust-standard-library.html"
    "$notice" -strip_prefix "$host/" -o "$destination/layoutlib_jni.dylib.txt" "$layoutlib_lic"
    "$notice" -strip_prefix "$host/" -o "$destination/libandroid_runtime.dylib.txt" "$runtime_lic"
    for library in "${libraries[@]}"; do
        file="$destination/${library##*/}"
        if grep -aEq 'external/dng_sdk/|Adobe DNG SDK' "$library"; then
            printf 'Unexpected Adobe DNG SDK code in %s\n' "$library" >&2
            exit 1
        fi
        xcrun lipo "$library" -thin "$arch" -output "$file"
        chmod 755 "$file"
        codesign --force --sign - --timestamp=none "$file"
        bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 "$file"
    done
done
