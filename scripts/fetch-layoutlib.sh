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

archive=prebuilts-studio-layoutlib.tar.gz
if [[ ! -f $input/layoutlib/$archive ]]; then
    repo=https://android.googlesource.com/platform/prebuilts/studio/layoutlib
    revision=6903b3c1e61f18a3b89e1782be3fed20d8305196
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
    git init --bare --quiet "$scratch/git"
    git -C "$scratch/git" -c protocol.allow=never -c protocol.https.allow=always \
        fetch --quiet --depth=1 --no-tags --no-write-fetch-head "$repo" "$revision"
    git -C "$scratch/git" archive --format=tar "$revision" -- \
        BUILD build.prop data/BUILD data/fonts data/framework_res.jar data/hyphen-data/BUILD \
        data/icu data/keyboards data/layoutlib-extensions.jar data/layoutlib.jar data/linux \
        data/mac/BUILD data/mac-arm/BUILD data/win/BUILD licenses/icu licenses/layoutlib.jar.txt licenses/linux |
        gzip -1n > "$scratch/$archive"
fi

font_repo=https://android.googlesource.com/platform/external/noto-fonts
font_revision=ccb4a70ee63245e2f48b15d188e408427bc8616d
while read -r filename origin; do
    if [[ ! -f $input/layoutlib/$filename ]]; then
        curl --fail --silent --show-error --retry 4 --connect-timeout 30 \
            --proto '=https' "$font_repo/+/$font_revision/$origin?format=TEXT" |
            base64 -d > "$scratch/$filename"
    fi
done <<'EOF'
emoji-compat.LICENSE_OFL emoji-compat/LICENSE_OFL
emoji-compat.LICENSE_UNICODE emoji-compat/LICENSE_UNICODE
notosanshanifirohingya.NOTICE notosanshanifirohingya/NOTICE
EOF

while read -r digest path; do
    [[ $path == layoutlib/* ]] || continue
    filename=${path##*/}
    if [[ -f $scratch/$filename ]]; then
        printf '%s  %s\n' "$digest" "$scratch/$filename" | sha256sum --check --strict
        mv -- "$scratch/$filename" "$input/$path"
    else
        printf '%s  %s\n' "$digest" "$input/$path" | sha256sum --check --strict
    fi
done < "$root/locks/inputs.sha256"
