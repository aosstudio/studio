#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing macOS host triplet}
input=$(cd -- "${2:?Missing verified inputs}" && pwd -P)
out=${3:?Missing native output directory}
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]]
case $target in
    aarch64-macos) arch=arm64; jna=aarch64; sqlite=aarch64; skiko=arm64 ;;
    x86_64-macos) arch=x86_64; jna=x86-64; sqlite=x86_64; skiko=x64 ;;
    *) exit 2 ;;
esac
jna_path=$jna
if [[ $arch == x86_64 ]]; then jna_path=amd64; fi
mkdir -p "$out"
out=$(cd -- "$out" && pwd -P)
scratch=$(mktemp -d "$out/.native.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
(
    cd -- "$input"
    awk '$2 == "source/tools-idea.tar.gz" || $2 == "source/tools-adt-idea.tar.gz"' \
        "$root/locks/inputs.sha256" | shasum -a 256 -c
    awk -F '\t' '$4 ~ /^distdir\/(jna-5\.17\.0|pty4j-0\.13\.12|native-3\.42\.0-jb\.1|skiko-awt-runtime-all-0\.150\.1)\.jar$/ {
        print $1 "  " $4
    }' "$root/locks/maven-files.tsv" | shasum -a 256 -c
)

fsnotifier=native/fsNotifier/mac
heap=android/native/diagnostics/heap
streaming=streaming/native
mkdir "$scratch/idea" "$scratch/adt"
tar -xzf "$input/source/tools-idea.tar.gz" -C "$scratch/idea" "$fsnotifier/fsnotifier.c"
tar -xzf "$input/source/tools-adt-idea.tar.gz" -C "$scratch/adt" \
    "$heap/jniObjectTagger.cpp" "$heap/jniObjectTagger.h" "$streaming/ImageConverter.c"

mkdir -p "$out/MacOS" "$out/bin" "$out/plugins/android/resources/native"
flags=(-arch "$arch" -mmacosx-version-min=12.0 -O2 "-Wl,-reproducible,-S")
jni=(-I"${BOOT_JDK:?Set BOOT_JDK}/include" -I"$BOOT_JDK/include/darwin")
image_flags=()
if [[ $arch == x86_64 ]]; then image_flags+=(-mmovbe); fi
xcrun clang "${flags[@]}" "$root/assets/macos/launcher.c" -o "$out/MacOS/aosstudio"
xcrun clang "${flags[@]}" "$scratch/idea/$fsnotifier/fsnotifier.c" \
    -framework CoreFoundation -framework CoreServices -o "$out/bin/fsnotifier"
xcrun clang "${flags[@]}" "${jni[@]}" "${image_flags[@]+"${image_flags[@]}"}" -dynamiclib \
    -install_name @rpath/libimage_converter.dylib "$scratch/adt/$streaming/ImageConverter.c" \
    -o "$out/plugins/android/resources/native/libimage_converter.dylib"
xcrun clang++ "${flags[@]}" "${jni[@]}" -dynamiclib \
    -install_name @rpath/libjni_object_tagger.dylib "$scratch/adt/$heap/jniObjectTagger.cpp" \
    -o "$out/plugins/android/resources/native/libjni_object_tagger.dylib"

stage_jar_native() {
    local jar=$1 member=$2 path="$out/$3"
    mkdir -p "$(dirname -- "$path")"
    unzip -p "$input/distdir/$jar" "$member" > "$scratch/native"
    if [[ $(xcrun lipo -archs "$scratch/native") == "$arch" ]]; then
        install -m 755 "$scratch/native" "$path"
    else
        xcrun lipo -thin "$arch" "$scratch/native" -output "$path"
        chmod 755 "$path"
    fi
}
stage_jar_native jna-5.17.0.jar "com/sun/jna/darwin-$jna/libjnidispatch.jnilib" \
    "lib/jna/$jna_path/libjnidispatch.jnilib"
stage_jar_native native-3.42.0-jb.1.jar "sqlite/mac-$sqlite/libsqliteij.jnilib" \
    "lib/native/mac-$sqlite/libsqliteij.jnilib"
stage_jar_native skiko-awt-runtime-all-0.150.1.jar "libskiko-macos-$skiko.dylib" \
    "lib/skiko-awt-runtime-all/libskiko-macos-$skiko.dylib"
for file in libpty.dylib pty4j-unix-spawn-helper; do
    stage_jar_native pty4j-0.13.12.jar "resources/com/pty4j/native/darwin/$file" \
        "lib/pty4j/darwin/$file"
done

find "$out" -type f -perm -100 -exec bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 {} +
while IFS= read -r -d '' binary; do
    codesign --force --sign - --timestamp=none "$binary"
done < <(find "$out" -type f -perm -100 -print0)
