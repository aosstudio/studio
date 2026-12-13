#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing Windows host triplet}
inputs=$(realpath -e -- "${2:?Missing verified inputs}")
shared=$(realpath -e -- "${3:?Missing shared IDE archive}")
jbr=$(realpath -e -- "${4:?Missing native JBR image}")
work=$(realpath -m -- "${5:?Missing Studio work directory}")
archive=$(realpath -m -- "${6:?Missing Studio output archive}")
mkdir -p "$work/shared"
if [[ $target == x86_64-windows ]]; then
    runtime="$inputs/windows/layoutlib-runtime-17.0.4-win.jar"
    package="$inputs/layoutlib-windows"
    for dll in layoutlib_jni.dll libandroid_runtime.dll; do
        unzip -p "$runtime" "data/win/lib64/$dll" > "$package/$dll"
        unzip -p "$runtime" "licenses/win/$dll.txt" > "$package/$dll.txt"
    done
fi
bash "$root/scripts/build-host-natives.sh" "$target" "$inputs" "$work/native"
bash "$root/scripts/build-host-ffmpeg.sh" "$target" "$inputs" "$shared" "$work/native"
tar --zstd -xf "$shared" -C "$work/shared"
"${PYTHON:-python}" "$root/scripts/stage-windows-variant.py" "$target" "$work/shared/AOSStudio" \
    "$work/native" "$inputs/distdir" "$inputs" "$jbr" "$work/AOSStudio"
rm -rf -- "$work/shared"
bash "$root/scripts/package.sh" studio-windows "$work" "$archive"
sha256sum "$archive"
