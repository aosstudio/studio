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
fi
test ! -e "$destination"
mkdir -p -- "$(dirname -- "$destination")"
case $(findmnt -no FSTYPE -T "$(dirname -- "$destination")") in tmpfs|ramfs) exit 2 ;; esac
work=$(mktemp -d "${destination}.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir -p -- "$work/source"

export PYTHONPATH="$root/build-common/python" PYTHONDONTWRITEBYTECODE=1

# The common lock extends or replaces individual native source selections.
awk -F '\t' '{ projects[$1]=$0 } END { for (project in projects) print projects[project] }' \
    "${locks[@]}" | LC_ALL=C sort > "$work/projects.tsv"
while IFS=$'\t' read -r project repository revision selection; do
    [[ $project =~ ^[a-zA-Z0-9._/-]+$ && $project != /* && /$project/ != */../* ]]
    [[ $repository =~ ^[a-zA-Z0-9._/-]+$ && $repository != /* && /$repository/ != */../* ]]
    [[ $revision =~ ^[a-f0-9]{40}$ ]]
    read -r -a members <<< "$selection"
    options=()
    if [[ -n $reference ]]; then
        options=(--reference "$reference/$project")
    fi
    printf 'Export %s at %s\n' "$project" "$revision"
    "${PYTHON:-python3}" -m build_common.git_source "${options[@]}" \
        "https://android.googlesource.com/$repository" "$revision" "$work/source/$project" \
        -- "${members[@]}"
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
