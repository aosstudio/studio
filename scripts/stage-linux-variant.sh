#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing host triplet}
base=${2:?Missing common Studio archive}
native=${3:?Missing native component directory}
jbr=${4:?Missing host JBR archive}
app=${5:?Missing variant application directory}
layoutlib=${6:?Missing native Layoutlib directory}
case $target in
    x86_64-linux-musl) jna_arch=amd64; pty_arch=x86-64 ;;
    aarch64-linux-gnu|aarch64-linux-musl) jna_arch=aarch64; pty_arch=aarch64 ;;
    *) exit 2 ;;
esac
[[ $(basename -- "$app") == AOSStudio && ! -e $app ]]
parent=$(realpath -e -- "$(dirname -- "$app")")
case $(findmnt -no FSTYPE -T "$parent") in tmpfs|ramfs) exit 2 ;; esac
stage=$(mktemp -d "$parent/.aosstudio-variant.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
tar --zstd -xf "$base" -C "$stage"
tree="$stage/AOSStudio"
mkdir -- "$tree/jbr"
tar --zstd -xf "$jbr" -C "$tree/jbr" --strip-components=3
find "$tree/jbr" -type f -name '*.debuginfo' -delete
test -x "$tree/jbr/bin/java"

install -m755 "$native/fsnotifier" "$tree/bin/fsnotifier"
for library in libimage_converter.so libjni_object_tagger.so; do
    install -m755 "$native/$library" "$tree/plugins/android/resources/native/$library"
done
install -Dm755 "$native/libjnidispatch.so" "$tree/lib/jna/$jna_arch/libjnidispatch.so"
install -Dm755 "$native/libpty.so" "$tree/lib/pty4j/linux/$pty_arch/libpty.so"
arch=${target%%-*}
install -Dm755 "$native/libsqliteij.so" "$tree/lib/native/linux-$arch/libsqliteij.so"
if [[ $jna_arch == aarch64 ]]; then
    rm -- "$tree/lib/jna/amd64/libjnidispatch.so" "$tree/lib/pty4j/linux/x86-64/libpty.so" \
        "$tree/lib/native/linux-x86_64/libsqliteij.so"
fi
if [[ $arch == aarch64 ]]; then
    install -m755 "$native/libskiko-linux-arm64.so" "$tree/lib/skiko-awt-runtime-all/libskiko-linux-arm64.so"
    rm -- "$tree/lib/skiko-awt-runtime-all/libskiko-linux-x64.so"
else
    install -m755 "$native/libskiko-linux-x64.so" "$tree/lib/skiko-awt-runtime-all/libskiko-linux-x64.so"
fi
if [[ -d $native/licenses ]]; then
    cp -a -- "$native/licenses/." "$tree/lib/"
fi
design="$tree/plugins/design-tools"
install -d "$design/resources/layoutlib/data/linux/lib64"
install -m755 "$layoutlib/"{layoutlib_jni.so,libandroid_runtime.so} "$design/resources/layoutlib/data/linux/lib64/"
install -m644 "$layoutlib/"{layoutlib_jni.so.txt,libandroid_runtime.so.txt} "$design/licenses/"
android="$tree/plugins/android"
rm -- "$android/lib/ffmpeg-7.1.1-1.5.12-linux-x86_64.jar" \
    "$android/lib/javacpp-1.5.12-linux-x86_64.jar"
install -m644 "$native/jars/"*.jar "$android/lib/"
install -m644 "$native/notices/ffmpeg-LICENSE.LGPLv3" "$android/licenses/"
cat > "$android/licenses/ffmpeg-host-sources.txt" <<'SOURCES'
The FFmpeg native libraries are built from https://ffmpeg.org/releases/ffmpeg-7.1.1.tar.xz.
Their JavaCPP bindings use https://github.com/bytedeco/javacpp/tree/1.5.12 and
https://github.com/bytedeco/javacpp-presets/tree/1.5.12/ffmpeg.
Build configuration and the musl binding change are in scripts/build-host-ffmpeg.sh in the AOSStudio Studio repository.
SOURCES

jq --arg arch "$jna_arch" '
    .launch[0].arch = $arch
    | .launch[0].additionalJvmArguments |= map(
        if startswith("-Djna.boot.library.path=")
        then "-Djna.boot.library.path=$IDE_HOME/lib/jna/" + $arch
        else . end)
' "$tree/product-info.json" > "$tree/bin/product-info.json"
cp -- "$tree/bin/product-info.json" "$tree/product-info.json"
jq -er '.launch[0].additionalJvmArguments[]' "$tree/product-info.json" > "$tree/bin/aosstudio-jvm-args.txt"
python3 "$root/scripts/host_tools.py" "$target" "$root/out/inputs" "$tree"
python3 "$root/scripts/write-about-notices.py" "$tree"
mv -- "$tree" "$app"
