#!/usr/bin/env bash
set -euo pipefail

archive=${1:?Missing Studio Nightly archive}
host=${archive##*/}
host=${host#aosstudio-}
host=${host%.tar.zst}
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

app=AOSStudio
descriptor=$app/product-info.json
case $host in
    *-linux-*) os=Linux; launcher=$app/bin/aosstudio; java=$app/jbr/bin/java ;;
    *-windows) os=Windows; launcher=$app/bin/aosstudio.exe; java=$app/jbr/bin/java.exe ;;
    *-macos)
        os=macOS
        app=AOSStudio.app/Contents
        descriptor=$app/Resources/product-info.json
        launcher=$app/MacOS/aosstudio
        java=$app/jbr/Contents/Home/bin/java
        ;;
    *) echo "Unexpected Studio archive: $archive" >&2; exit 1 ;;
esac
arch=${host%%-*}
if [[ $arch == x86_64 ]]; then arch=amd64; fi

tar --zstd -xf "$archive" -C "$work" -- "$descriptor" "$launcher" "$java"
jq -e --slurpfile branding "$root/assets/branding.json" --arg os "$os" --arg arch "$arch" '
    .name == "AOSStudio" and .version == $branding[0].version and
    any(.customProperties[]; .key == "source.upstream.release" and .value == $branding[0].upstreamRelease) and
    (.launch | length == 1) and .launch[0].os == $os and .launch[0].arch == $arch
' "$work/$descriptor" >/dev/null || {
    echo "Unexpected Studio version or host in $archive" >&2
    exit 1
}
PYTHONPATH="$root/build-common/python" python3 -m build_common.native "$host" "$work" "$work/$launcher" "$work/$java"
