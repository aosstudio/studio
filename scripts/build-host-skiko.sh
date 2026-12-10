#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing musl host triplet}
inputs=$(realpath -e -- "${2:?Missing verified inputs}")
out=$(realpath -e -- "${3:?Missing native output directory}")
[[ $target == "$(uname -m)"-linux-musl ]]
jobs=${BUILD_JOBS:-4}

skia_args=()
graphics=(gl)
case $target in
    x86_64-linux-musl) arch=x64 ;;
    aarch64-linux-musl)
        arch=arm64
        skia_args+=('skia_gl_standard="gles"' 'skia_use_egl=true')
        graphics+=(egl) ;;
    *) exit 2 ;;
esac

work=$(mktemp -d "$out/.skiko.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
skia="$work/skia"
src="$work/skiko/skiko/src"
objects="$work/objects"
mkdir -p -- "$skia" "$work/skiko" "$objects"
tar -xzf "$inputs/skia-m150.tar.gz" -C "$skia" --strip-components=1
tar -xzf "$inputs/skiko-0.150.1.tar.gz" -C "$work/skiko" --strip-components=1
patch --batch --fuzz=0 -d "$work/skiko" -p1 < "$root/patches/skiko-musl-system-icu.patch"

install -Dm644 "$inputs/wuffs/wuffs-v0.3.c" "$skia/third_party/externals/wuffs/release/c/wuffs-v0.3.c"
install -Dm644 "$inputs/vma/vk_mem_alloc.h" "$skia/third_party/externals/vulkanmemoryallocator/include/vk_mem_alloc.h"
prefix_map="-ffile-prefix-map=$work=/aosstudio/skiko"
build="$skia/out/Release-linux-$arch"
mkdir -p -- "$build"
(
    cd -- "$skia"
    gn gen "$build" --args="cc=\"clang\" cxx=\"clang++\" is_official_build=true is_debug=false
        target_cpu=\"$arch\" skia_enable_skottie=true skia_use_vulkan=true
        skia_use_piex=false skia_use_dng_sdk=false extra_cflags=[\"$prefix_map\"] ${skia_args[*]}"
    # GN can install Samurai on Alpine. Use Ninja directly for Skia's generated graph.
    /usr/lib/ninja-build/bin/ninja -C "$build" -j "$jobs" \
        skia skottie skparagraph skshaper modules/svg:svg
)

read -r -a headers <<< "$(pkg-config --cflags dbus-1 fontconfig harfbuzz icu-uc)"
compiler=(
    clang++ -std=c++20 -O3 -DNDEBUG -fPIC -fno-rtti -fno-exceptions -fvisibility=hidden
    -fvisibility-inlines-hidden "$prefix_map"
    -DGL_GLEXT_PROTOTYPES -DSK_BUILD_FOR_LINUX -DSK_GL -DSK_GANESH -DSK_SUPPORT_GPU=1
    -DSK_ALLOW_STATIC_GLOBAL_INITIALIZERS=1 -DSK_FORCE_DISTANCE_FIELD_TEXT=0 -DSK_GAMMA_APPLY_TO_A8
    -DSK_GAMMA_SRGB -DSK_SCALAR_TO_FLOAT_EXCLUDED -DSK_SHAPER_HARFBUZZ_AVAILABLE
    -DSK_SHAPER_UNICODE_AVAILABLE -DSK_UNICODE_AVAILABLE -DSK_SUPPORT_OPENCL=0
    -I"$BOOT_JDK/include" -I"$BOOT_JDK/include/linux" -I"$skia" -I"$skia/third_party/icu"
    -I"$skia/include" -I"$skia/include/core" -I"$skia/include/gpu" -I"$skia/include/effects"
    -I"$skia/include/pathops" -I"$skia/include/utils" -I"$skia/include/codec" -I"$skia/include/svg"
    -I"$skia/modules/jsonreader" -I"$skia/modules/skottie/include" -I"$skia/modules/skparagraph/include"
    -I"$skia/modules/skshaper/include" -I"$skia/modules/skunicode/include" -I"$skia/modules/sksg/include"
    -I"$skia/modules/svg/include" -I"$src/awtMain/cpp/include" -I"$src/jvmMain/cpp/common"
    -I"$src/jvmMain/cpp/include" -I"$src/commonMain/cpp/common/include" "${headers[@]}"
)
find "$src/commonMain/cpp/common" "$src/jvmMain/cpp/common" "$src/awtMain/cpp/linux" "$src/jvmTest/cpp" \
    -type f \( -name '*.cc' -o -name '*.cpp' \) -print0 | sort -z |
    while IFS= read -r -d '' source; do
        relative=${source#"$src/"}
        printf '%s\0' -o "$objects/${relative//\//_}.o" -c "$source"
    done | xargs -0 -r -P "$jobs" -n4 "${compiler[@]}"

read -r -a libs <<< "$(pkg-config --libs fontconfig freetype2 harfbuzz icu-uc icu-i18n expat libpng \
    libjpeg libwebp libwebpdemux libwebpmux zlib dbus-1 "${graphics[@]}" x11 xrandr)"
library="$out/libskiko-linux-$arch.so"
clang++ -shared -Wl,-z,defs,-z,relro,-z,now -o "$library" \
    "$objects"/*.o -Wl,--start-group "$build"/*.a -Wl,--end-group "${libs[@]}" -ldl -pthread
strip --strip-unneeded "$library"

install -Dm644 "$skia/LICENSE" "$out/licenses/skia/LICENSE"
install -Dm644 "$work/skiko/LICENSE" "$out/licenses/skiko/LICENSE"
install -Dm644 "$work/skiko/NOTICE" "$out/licenses/skiko/NOTICE"
install -Dm644 "$inputs/wuffs/LICENSE" "$out/licenses/wuffs/LICENSE"
install -Dm644 "$inputs/vma/LICENSE" "$out/licenses/vulkan-memory-allocator/LICENSE"
