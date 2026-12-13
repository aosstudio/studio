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
    aarch64-windows) classifier=windows-arm64; arch=aarch64 ;;
    x86_64-windows) classifier=windows-x86_64; arch=x86_64 ;;
    *) exit 2 ;;
esac
if [[ $target == *-macos ]]; then
    [[ $(uname -s) == Darwin && $(uname -m) == arm64 ]]
elif [[ $target == *-windows ]]; then
    [[ $(clang -dumpmachine) == "$arch-w64-windows-gnu" ]]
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
cxx=c++
library_prefix=lib
library_directory=lib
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
elif [[ $target == *-windows ]]; then
    jni_os=win32
    suffix=dll
    cxx=clang++
    library_prefix=
    library_directory=bin
    link_flags=(-shared -static-libgcc -static-libstdc++ '-Wl,--no-insert-timestamp')
    module_flags=('-Wl,--no-undefined')
    source_include=(-idirafter "$src")
    configure_flags=(--target-os=mingw32 --arch="$arch" --enable-cross-compile
        --cc=clang --cxx=clang++ --ar=llvm-ar --ranlib=llvm-ranlib --strip=llvm-strip
        --disable-pthreads --enable-w32threads --pkg-config-flags=--static
        '--extra-ldflags=-Wl,--no-insert-timestamp')
    SOURCE_DATE_EPOCH=$(awk -F '\t' '$1=="tools/idea" { print $4 }' "$root/locks/projects.tsv")
    export SOURCE_DATE_EPOCH LC_ALL=C TZ=UTC
    aom_arch=$arch
    if [[ $arch == aarch64 ]]; then aom_arch=arm64; fi
    mkdir "$work/aom"
    tar -xf "$inputs/windows/libaom-3.15.3.tar.gz" -C "$work/aom" --strip-components=1
    cmake -S "$work/aom" -B "$work/aom-build" -GNinja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
        "-DCMAKE_C_FLAGS=-ffile-prefix-map=$(cygpath -m "$work")=/aosstudio/ffmpeg" \
        -DCMAKE_INSTALL_PREFIX="$work/aom-install" -DAOM_TARGET_CPU="$aom_arch" \
        -DENABLE_NASM=ON -DCONFIG_AV1_ENCODER=0 -DENABLE_DOCS=OFF -DENABLE_EXAMPLES=OFF \
        -DENABLE_TESTS=OFF -DENABLE_TOOLS=OFF
    cmake --build "$work/aom-build" --parallel "${BUILD_JOBS:-4}"
    cmake --install "$work/aom-build"
    export PKG_CONFIG_LIBDIR="$work/aom-install/lib/pkgconfig"
fi

(
    cd -- "$src"
    ./configure --prefix=/aosstudio/ffmpeg --disable-autodetect --disable-programs --disable-doc \
        --disable-network --disable-debug --enable-version3 --enable-shared --disable-static \
        --disable-everything --enable-pic --enable-pthreads --enable-libaom \
        --enable-decoder=libaom_av1,vp8,vp9,vvc,opus --enable-parser=av1,vp8,vp9,vvc,opus \
        "${configure_flags[@]+"${configure_flags[@]}"}"
    if [[ $target == *-windows ]]; then
        # Link libaom's pthread backend without an extra runtime DLL.
        pthread=$(clang -print-file-name=libwinpthread.a)
        test -f "$pthread"
        sed -i -E "s#^(EXTRALIBS-avcodec=.*)#\1 $pthread#" ffbuild/config.mak
        # The compiler sees native paths, while the configure string stays stable.
        flags="-ffile-prefix-map=$(cygpath -m "$work")=/aosstudio/ffmpeg"
        printf '\nCFLAGS += %s\nCXXFLAGS += %s\n' "$flags" "$flags" >> ffbuild/config.mak
    fi
    make -j "${BUILD_JOBS:-4}"
    make install DESTDIR="$work"
)

javacpp="$work/$plugin/javacpp-1.5.12.jar"
classes="$javacpp:$work/$plugin/ffmpeg-7.1.1-1.5.12.jar"
generator="$work/generator"
jni_source="$work/jni"
temp="$work"
separator=:
if [[ $target == *-windows ]]; then
    classes="$(cygpath -m "$javacpp");$(cygpath -m "$work/$plugin/ffmpeg-7.1.1-1.5.12.jar")"
    javacpp=$(cygpath -m "$javacpp")
    generator=$(cygpath -m "$generator")
    jni_source=$(cygpath -m "$jni_source")
    temp=$(cygpath -m "$temp")
    separator=';'
