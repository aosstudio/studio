#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing host triplet}
inputs=$(cd -- "${2:?Missing verified inputs}" && pwd -P)
base=$(realpath -- "${3:?Missing shared IDE archive}")
out=${4:?Missing native output directory}
mkdir -p -- "$out"
out=$(cd -- "$out" && pwd -P)
case $target in
    x86_64-linux-musl) classifier=linux-x86_64 ;;
    aarch64-linux-gnu|aarch64-linux-musl) classifier=linux-arm64 ;;
    aarch64-macos) classifier=macosx-arm64; arch=arm64 ;;
    x86_64-macos) classifier=macosx-x86_64; arch=x86_64 ;;
    *) exit 2 ;;
esac
if [[ $target == *-macos ]]; then
    [[ $(uname -s) == Darwin && $(uname -m) == arm64 ]]
else
    [[ $target == "$(uname -m)"-linux-* ]]
fi

work=$(mktemp -d "$out/.ffmpeg.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
src="$work/ffmpeg"
prefix="$work/aosstudio/ffmpeg"
mkdir -p -- "$src" "$work/jni" "$out/jars"
tar -xJf "$inputs/ffmpeg-7.1.1.tar.xz" -C "$src" --strip-components=1
plugin=AOSStudio/plugins/android/lib
tar --zstd -xf "$base" -C "$work" -- \
    "$plugin/ffmpeg-7.1.1-1.5.12.jar" "$plugin/javacpp-1.5.12.jar"

jni_os=linux
suffix=so
link_flags=(-shared -ldl -pthread)
module_flags=("-Wl,-z,defs,-rpath,\$ORIGIN")
configure_flags=()
compiler_flags=()
source_include=(-I"$src")
if [[ $target == *-macos ]]; then
    jni_os=darwin
    # Keep the source tree version file behind the C++ standard headers.
    source_include=(-idirafter "$src")
    suffix=dylib
    export MACOSX_DEPLOYMENT_TARGET=12.0
    compiler_flags=(-arch "$arch" -mmacosx-version-min=12.0)
    link_flags=(-dynamiclib "-Wl,-reproducible,-S" -pthread)
    module_flags=("-Wl,-rpath,@loader_path")
    configure_flags=(--target-os=darwin --arch="$arch" --cc="clang -arch $arch"
        --cxx="clang++ -arch $arch" --install-name-dir=@rpath --pkg-config-flags=--static
        --extra-ldflags="-Wl,-reproducible,-S")
    aom_flags=()
    if [[ $arch == x86_64 ]]; then
        configure_flags+=(--enable-cross-compile)
        nasm=$(command -v nasm)
        aom_flags+=(-DCMAKE_ASM_NASM_COMPILER:FILEPATH="$nasm")
    fi
    mkdir "$work/aom"
    tar -xf "$inputs/libaom-3.14.1.tar.gz" -C "$work/aom" --strip-components=1
    cmake -S "$work/aom" -B "$work/aom-build" -GNinja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 \
        -DCMAKE_INSTALL_PREFIX="$work/aom-install" -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
        -DAOM_TARGET_CPU="$arch" -DCONFIG_AV1_ENCODER=0 -DENABLE_DOCS=OFF \
        -DENABLE_EXAMPLES=OFF -DENABLE_TESTS=OFF -DENABLE_TOOLS=OFF \
        "${aom_flags[@]+"${aom_flags[@]}"}"
    cmake --build "$work/aom-build" --parallel "${BUILD_JOBS:-4}"
    cmake --install "$work/aom-build"
    export PKG_CONFIG_PATH="$work/aom-install/lib/pkgconfig"
fi

(
    cd -- "$src"
    ./configure --prefix=/aosstudio/ffmpeg --disable-autodetect --disable-programs --disable-doc \
        --disable-network --disable-debug --enable-version3 --enable-shared --disable-static \
        --disable-everything --enable-pic --enable-pthreads --enable-libaom \
        --enable-decoder=libaom_av1,vp8,vp9,vvc,opus --enable-parser=av1,vp8,vp9,vvc,opus \
        "${configure_flags[@]+"${configure_flags[@]}"}"
    make -j "${BUILD_JOBS:-4}"
    make install DESTDIR="$work"
)

javacpp="$work/$plugin/javacpp-1.5.12.jar"
classes="$javacpp:$work/$plugin/ffmpeg-7.1.1-1.5.12.jar"
install -m644 "$inputs/javacpp/Generator.java" "$work/Generator.java"
patch -t -N -F 0 -d "$work" -p1 < "$root/patches/javacpp-stable-method-order.patch"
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
jni=(-I"$BOOT_JDK/include" -I"$BOOT_JDK/include/$jni_os" "-ffile-prefix-map=$work=/aosstudio/ffmpeg")
object="$work/jni/jnijavacpp.o"
c++ -O2 -std=c++17 -fPIC "${compiler_flags[@]+"${compiler_flags[@]}"}" \
    "${jni[@]}" -c "$work/jni/jnijavacpp.cpp" -o "$object"
link_jni_library() {
    local filename=$1
    shift
    local install_name=()
    if [[ $suffix == dylib ]]; then
        install_name=(-install_name "@rpath/$filename")
    fi
    c++ -O2 -std=c++17 -fPIC "${compiler_flags[@]+"${compiler_flags[@]}"}" \
        "${link_flags[@]}" "${install_name[@]+"${install_name[@]}"}" "${jni[@]}" \
        "$@" -o "$prefix/lib/$filename"
}

link_jni_library "libjnijavacpp.$suffix" "$standalone"
for module in avutil avcodec swscale swresample; do
    link_jni_library "libjni$module.$suffix" -I"$prefix/include" "${source_include[@]}" \
        "$work/jni/jni$module.cpp" "$object" -L"$prefix/lib" "-l$module" -lavutil \
        "${module_flags[@]}"
done

epoch=$(awk -F '\t' '$1=="tools/idea" { print $4 }' "$root/locks/projects.tsv")
for component in ffmpeg javacpp; do
    case $component in
        ffmpeg)
            jar="ffmpeg-7.1.1-1.5.12-$classifier.jar"
            if [[ $suffix == dylib ]]; then
                libraries=(libavcodec.61.dylib libavutil.59.dylib
                    libswresample.5.dylib libswscale.8.dylib)
            else
                libraries=(libavcodec.so.61 libavutil.so.59 libswresample.so.5 libswscale.so.8)
            fi
            libraries+=("libjniavcodec.$suffix" "libjniavutil.$suffix"
                "libjniswresample.$suffix" "libjniswscale.$suffix") ;;
        javacpp)
            jar="javacpp-1.5.12-$classifier.jar"
            libraries=("libjnijavacpp.$suffix") ;;
    esac
    jar_tree="$work/$component-jar"
    resources="$jar_tree/org/bytedeco/$component/$classifier"
    mkdir -p -- "$resources"
    for library in "${libraries[@]}"; do
        install -m644 "$prefix/lib/$library" "$resources/$library"
    done
    if [[ $target == *-macos ]]; then
        for library in "$resources/"*.dylib; do
            codesign --force --sign - --timestamp=none "$library"
        done
        stamp=$(date -u -r "$epoch" +%Y%m%d%H%M.%S)
        TZ=UTC find "$jar_tree" -type f -exec touch -t "$stamp" {} +
    else
        find "$jar_tree" -type f -exec touch -d "@$epoch" {} +
    fi
    (
        cd -- "$jar_tree"
        find org -type f | LC_ALL=C sort | TZ=UTC zip -q -X "$work/$jar" -@
    )
    mv -f -- "$work/$jar" "$out/jars/$jar"
done
mkdir -p "$out/notices"
install -m644 "$src/COPYING.LGPLv3" "$out/notices/ffmpeg-LICENSE.LGPLv3"
if [[ $target == *-macos ]]; then
    install -m 644 "$work/aom/LICENSE" "$out/notices/libaom-LICENSE"
    install -m 644 "$work/aom/PATENTS" "$out/notices/libaom-PATENTS"
fi
