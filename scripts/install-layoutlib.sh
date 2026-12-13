#!/usr/bin/env bash
set -euo pipefail
umask 022
export LC_ALL=C.UTF-8 TZ=UTC

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
app=$(realpath -e -- "${1:?Supply the assembled IDE directory}")
common=$(realpath -e -- "${2:?Supply the source-built Layoutlib Java and resources}")
native=$(realpath -e -- "${3:?Supply the source-built Layoutlib JNI libraries}")
design="$app/plugins/design-tools"
data="$design/resources/layoutlib/data"
read -r epoch < "$root/locks/layoutlib-source-date-epoch"
[[ $epoch =~ ^[0-9]+$ ]]
test -d "$data"
test -s "$design/licenses/layoutlib.jar.txt"
work=$(mktemp -d "$(dirname -- "$app")/.layoutlib.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir "$work"/{resources,jar,home}

unzip -oq "$common/res.zip" -d "$work/resources"
"$app/jbr/bin/java" -Djava.awt.headless=true -Duser.home="$work/home" \
    -cp "$app/plugins/android/lib/*:$app/lib/*" com.android.resources.aar.FrameworkResJarCreator \
    "$work/resources/res" "$work/resources/overlays" "$work/original.jar"
unzip -oq "$work/original.jar" -d "$work/jar"
# The upstream generator assigns the current ZIP timestamp to each entry.
find "$work/jar" -type f -exec touch -d "@$epoch" {} +
(
    cd "$work/jar"
    find . -type f -printf '%P\n' | LC_ALL=C sort | zip -X -q "$work/framework_res.jar" -@
)
install -m644 "$common/layoutlib.jar" "$design/lib/layoutlib.jar"
install -m644 "$work/framework_res.jar" "$data/framework_res.jar"
install -m644 "$common/notices/"{layoutlib-conscrypt,layoutlib-cronet,layoutlib-perfetto,accessibility-test-framework,framework_res.jar}.txt "$design/licenses/"

install -d "$data/linux/lib64"
install -m755 "$native/"{layoutlib_jni.so,libandroid_runtime.so} "$data/linux/lib64/"
install -m644 "$native/"{layoutlib_jni.so.txt,libandroid_runtime.so.txt} "$design/licenses/"
python3 "$root/scripts/write-about-notices.py" "$app"
