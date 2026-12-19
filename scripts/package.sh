#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
component=${1:?Supply the component to package}
run=${2:?Expected a build run}
archive=${3:?Expected an output archive}
layoutlib_native=${4:-}
epoch=$(awk -F '\t' '$1=="tools/idea" { print $4 }' "$root/locks/projects.tsv")

tar=tar
if [[ $(uname -s) == Darwin ]]; then tar=gtar; fi
options=()
extra_members=()
case $component in
    jbr)
        member=jbr/images/jdk
        options+=(--exclude=jbr/images/jdk/lib/src.zip)
        ;;
    intellij) member=checkout/prebuilts/studio/intellij-sdk ;;
    layoutlib-common|layoutlib-native)
        member=${component#layoutlib-}
        read -r epoch < "$root/locks/layoutlib-source-date-epoch"
        ;;
    layoutlib-windows-arm64)
        member=$component
        read -r epoch < "$root/locks/layoutlib-source-date-epoch"
        ;;
    layoutlib-macos)
        member=aarch64-macos
        extra_members=(x86_64-macos)
        read -r epoch < "$root/locks/layoutlib-source-date-epoch"
        ;;
    studio-macos)
        member=AOSStudio.app
        test -x "$run/$member/Contents/MacOS/aosstudio"
        test -x "$run/$member/Contents/jbr/Contents/Home/bin/java"
        ;;
    studio|studio-shared|studio-windows)
        member=AOSStudio
        for bundled in sdk ndk emulator system-images avds; do
            path="$run/$member/$bundled"
            if [[ -e $path || -L $path ]]; then
                printf 'Unexpected component in the IDE archive %s\n' "$path" >&2
                exit 1
            fi
        done
        # Old assembled trees can still contain the upstream DNG-linked Layoutlib pair.
        layoutlib=AOSStudio/plugins/design-tools
        if [[ $component == studio-windows ]]; then
            test -s "$run/$member/bin/aosstudio.exe"
            test -s "$run/$member/jbr/bin/java.exe"
            for library in layoutlib_jni.dll libandroid_runtime.dll; do
                test -s "$run/$layoutlib/resources/layoutlib/data/win/lib64/$library"
                test -s "$run/$layoutlib/licenses/$library.txt"
            done
        elif [[ $component == studio && -n $layoutlib_native ]]; then
            for library in layoutlib_jni.so libandroid_runtime.so; do
                cmp -- "$layoutlib_native/$library" "$run/$layoutlib/resources/layoutlib/data/linux/lib64/$library"
                cmp -- "$layoutlib_native/$library.txt" "$run/$layoutlib/licenses/$library.txt"
            done
        else
            options+=(
                --exclude="$layoutlib/resources/layoutlib/data/linux/lib64/"{layoutlib_jni.so,libandroid_runtime.so}
                --exclude="$layoutlib/licenses/"{layoutlib_jni.so,libandroid_runtime.so}.txt
            )
        fi
        if [[ $component == studio-shared ]]; then
            options+=(--exclude=AOSStudio/jbr --exclude=AOSStudio/plugins/android-ndk)
        fi
        ;;
    *) exit 2 ;;
esac
[[ $epoch =~ ^[0-9]+$ ]]

mkdir -p -- "$(dirname -- "$archive")"
temporary=$(mktemp "${archive}.XXXXXXXX")
trap 'rm -f -- "$temporary"' EXIT
"$tar" --format=gnu --sort=name --mtime="@$epoch" --owner=0 --group=0 --numeric-owner \
    --mode='u+rwX,go=rX' "${options[@]+"${options[@]}"}" -C "$run" -cf - "$member" "${extra_members[@]+"${extra_members[@]}"}" |
    zstd -q -f -T2 -o "$temporary"
chmod 644 "$temporary"
mv -f -- "$temporary" "$archive"
