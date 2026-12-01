#!/usr/bin/env bash
set -euo pipefail

command=${1:?Expected lookup, fetch, or store}
component=${2:?Expected jbr or intellij}
case $component in jbr|intellij) ;; *) exit 2 ;; esac
repo=${GITHUB_REPOSITORY:?}
ref=${GITHUB_REF:?}
[[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && $ref == refs/heads/* ]]
git check-ref-format "$ref"
branch=${ref#refs/heads/}
stem=$(printf '%s' "${branch,,}" | LC_ALL=C tr -c 'a-z0-9-' '-' | cut -c1-40)
digest=$(printf '%s' "$ref" | sha256sum)
tag="ci-cache-$stem-${digest:0:24}"
marker="Studio CI cache for $ref"
name="studio-$component-linux-x86_64.tar.zst"

# The branch draft and independently removable assets follow the AOSStudio AVD cache.
release=$(gh api --paginate "repos/$repo/releases?per_page=100" |
    jq -cs --arg tag "$tag" --arg marker "$marker" '
        [ .[][] | select(.tag_name == $tag) ]
        | if length == 0 then empty
          elif length == 1 and .[0].draft and .[0].body == $marker then .[0].id
          else error("Unexpected release for " + $tag) end
    ')
asset=
if [[ -n $release ]]; then
    asset=$(gh api --paginate "repos/$repo/releases/$release/assets?per_page=100" |
        jq -rs --arg name "$name" '
            .[][] | select(.name == $name)
            | if .state == "uploaded" and .size > 0 and (.digest // "" | test("^sha256:[a-f0-9]{64}$"))
              then [.id, .size, .digest] | @tsv
              else error("Incomplete cache asset " + $name) end
        ')
fi

case $command in
    lookup)
        if [[ -n $asset ]]; then
            printf 'hit=true\n' >> "${GITHUB_OUTPUT:?}"
            printf 'Reuse %s from draft %s\n' "$name" "$tag"
        else
            printf 'hit=false\n' >> "${GITHUB_OUTPUT:?}"
            printf 'Build %s for draft %s\n' "$name" "$tag"
        fi
        ;;
    fetch)
        [[ -n $asset ]] || { printf 'Missing cache asset %s\n' "$name" >&2; exit 1; }
        path=${3:?Missing destination}
        IFS=$'\t' read -r id size checksum <<< "$asset"
        scratch=$(mktemp "$(dirname -- "$path")/.build-cache.XXXXXXXX")
        trap 'rm -f -- "$scratch"' EXIT
        gh api -H 'Accept: application/octet-stream' "repos/$repo/releases/assets/$id" > "$scratch"
        test "$(stat -c %s -- "$scratch")" = "$size"
        printf '%s  %s\n' "${checksum#sha256:}" "$scratch" | sha256sum --check --strict
        mv -- "$scratch" "$path"
        ;;
    store)
        [[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_EVENT_NAME:-} == workflow_dispatch ]]
        path=${3:?Missing archive}
        [[ $(basename -- "$path") == "$name" && -s $path && -z $asset ]]
        if [[ -z $release ]]; then
            release=$(gh api --method POST "repos/$repo/releases" \
                -f "tag_name=$tag" -f "name=$tag" -f "body=$marker" -F draft=true --jq .id)
        fi
        checksum=$(sha256sum < "$path")
        result=$(printf 'Authorization: Bearer %s\nContent-Type: application/octet-stream\n' "${GH_TOKEN:?}" |
            curl --fail-with-body --silent --show-error --proto '=https' --header @- \
                --data-binary "@$path" \
                "https://uploads.github.com/repos/$repo/releases/$release/assets?name=$name&label=${GITHUB_SHA:?}")
        jq -e --arg name "$name" --arg digest "sha256:${checksum%% *}" \
            '.name == $name and .state == "uploaded" and .digest == $digest' <<< "$result"
        ;;
    *) exit 2 ;;
esac
