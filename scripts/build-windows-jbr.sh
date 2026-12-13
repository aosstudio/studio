#!/usr/bin/env bash
set -euo pipefail
umask 022
export LC_ALL=C TZ=UTC VSLANG=1033

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing Windows host triplet}
source_archive=$(realpath -e -- "${2:?Missing locked JBR source archive}")
boot_archive=$(realpath -e -- "${3:?Missing locked Boot JDK archive}")
work=$(realpath -m -- "${4:?Missing JBR work directory}")
case "$target:$(uname -s)" in
    x86_64-windows:MSYS* | x86_64-windows:MINGW* | x86_64-windows:UCRT* | \
    aarch64-windows:MSYS* | aarch64-windows:MINGW* | aarch64-windows:UCRT*) ;;
    *) printf 'Host environment does not match %s\n' "$target" >&2; exit 2 ;;
esac
arch=${target%-windows}
read -r boot_sha boot_url < <(awk -F '\t' -v target="$target" '$1 == target { print $2, $3 }' "$root/locks/windows-boot-jdk.tsv")
test "${boot_archive##*/}" = "${boot_url##*/}"
source_sha=$(awk -v file="source/${source_archive##*/}" '$2 == file && $2 ~ /^source\/jbr-/ { print $1 }' "$root/locks/inputs.sha256")
printf '%s  %s\n' "$source_sha" "$source_archive" "$boot_sha" "$boot_archive" | sha256sum --check --strict

mkdir -p "$work"/{source,build,tmp}
export TMPDIR="$work/tmp" TEMP TMP
TEMP=$(cygpath -w "$TMPDIR")
TMP=$TEMP
if [[ ! -f $work/source/configure ]]; then
    tar -xzf "$source_archive" --strip-components=1 -C "$work/source"
fi
if [[ ! -f $work/boot/bin/javac.exe ]]; then
    unpacked=$(mktemp -d "$work/.boot.XXXXXXXX")
    if [[ $boot_archive == *.zip ]]; then
        unzip -q "$boot_archive" -d "$unpacked"
        boot=("$unpacked"/jdk-*)
    else
        tar -xzf "$boot_archive" -C "$unpacked"
        boot=("$unpacked"/jbrsdk-*)
    fi
    test -f "${boot[0]}/bin/javac.exe"
    mv -- "${boot[0]}" "$work/boot"
    rmdir -- "$unpacked"
fi

epoch=$(awk -F '\t' '$1 == "tools/idea" { print $4 }' "$root/locks/projects.tsv")
export SOURCE_DATE_EPOCH="$epoch"
cd -- "$work/build"
if [[ ! -f spec.gmk ]]; then
    bash "$work/source/configure" --build="$arch-pc-mingw32" --openjdk-target="$arch-pc-mingw32" \
        --with-boot-jdk="$work/boot" --with-toolchain-version=2026 \
        --with-debug-level=release --with-native-debug-symbols=none --disable-cds-archive \
        --disable-warnings-as-errors --disable-javac-server --without-version-pre \
        --with-version-opt=aosstudio --with-vendor-name="JetBrains s.r.o." \
        --with-source-date="$epoch" --with-build-user=aosstudio
fi
grep -E "^OPENJDK_TARGET_CPU[[:space:]]*:=[[:space:]]*$arch$" spec.gmk
env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL make JOBS="${BUILD_JOBS:-4}" jdk-image
images/jdk/bin/java.exe -version
