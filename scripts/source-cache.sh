#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
mode=${1:?Expected warm or restore}
case $mode in warm|restore) ;; *) exit 2 ;; esac
input=$(realpath -m -- "${2:-$root/out/inputs}")
mkdir -p -- "$input"
scratch=$(mktemp -d "$input/.source-cache.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

awk '$2 ~ /^source\// { print }' "$root/locks/inputs.sha256" > "$scratch/source.sha256"
test -s "$scratch/source.sha256"
key=$(sha256sum < "$scratch/source.sha256")
package="ghcr.io/${GITHUB_REPOSITORY:?}-build-inputs"
package=${package,,}
ref="$package:source-${key%% *}"
oras_args=(--registry-config "${STUDIO_GHCR_CONFIG:?}")

if digest=$(oras resolve "${oras_args[@]}" "$ref" 2>"$scratch/resolve.log"); then
    [[ $digest =~ ^sha256:[a-f0-9]{64}$ ]]
    printf 'Restore %s@%s\n' "$package" "$digest"
    oras pull "${oras_args[@]}" -o "$scratch/staged" "$package@$digest"
elif [[ $mode == warm ]] && grep -Eqi 'not found|manifest_unknown|name_unknown' "$scratch/resolve.log"; then
    [[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_EVENT_NAME:-} == workflow_dispatch ]]
    bash "$root/scripts/fetch-sources.sh" "$scratch/staged"
    (
        cd -- "$scratch/staged"
        sha256sum --check --strict "$scratch/source.sha256"
        mapfile -t archives < <(awk '{ print $2 ":application/gzip" }' "$scratch/source.sha256")
        oras push "${oras_args[@]}" --artifact-type application/vnd.aosstudio.studio.sources.v1 \
            --annotation "org.opencontainers.image.source=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" \
            "$ref" "${archives[@]}"
    )
else
    cat "$scratch/resolve.log" >&2
    exit 1
fi

(cd -- "$scratch/staged" && sha256sum --check --strict "$scratch/source.sha256")
mkdir -p -- "$input/source"
while read -r digest path; do
    if [[ -f $input/$path ]]; then
        printf '%s  %s\n' "$digest" "$input/$path" | sha256sum --check --strict
    else
        mv -- "$scratch/staged/$path" "$input/$path"
    fi
done < "$scratch/source.sha256"
