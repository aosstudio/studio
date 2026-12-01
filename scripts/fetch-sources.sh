#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
input=$(realpath -m -- "${1:-$root/out/inputs}")
mkdir -p -- "$input/source"
case $(findmnt -no FSTYPE -T "$input") in
    tmpfs|ramfs) printf 'Use a disk-backed workspace for Studio sources.\n' >&2; exit 2 ;;
esac
scratch=$(mktemp -d "$input/.sources.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

expect_digest() {
    digest=$(awk -v filename="source/$1" '$2 == filename { print $1 }' "$root/locks/inputs.sha256")
    if [[ ! $digest =~ ^[0-9a-f]{64}$ ]]; then
        printf 'Missing or invalid source digest for %s\n' "$1" >&2
        return 1
    fi
}

verify_archive() {
    printf '%s  %s\n' "$digest" "$1" | sha256sum --check --strict
}

# Restrict public source fetches to HTTPS, including after Git URL rewriting.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
while IFS=$'\t' read -r path commit url epoch archive; do
    [[ $commit =~ ^[0-9a-f]{40}$ && $epoch =~ ^[0-9]+$ ]]
    [[ $url == https://android.googlesource.com/platform/* && $archive =~ ^[a-z0-9-]+$ ]]
    filename="$archive.tar.gz"
    destination="$input/source/$filename"
    expect_digest "$filename"
    if [[ ! -f $destination ]]; then
        printf 'Fetch %s at %s\n' "$path" "$commit"
        repo="$scratch/$archive.git"
        git init --bare --quiet "$repo"
        git -C "$repo" -c protocol.allow=never -c protocol.https.allow=always \
            fetch --quiet --depth=1 --no-tags --no-write-fetch-head "$url" "$commit"
        git -C "$repo" archive --format=tar "$commit" | gzip -1n > "$scratch/$filename"
        verify_archive "$scratch/$filename"
        mv -- "$scratch/$filename" "$destination"
        rm -rf -- "$repo"
    else
        verify_archive "$destination"
    fi
done < "$root/locks/projects.tsv"

jbr_revision=4af5e1194b7f34a396bd56f25eef17624eb60400
filename="jbr-$jbr_revision.tar.gz"
destination="$input/source/$filename"
expect_digest "$filename"
if [[ ! -f $destination ]]; then
    curl --fail --silent --show-error --location --retry 4 --retry-all-errors \
        --proto '=https' --proto-redir '=https' --output "$scratch/$filename" \
        "https://codeload.github.com/JetBrains/JetBrainsRuntime/tar.gz/$jbr_revision"
    verify_archive "$scratch/$filename"
    mv -- "$scratch/$filename" "$destination"
else
    verify_archive "$destination"
fi
