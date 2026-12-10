#!/usr/bin/env bash
set -euo pipefail

target=${1:?Missing host triplet}
run=out/runs/actions
archive="out/dist/studio-jbr-$target.tar.zst"
if [[ ! -f "$run/jbr-source/configure" ]]; then
    bash scripts/cold.sh prepare-jbr "$run"
fi
bash scripts/cold.sh jbr "$run"
bash scripts/package.sh jbr "$run" "$archive"
