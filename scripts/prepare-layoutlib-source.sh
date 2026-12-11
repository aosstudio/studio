#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
component=${1:?Supply native or common}
destination=$(realpath -m -- "${2:?Supply a new AOSP source directory}")
reference=${3:-}
locks=("$root/locks/layoutlib-native-x86_64-linux-gnu.tsv")
case "$component" in
    native) ;;
    common) locks+=("$root/locks/layoutlib-common-source.tsv") ;;
    *) exit 2 ;;
esac
if [[ -n $reference ]]; then
    reference=$(realpath -e -- "$reference")
    export GIT_NO_LAZY_FETCH=1
fi
test ! -e "$destination"
mkdir -p -- "$(dirname -- "$destination")"
case $(findmnt -no FSTYPE -T "$(dirname -- "$destination")") in tmpfs|ramfs) exit 2 ;; esac
work=$(mktemp -d "${destination}.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir -p -- "$work/source"

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
git_https=(git -c protocol.allow=never -c protocol.https.allow=always)

export_sparse() (
    export GIT_INDEX_FILE="$work/index"
    local epoch batch
    "${git_repo[@]}" read-tree --reset "$revision"
    if [[ -z $reference ]]; then
        # Fetch the selected blobs and the checkout attributes before materializing files.
        {
            "${git_repo[@]}" ls-files --format='%(objectmode) %(objectname)' -- "${members[@]}"
            "${git_repo[@]}" ls-files --format='%(objectmode) %(objectname)' -- ':(glob)**/.gitattributes'
        } | awk '$1 != "160000" { print $2 }' | LC_ALL=C sort -u |
            GIT_NO_LAZY_FETCH=1 "${git_repo[@]}" cat-file --batch-check='%(objectname) %(objecttype)' |
            awk '$2 == "missing" { print $1 }' > "$repo/.git/missing-blobs"
        if [[ -s $repo/.git/missing-blobs ]]; then
            split -l 512 "$repo/.git/missing-blobs" "$repo/.git/wants-"
            for batch in "$repo/.git/"wants-*; do
                "${git_repo[@]}" -c fetch.negotiationAlgorithm=noop fetch --no-tags --no-write-fetch-head \
                    --recurse-submodules=no --filter=blob:none --stdin origin < "$batch"
            done
        fi
    fi
    "${git_repo[@]}" ls-files -z -- "${members[@]}" |
        GIT_NO_LAZY_FETCH=1 "${git_repo[@]}" checkout-index -z --stdin --prefix="$export_path/"
    epoch=$("${git_repo[@]}" show -s --format=%ct "$revision")
    find "$export_path" -depth -exec touch -h -d "@$epoch" -- {} +
)

# The common lock extends or replaces individual native source selections.
awk -F '\t' '{ projects[$1]=$0 } END { for (project in projects) print projects[project] }' \
    "${locks[@]}" | LC_ALL=C sort > "$work/projects.tsv"
while IFS=$'\t' read -r project repository revision selection; do
    [[ $project =~ ^[a-zA-Z0-9._/-]+$ && $project != /* && /$project/ != */../* ]]
    [[ $repository =~ ^[a-zA-Z0-9._/-]+$ && $repository != /* && /$repository/ != */../* ]]
    [[ $revision =~ ^[a-f0-9]{40}$ ]]
    read -r -a members <<< "$selection"
    if [[ -n $reference ]]; then
        repo="$reference/$project"
    else
        repo="$work/repo"
        git init --quiet "$repo"
        git -C "$repo" remote add origin "https://android.googlesource.com/$repository"
        filters=()
        if (( ${#members[@]} )); then filters=(--filter=blob:none); fi
        "${git_https[@]}" -C "$repo" fetch --no-tags --depth=1 "${filters[@]}" origin "$revision"
        [[ $(git -C "$repo" rev-parse 'FETCH_HEAD^{commit}') == "$revision" ]]
    fi
    printf 'Export %s at %s\n' "$project" "$revision"
    export_path="$work/source/$project"
    mkdir -p -- "$export_path"
    git_repo=("${git_https[@]}" -C "$repo")
    if (( ${#members[@]} )); then
        export_sparse
    else
        "${git_repo[@]}" archive "$revision" | tar -xf - -C "$export_path"
    fi
    if [[ -z $reference ]]; then rm -rf -- "$repo"; fi
done < "$work/projects.tsv"

(
    cd -- "$work/source"
    ln -s build/soong/root.bp Android.bp
    ln -s build/soong/bootstrap.bash bootstrap.bash
    for entry in CleanSpec.mk buildspec.mk.default core envsetup.sh target tools; do
        ln -s "make/$entry" "build/$entry"
    done
    test ! -e external/dng_sdk
    patch --batch --forward --fuzz=0 -p1 < "$root/patches/layoutlib-linux-without-dng.patch"
)
mv -T -- "$work/source" "$destination"
