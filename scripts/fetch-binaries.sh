#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
input=$(realpath -m -- "${1:-$root/out/inputs}")
mkdir -p -- "$input"
scratch=$(mktemp -d "$input/.binaries.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

download() {
    local path=$1 url=$2 digest
    digest=$(awk -v path="$path" '$2 == path { print $1 }' "$root/locks/inputs.sha256")
    [[ $digest =~ ^[a-f0-9]{64}$ && $url == https://* ]]
    if [[ ! -f $input/$path ]]; then
        printf 'Fetch %s\n' "$url"
        curl --fail --silent --show-error --location --retry 4 --connect-timeout 30 \
            --proto '=https' --proto-redir '=https' --output "$scratch/download" -- "$url"
        printf '%s  %s\n' "$digest" "$scratch/download" | sha256sum --check --strict
        mkdir -p -- "$input/$(dirname -- "$path")"
        mv -- "$scratch/download" "$input/$path"
    else
        printf '%s  %s\n' "$digest" "$input/$path" | sha256sum --check --strict
    fi
}

for version in 9.1.0 9.3.0; do
    filename="bazel_nojdk-$version-linux-x86_64"
    download "bazel/$filename" "https://github.com/bazelbuild/bazel/releases/download/$version/$filename"
    chmod +x -- "$input/bazel/$filename"
done

while IFS=$'\t' read -r repo filename digest url; do
    expected=$(awk -v path="release/$filename" '$2 == path { print $1 }' "$root/locks/inputs.sha256")
    [[ $digest == "sha256:$expected" && $url == "https://github.com/aosstudio/$repo/releases/download/"* ]]
    download "release/$filename" "$url"
done < "$root/locks/releases.tsv"

while IFS=$'\t' read -r path archive_path; do
    [[ $path == ubuntu/* && $archive_path == pool/* ]]
    download "$path" "https://archive.ubuntu.com/ubuntu/$archive_path"
done < "$root/locks/ubuntu-downloads.tsv"
