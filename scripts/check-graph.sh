#!/usr/bin/env bash
set -euo pipefail
graph=${1:?Missing aquery JSON}
workspace=${2:?Missing source workspace}
output_base=${3:?Missing Bazel output base}

# Bazel's action graph names source artifacts relative to the execution root.
# Generated artifacts may be absent before execution, including tree outputs.
jq -r '
    if (.actions | length) == 0 then error("Empty action graph") else . end
    | INDEX(.pathFragments[]; .id | tostring) as $fragments
    | INDEX(.artifacts[]; .id | tostring) as $artifacts
    | (reduce .actions[].outputIds[]? as $id ({}; .[$id | tostring] = true)) as $outputs
    | def artifact_path($id):
        $fragments[$id | tostring] as $fragment
        | if $fragment == null then error("Unknown path fragment " + ($id | tostring))
          elif $fragment.parentId then artifact_path($fragment.parentId) + "/" + $fragment.label
          else $fragment.label end;
      [.depSetOfFiles[].directArtifactIds[]? | tostring]
    | unique[]
    | select($outputs[.] == null)
    | artifact_path($artifacts[.].pathFragmentId)
    | select(startswith("bazel-out/") | not)
' "$graph" | (
    checked=0
    missing=0
    while IFS= read -r path; do
        ((checked += 1))
        case $path in
            external/*) source="$output_base/$path" ;;
            ../*) source="$output_base/external/${path#../}" ;;
            /*) source=$path ;;
            *) source="$workspace/$path" ;;
        esac
        if [[ ! -e "$source" ]]; then
            printf '%s\n' "$path"
            ((missing += 1))
        fi
    done
    printf 'Checked %d source input paths, %d missing\n' "$checked" "$missing" >&2
    (( checked > 0 && missing == 0 ))
)
