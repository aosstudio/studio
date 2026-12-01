#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
mode=${1:?Expected warm or restore}
case $mode in warm|restore) ;; *) exit 2 ;; esac
group=${2:?Missing input group}
case $group in
    source) prefix='^source/'; fetcher=(bash "$root/scripts/fetch-sources.sh"); media=application/gzip ;;
    bootstrap) prefix='^(bazel|release|ubuntu)/'; fetcher=(bash "$root/scripts/fetch-binaries.sh"); media=application/octet-stream ;;
    layoutlib|registries) prefix="^$group/"; fetcher=(bash "$root/scripts/fetch-$group.sh"); media=application/octet-stream ;;
    maven|toolchains|workspace|overrides)
        prefix="^$group/"; fetcher=(python3 "$root/scripts/fetch-file-set.py" "$group"); media=application/x-tar ;;
    *) exit 2 ;;
esac
input=$(realpath -m -- "${3:-$root/out/inputs}")
mkdir -p -- "$input"
scratch=$(mktemp -d "$input/.input-cache.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

awk -v prefix="$prefix" '$2 ~ prefix { print }' "$root/locks/inputs.sha256" > "$scratch/files.sha256"
test -s "$scratch/files.sha256"
key=$(sha256sum < "$scratch/files.sha256")
package="ghcr.io/${GITHUB_REPOSITORY:?}-build-inputs"
package=${package,,}
ref="$package:$group-${key%% *}"
oras_args=(--registry-config "${STUDIO_GHCR_CONFIG:?}")

if digest=$(oras resolve "${oras_args[@]}" "$ref" 2>"$scratch/resolve.log"); then
    [[ $digest =~ ^sha256:[a-f0-9]{64}$ ]]
    printf 'Restore %s@%s\n' "$package" "$digest"
    oras pull "${oras_args[@]}" -o "$scratch/staged" "$package@$digest"
elif [[ $mode == warm ]] && grep -Eqi 'not found|manifest_unknown|name_unknown' "$scratch/resolve.log"; then
    [[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_EVENT_NAME:-} == workflow_dispatch ]]
    "${fetcher[@]}" "$scratch/staged"
    (
        cd -- "$scratch/staged"
        sha256sum --check --strict "$scratch/files.sha256"
        mapfile -t archives < <(awk -v media="$media" '{ print $2 ":" media }' "$scratch/files.sha256")
        oras push "${oras_args[@]}" --artifact-type "application/vnd.aosstudio.studio.$group.v1" \
            --annotation "org.opencontainers.image.source=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" \
            "$ref" "${archives[@]}"
    )
else
    cat "$scratch/resolve.log" >&2
    exit 1
fi

(cd -- "$scratch/staged" && sha256sum --check --strict "$scratch/files.sha256")
while read -r digest path; do
    if [[ -f $input/$path ]]; then
        printf '%s  %s\n' "$digest" "$input/$path" | sha256sum --check --strict
    else
        mkdir -p -- "$input/$(dirname -- "$path")"
        mv -- "$scratch/staged/$path" "$input/$path"
    fi
    if [[ $path == bazel/* ]]; then
        chmod +x -- "$input/$path"
    fi
done < "$scratch/files.sha256"
