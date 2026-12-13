#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
component=${1:?Supply native or common}
destination=$(realpath -m -- "${2:?Supply a new AOSP source directory}")
reference=${3:-}
locks=("$root/locks/layoutlib-native-x86_64-linux-gnu.tsv")
case "$component" in
    native|windows-arm64) ;;
    common) locks+=("$root/locks/layoutlib-common-source.tsv") ;;
    *) exit 2 ;;
esac
if [[ -n $reference ]]; then
    reference=$(realpath -e -- "$reference")
fi
test ! -e "$destination"
mkdir -p -- "$(dirname -- "$destination")"
case $(findmnt -no FSTYPE -T "$(dirname -- "$destination")") in tmpfs|ramfs) exit 2 ;; esac
work=$(mktemp -d "${destination}.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir -p -- "$work/source"

export PYTHONPATH="$root/build-common/python" PYTHONDONTWRITEBYTECODE=1

# The common lock extends or replaces individual native source selections.
awk -F '\t' '{ projects[$1]=$0 } END { for (project in projects) print projects[project] }' \
    "${locks[@]}" | LC_ALL=C sort > "$work/projects.tsv"
while IFS=$'\t' read -r project repository revision selection; do
    [[ $project =~ ^[a-zA-Z0-9._/-]+$ && $project != /* && /$project/ != */../* ]]
    [[ $repository =~ ^[a-zA-Z0-9._/-]+$ && $repository != /* && /$repository/ != */../* ]]
    [[ $revision =~ ^[a-f0-9]{40}$ ]]
    read -r -a members <<< "$selection"
    options=()
    if [[ -n $reference ]]; then
        options=(--reference "$reference/$project")
    fi
    printf 'Export %s at %s\n' "$project" "$revision"
    "${PYTHON:-python3}" -m build_common.git_source "${options[@]}" \
        "https://android.googlesource.com/$repository" "$revision" "$work/source/$project" \
        -- "${members[@]}"
done < "$work/projects.tsv"

(
    cd -- "$work/source"
    ln -s build/soong/root.bp Android.bp
    ln -s build/soong/bootstrap.bash bootstrap.bash
    for entry in CleanSpec.mk buildspec.mk.default core envsetup.sh target tools; do
        ln -s "make/$entry" "build/$entry"
    done
    test ! -e external/dng_sdk
    patch --batch --forward --fuzz=0 -p1 < "$root/patches/layoutlib-linux-without-dng.patch"
)
if [[ $component == windows-arm64 ]]; then
    read -r digest url < <(awk -F '\t' '$1 == "layoutlib-windows-arm64" { print $2, $3 }' "$root/locks/windows-llvm.tsv")
    archive="$(dirname -- "$destination")/${url##*/}"
    "${PYTHON:-python3}" -c 'import sys; from pathlib import Path; from build_common.fetch import fetch_verified; fetch_verified(Path(sys.argv[1]), sys.argv[2], sys.argv[3])' \
        "$archive" "$url" "$digest"
    llvm="$work/source/prebuilts/llvm-mingw"
    mkdir -p "$llvm"
    tar -xf "$archive" --strip-components=1 -C "$llvm"
    sysroot="$llvm/aarch64-w64-mingw32"
    # Layoutlib uses the existing AOSP input-event constants on Windows too.
    install -D -m644 "$work/source/bionic/libc/kernel/uapi/linux/input-event-codes.h" \
        "$sysroot/include/linux/input-event-codes.h"
    clang="$work/source/prebuilts/clang/host/linux-x86/clang-r596125"
    triple=aarch64-w64-windows-gnu
    mkdir -p "$clang/include/$triple" "$clang/lib/$triple"
    cp -a -- "$sysroot/include/c++" "$clang/include/$triple/"
    cp -a -- "$sysroot/lib/"{libc++,libc++abi,libunwind}.a "$clang/lib/$triple/"
    mingw="$work/source/prebuilts/gcc/linux-x86/host/x86_64-w64-mingw32-4.8"
    install -D -m644 "$sysroot/lib/libwinpthread.a" \
        "$mingw/aarch64-w64-mingw32/lib/libwinpthread.a"
    install -D -m644 "$sysroot/share/mingw32/COPYING.winpthreads.txt" \
        "$mingw/licenses/llvm-mingw-20261202/COPYING.winpthreads.txt"
    patch --batch --forward --fuzz=0 -p1 -d "$work/source" < "$root/patches/layoutlib-windows-arm64.patch"
fi
mv -T -- "$work/source" "$destination"
