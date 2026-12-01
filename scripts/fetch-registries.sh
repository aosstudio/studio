#!/usr/bin/env bash
set -euo pipefail
umask 022
export LC_ALL=C

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
input=$(realpath -m -- "${1:-$root/out/inputs}")
file=registries/registries.tar
digest=$(awk -v file="$file" '$2 == file { print $1 }' "$root/locks/inputs.sha256")
[[ $digest =~ ^[a-f0-9]{64}$ ]]
if [[ -f $input/$file ]]; then
    printf '%s  %s\n' "$digest" "$input/$file" | sha256sum --check --strict
    exit
fi

mkdir -p -- "$input/registries"
case $(findmnt -no FSTYPE -T "$input") in
    tmpfs|ramfs) printf 'Use a disk-backed workspace for Bazel registries.\n' >&2; exit 2 ;;
esac
scratch=$(mktemp -d "$input/.registries.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

repo=https://github.com/bazelbuild/bazel-central-registry.git
revision=562a07ae9f79fd419cba4afa86cc937705be466a
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
git init --bare --quiet "$scratch/git"
git -C "$scratch/git" -c protocol.allow=never -c protocol.https.allow=always \
    fetch --quiet --depth=1 --no-tags --no-write-fetch-head "$repo" "$revision"

mkdir -p -- "$scratch/upstream" "$scratch/tree"
mapfile -t files < <(cut -f2 "$root/locks/bcr-files.tsv" | sort -u)
git -C "$scratch/git" archive --format=tar "$revision" -- "${files[@]}" |
    tar -xf - -C "$scratch/upstream"
while IFS=$'\t' read -r destination origin; do
    install -Dm 644 -- "$scratch/upstream/$origin" "$scratch/tree/$destination"
done < "$root/locks/bcr-files.tsv"

tar --format=gnu --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
    -C "$scratch/tree" -cf "$scratch/registries.tar" bcr-patches registry-adt registry-idea
printf '%s  %s\n' "$digest" "$scratch/registries.tar" | sha256sum --check --strict
mv -- "$scratch/registries.tar" "$input/$file"
