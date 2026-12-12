#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing host triplet}
inputs=$(realpath -e -- "${2:?Missing verified inputs}")
base=$(realpath -e -- "${3:?Missing shared IDE archive}")
out=$(realpath -e -- "${4:?Missing native output directory}")
[[ $target == "$(uname -m)"-linux-* ]]
case $target in
    x86_64-linux-musl) classifier=linux-x86_64 ;;
    aarch64-linux-gnu|aarch64-linux-musl) classifier=linux-arm64 ;;
    *) exit 2 ;;
esac

work=$(mktemp -d "$out/.ffmpeg.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
src="$work/ffmpeg"
prefix="$work/aosstudio/ffmpeg"
mkdir -p -- "$src" "$work/jni" "$out/jars"
tar -xJf "$inputs/ffmpeg-7.1.1.tar.xz" -C "$src" --strip-components=1
plugin=AOSStudio/plugins/android/lib
tar --zstd -xf "$base" -C "$work" -- \
    "$plugin/ffmpeg-7.1.1-1.5.12.jar" "$plugin/javacpp-1.5.12.jar"
(
    cd -- "$src"
    ./configure --prefix=/aosstudio/ffmpeg --disable-autodetect --disable-programs --disable-doc \
        --disable-network --disable-debug --enable-version3 --enable-shared --disable-static \
        --disable-everything --enable-pic --enable-pthreads --enable-libaom \
        --enable-decoder=libaom_av1,vp8,vp9,vvc,opus --enable-parser=av1,vp8,vp9,vvc,opus
    make -j "${BUILD_JOBS:-4}"
    make install DESTDIR="$work"
)

javacpp="$work/$plugin/javacpp-1.5.12.jar"
classes="$javacpp:$work/$plugin/ffmpeg-7.1.1-1.5.12.jar"
install -m644 "$inputs/javacpp/Generator.java" "$work/Generator.java"
patch --batch --forward --fuzz=0 -d "$work" -p1 < "$root/patches/javacpp-stable-method-order.patch"
"$BOOT_JDK/bin/javac" -cp "$javacpp" -d "$work/generator" "$work/Generator.java"
builder=("$BOOT_JDK/bin/java" "-Djava.io.tmpdir=$work" -cp "$work/generator:$classes"
    org.bytedeco.javacpp.tools.Builder -classpath "$classes" -nocompile)
"${builder[@]}" \
    -d "$work/jni" org.bytedeco.ffmpeg.global.avutil org.bytedeco.ffmpeg.global.avcodec \
    org.bytedeco.ffmpeg.global.swscale org.bytedeco.ffmpeg.global.swresample \
    'org.bytedeco.ffmpeg.avutil.*' 'org.bytedeco.ffmpeg.avcodec.*' \
    'org.bytedeco.ffmpeg.swscale.*' 'org.bytedeco.ffmpeg.swresample.*'
# The standalone library needs JNI_OnLoad. The support object in each FFmpeg binding uses JNI_OnLoad_jnijavacpp.
standalone="$work/jni/standalone/jnijavacpp.cpp"
"${builder[@]}" -d "$work/jni/standalone" -o jnijavacpp org.bytedeco.javacpp.Pointer
install -m644 "$inputs/ffmpeg/log_callback.h" "$work/jni/log_callback.h"
if [[ $target == *-musl ]]; then
    # JavaCPP's optional malloc_trim hook is specific to glibc.
    # https://github.com/bytedeco/javacpp-presets/issues/423
    for binding in "$work/jni/jnijavacpp.cpp" "$standalone"; do
        grep -Fxq '    return (jboolean)malloc_trim(0);' "$binding"
        sed -i 's/^    return (jboolean)malloc_trim(0);$/    return 0;/' "$binding"
    done
fi
jni=(-I"$BOOT_JDK/include" -I"$BOOT_JDK/include/linux" "-ffile-prefix-map=$work=/aosstudio/ffmpeg")
object="$work/jni/jnijavacpp.o"
c++ -O2 -std=c++17 -fPIC "${jni[@]}" -c "$work/jni/jnijavacpp.cpp" -o "$object"
c++ -O2 -std=c++17 -fPIC -shared "${jni[@]}" "$standalone" -ldl -pthread -o "$prefix/lib/libjnijavacpp.so"
for module in avutil avcodec swscale swresample; do
    c++ -O2 -std=c++17 -fPIC -shared "${jni[@]}" -I"$prefix/include" -I"$src" \
        "$work/jni/jni$module.cpp" "$object" -L"$prefix/lib" "-l$module" -lavutil \
        "-Wl,-z,defs,-rpath,\$ORIGIN" -ldl -pthread -o "$prefix/lib/libjni$module.so"
done

epoch=$(awk -F '\t' '$1=="tools/idea" { print $4 }' "$root/locks/projects.tsv")
for component in ffmpeg javacpp; do
    case $component in
        ffmpeg)
            jar="ffmpeg-7.1.1-1.5.12-$classifier.jar"
            libraries=(libavcodec.so.61 libavutil.so.59 libswresample.so.5 libswscale.so.8
                libjniavcodec.so libjniavutil.so libjniswresample.so libjniswscale.so) ;;
        javacpp)
            jar="javacpp-1.5.12-$classifier.jar"
            libraries=(libjnijavacpp.so) ;;
    esac
    jar_tree="$work/$component-jar"
    resources="$jar_tree/org/bytedeco/$component/$classifier"
    mkdir -p -- "$resources"
    for library in "${libraries[@]}"; do
        install -m644 "$prefix/lib/$library" "$resources/$library"
    done
    find "$jar_tree" -type f -exec touch -d "@$epoch" {} +
    (
        cd -- "$jar_tree"
        find org -type f | LC_ALL=C sort | TZ=UTC zip -q -X "$work/$jar" -@
    )
    mv -f -- "$work/$jar" "$out/jars/$jar"
done
install -Dm644 "$src/COPYING.LGPLv3" "$out/notices/ffmpeg-LICENSE.LGPLv3"
