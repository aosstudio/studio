#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$root"
target=${1:?Missing macOS host triplet}
inputs=${2:?Missing disk-backed input directory}
run=${3:?Missing disk-backed build directory}
archive=${4:?Missing output archive}
case $target in
    aarch64-macos) layoutlib_platform=mac-arm ;;
    x86_64-macos) layoutlib_platform=mac ;;
    *) exit 2 ;;
esac
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]]
mkdir -p "$inputs" "$run" "$(dirname -- "$archive")"
inputs=$(cd "$inputs" && pwd -P)
run=$(cd "$run" && pwd -P)
python=${PYTHON:-python3}
PYTHONPATH="$root/build-common/python" PYTHONDONTWRITEBYTECODE=1 \
    "$python" scripts/fetch-inputs.py layoutlib-runtime "$inputs" --host "$target"
mkdir -p "$inputs/layoutlib-macos"
tar -xf "$inputs/layoutlib-runtime/macos.tar.zst" -C "$inputs/layoutlib-macos" -- "$target"
layoutlib="$inputs/layoutlib-macos/$target"
test -s "$layoutlib/layoutlib_jni.dylib"
test -s "$layoutlib/libandroid_runtime.dylib"
PYTHONPATH="$root/build-common/python" PYTHONDONTWRITEBYTECODE=1 \
    "$python" scripts/fetch-inputs.py macos "$inputs"
PYTHONPATH="$root/build-common/python" PYTHONDONTWRITEBYTECODE=1 \
    "$python" scripts/fetch-inputs.py host-tools "$inputs" --host "$target"

jbr_archive=$(awk '$2 ~ /^source\/jbr-/ {print $2}' locks/inputs.sha256)
boot_archive=$(awk -F '\t' '$2 ~ /^OpenJDK25U-jdk_/ {print $2}' locks/macos-inputs.tsv)
source_archives=(source/tools-idea.tar.gz source/tools-adt-idea.tar.gz "$jbr_archive")
tar -xf "$inputs/studio-inputs-source.tar" -C "$inputs" -- "${source_archives[@]}"
tar -xf "$inputs/studio-inputs-host-maven.tar" -C "$inputs"
mkdir -p "$run/layoutlib"
tar -xf "$inputs/layoutlib-runtime/common.tar.zst" -C "$run/layoutlib"
install -m644 "$inputs/layoutlib-build.prop" "$run/layoutlib/build.prop"
(
    cd "$inputs"
    awk -v path="$jbr_archive" '$2 == path { print }' "$root/locks/inputs.sha256" | shasum -a 256 -c
)
mkdir -p "$run/jbr-source" "$run/boot"
tar -xf "$inputs/$jbr_archive" -C "$run/jbr-source" --strip-components=1
tar -xf "$inputs/$boot_archive" -C "$run/boot" --strip-components=1
export BOOT_JDK="$run/boot/Contents/Home"

bash scripts/build-macos-jbr.sh "$target" "$run/jbr-source" "$run/jbr" \
    2>&1 | tee "$run/jbr.log"
bash scripts/build-macos-natives.sh "$target" "$inputs" "$run/native"
bash scripts/build-host-ffmpeg.sh "$target" "$inputs" "$inputs/studio-shared.tar.zst" "$run/ffmpeg" \
    2>&1 | tee "$run/ffmpeg.log"
install -d "$run/native/plugins/android/lib" "$run/native/plugins/android/licenses"
install -m 644 "$run/ffmpeg/jars/"*.jar "$run/native/plugins/android/lib/"
install -m 644 "$run/ffmpeg/notices/"* "$run/native/plugins/android/licenses/"
install -m 644 "$root/assets/macos/ffmpeg-host-sources.txt" "$run/native/plugins/android/licenses/"
layoutlib_design="$run/native/plugins/design-tools"
layoutlib_lib="$layoutlib_design/resources/layoutlib/data/$layoutlib_platform/lib64"
install -d "$layoutlib_lib" "$layoutlib_design/licenses" "$layoutlib_design/lib"
install -m644 "$run/layoutlib/common/layoutlib.jar" "$layoutlib_design/lib/"
install -m644 "$run/layoutlib/common/notices/"*.txt "$layoutlib_design/licenses/"
install -m755 "$layoutlib/"{layoutlib_jni,libandroid_runtime}.dylib "$layoutlib_lib/"
install -m644 "$layoutlib/"{layoutlib_jni.dylib.txt,libandroid_runtime.dylib.txt,llvm-darwin.txt,rust-standard-library.html} \
    "$layoutlib_design/licenses/"

stage=$(mktemp -d "$(dirname -- "$archive")/.studio-macos.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
bash scripts/stage-macos.sh "$target" "$inputs/studio-shared.tar.zst" \
    "$run/native" "$run/jbr/images/jdk" "$stage/AOSStudio.app"
bash scripts/package.sh studio-macos "$stage" "$archive"
