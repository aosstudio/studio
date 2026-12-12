#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
jar=${1:?Missing Studio resources JAR}
jar=$(cd -- "$(dirname -- "$jar")" && pwd -P)/$(basename -- "$jar")
work=$(mktemp -d "${jar%/*}/.studio-splash.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
epoch=$(awk -F '\t' '$1 == "tools/idea" {print $4}' "$root/locks/projects.tsv")
if [[ $(uname -s) == Darwin ]]; then
    stamp=$(date -u -r "$epoch" +%Y%m%d%H%M.%S)
else
    stamp=$(date -u -d "@$epoch" +%Y%m%d%H%M.%S)
fi

cp -p -- "$jar" "$work/resources.jar"
install -d "$work/artwork"
install -m 644 "$root/out/splash/splash.png" "$work/artwork/aosstudio-splash.png"
install -m 644 "$root/out/splash/splash@2x.png" "$work/artwork/aosstudio-splash@2x.png"
install -m 644 "$root/assets/splash.NOTICE" "$work/artwork/aosstudio-splash.NOTICE"
install -m 644 "$root/LICENSE" "$work/artwork/aosstudio-splash.LICENSE"
(
    cd -- "$work"
    entries=(artwork/aosstudio-splash{,@2x}.png artwork/aosstudio-splash.{NOTICE,LICENSE})
    touch -t "$stamp" "${entries[@]}"
    zip -Xq resources.jar "${entries[@]}"
    # Rewriting the JAR invalidates the IntelliJ index and its offset in the ZIP comment.
    if unzip -Z1 resources.jar __index__ >/dev/null 2>&1; then
        zip -qd resources.jar __index__
    fi
    zip -qz resources.jar <<< .
)
mv -f -- "$work/resources.jar" "$jar"
