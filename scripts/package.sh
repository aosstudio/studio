#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
component=${1:?Expected jbr, intellij or studio}
run=${2:?Expected a build run}
archive=${3:?Expected an output archive}
epoch=$(awk -F '\t' '$1=="tools/idea" { print $4 }' "$root/locks/projects.tsv")
[[ $epoch =~ ^[0-9]+$ ]]

options=()
case $component in
    jbr)
        member=jbr/images/jdk
        options+=(--exclude=jbr/images/jdk/lib/src.zip)
        ;;
    intellij) member=checkout/prebuilts/studio/intellij-sdk ;;
    studio)
        member=AOSStudio
        for component in sdk ndk emulator system-images avds; do
            path="$run/$member/$component"
            if [[ -e $path || -L $path ]]; then
                printf 'Unexpected component in the IDE archive %s\n' "$path" >&2
                exit 1
            fi
        done
        ;;
    *) exit 2 ;;
esac

mkdir -p -- "$(dirname -- "$archive")"
temporary=$(mktemp "${archive}.XXXXXXXX")
trap 'rm -f -- "$temporary"' EXIT
tar --format=gnu --sort=name --mtime="@$epoch" --owner=0 --group=0 --numeric-owner \
    --mode='u+rwX,go=rX' "${options[@]}" -C "$run" -cf - "$member" |
    zstd -q -f -T2 -o "$temporary"
chmod 644 -- "$temporary"
mv -f -- "$temporary" "$archive"