fi
install -m644 "$inputs/javacpp/Generator.java" "$work/Generator.java"
patch -t -N -F 0 -d "$work" -p1 < "$root/patches/javacpp-stable-method-order.patch"
"$BOOT_JDK/bin/javac" -cp "$javacpp" -d "$generator" "$work/Generator.java"
if [[ $target == aarch64-windows ]]; then
    # JavaCPP 1.5.12 predates https://github.com/bytedeco/javacpp/pull/813.
    install -D -m644 "$inputs/windows/windows-arm64.properties" \
        "$work/generator/org/bytedeco/javacpp/properties/windows-arm64.properties"
fi
builder=("$BOOT_JDK/bin/java" "-Djava.io.tmpdir=$temp" -cp "$generator$separator$classes"
    org.bytedeco.javacpp.tools.Builder -classpath "$classes" -nocompile)
"${builder[@]}" \
    -d "$jni_source" org.bytedeco.ffmpeg.global.avutil org.bytedeco.ffmpeg.global.avcodec \
    org.bytedeco.ffmpeg.global.swscale org.bytedeco.ffmpeg.global.swresample \
    'org.bytedeco.ffmpeg.avutil.*' 'org.bytedeco.ffmpeg.avcodec.*' \
    'org.bytedeco.ffmpeg.swscale.*' 'org.bytedeco.ffmpeg.swresample.*'
# The standalone library needs JNI_OnLoad. The support object in each FFmpeg binding uses JNI_OnLoad_jnijavacpp.
standalone="$work/jni/standalone/jnijavacpp.cpp"
"${builder[@]}" -d "$jni_source/standalone" -o jnijavacpp org.bytedeco.javacpp.Pointer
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
if [[ $target == *-windows ]]; then
    jni=(-I"$(cygpath -m "$BOOT_JDK/include")" -I"$(cygpath -m "$BOOT_JDK/include/win32")"
        "-ffile-prefix-map=$temp=/aosstudio/ffmpeg")
fi
object="$work/jni/jnijavacpp.o"
"$cxx" -O2 -std=c++17 -fPIC "${compiler_flags[@]+"${compiler_flags[@]}"}" \
    "${jni[@]}" -c "$work/jni/jnijavacpp.cpp" -o "$object"
link_jni_library() {
    local filename=$1
    shift
    local install_name=()
    if [[ $suffix == dylib ]]; then
        install_name=(-install_name "@rpath/$filename")
    fi
    "$cxx" -O2 -std=c++17 -fPIC "${compiler_flags[@]+"${compiler_flags[@]}"}" \
        "${link_flags[@]}" "${install_name[@]+"${install_name[@]}"}" "${jni[@]}" \
        "$@" -o "$prefix/$library_directory/$filename"
}

link_jni_library "${library_prefix}jnijavacpp.$suffix" "$standalone"
for module in avutil avcodec swscale swresample; do
    link_jni_library "${library_prefix}jni$module.$suffix" -I"$prefix/include" "${source_include[@]}" \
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
            elif [[ $suffix == dll ]]; then
                libraries=(avcodec-61.dll avutil-59.dll swresample-5.dll swscale-8.dll)
            else
                libraries=(libavcodec.so.61 libavutil.so.59 libswresample.so.5 libswscale.so.8)
            fi
            libraries+=("${library_prefix}jniavcodec.$suffix" "${library_prefix}jniavutil.$suffix"
                "${library_prefix}jniswresample.$suffix" "${library_prefix}jniswscale.$suffix") ;;
        javacpp)
            jar="javacpp-1.5.12-$classifier.jar"
            libraries=("${library_prefix}jnijavacpp.$suffix") ;;
    esac
    jar_tree="$work/$component-jar"
    resources="$jar_tree/org/bytedeco/$component/$classifier"
    mkdir -p -- "$resources"
    for library in "${libraries[@]}"; do
        install -m644 "$prefix/$library_directory/$library" "$resources/$library"
    done
    if [[ $target == aarch64-windows && $component == javacpp ]]; then
        install -D -m644 "$inputs/windows/windows-arm64.properties" \
            "$jar_tree/org/bytedeco/javacpp/properties/windows-arm64.properties"
    fi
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
if [[ $target == *-macos || $target == *-windows ]]; then
    install -m 644 "$work/aom/LICENSE" "$out/notices/libaom-LICENSE"
    install -m 644 "$work/aom/PATENTS" "$out/notices/libaom-PATENTS"
fi
if [[ $target == *-windows ]]; then
    install -m644 "$inputs/windows/javacpp-LICENSE.txt" "$out/notices/javacpp-LICENSE.txt"
fi
