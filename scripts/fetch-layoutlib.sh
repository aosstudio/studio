#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
input=$(realpath -m -- "${1:-$root/out/inputs}")
mkdir -p -- "$input/layoutlib"
case $(findmnt -no FSTYPE -T "$input") in
    tmpfs|ramfs) printf 'Use a disk-backed workspace for Layoutlib.\n' >&2; exit 2 ;;
esac
scratch=$(mktemp -d "$input/.layoutlib.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

archive=layoutlib-java-resources.tar.gz
if [[ ! -f $input/layoutlib/$archive ]]; then
    repo=https://android.googlesource.com/platform/prebuilts/studio/layoutlib
    revision=6903b3c1e61f18a3b89e1782be3fed20d8305196
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
    git init --bare --quiet "$scratch/git"
    git -C "$scratch/git" -c protocol.allow=never -c protocol.https.allow=always \
        fetch --quiet --depth=1 --no-tags --no-write-fetch-head "$repo" "$revision"
    # Keep the platform BUILD files for Bazel and exclude the prebuilt host libraries.
    git -C "$scratch/git" archive --format=tar "$revision" -- \
        BUILD build.prop data/BUILD data/fonts data/framework_res.jar data/hyphen-data/BUILD \
        data/icu data/keyboards data/layoutlib-extensions.jar data/layoutlib.jar data/linux/BUILD \
        data/mac/BUILD data/mac-arm/BUILD data/win/BUILD licenses/icu licenses/layoutlib.jar.txt |
        gzip -1n > "$scratch/$archive"
fi

if [[ -f $scratch/$archive ]]; then
    awk -v path="layoutlib/$archive" -v source="$scratch/$archive" '$2 == path { print $1 "  " source }' \
        "$root/locks/inputs.sha256" | sha256sum --check --strict
    mv -- "$scratch/$archive" "$input/layoutlib/$archive"
fi
