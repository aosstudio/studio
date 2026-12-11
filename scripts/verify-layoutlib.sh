#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
app=$(realpath -e -- "${1:?Supply the extracted IDE directory}")
common=$(realpath -e -- "${2:?Supply the Layoutlib common build outputs}")
sdk=$(realpath -e -- "${3:?Supply the installed AOSStudio SDK}")
build_prop=$(realpath -e -- "${4:?Supply the locked Layoutlib build.prop}")
resources=$(realpath -e -- "$common/res.zip")
design="$app/plugins/design-tools"
data="$design/resources/layoutlib/data"
native="$data/linux/lib64"
fixture="$root/tests/layoutlib"
probe=$(mktemp -d "$(dirname -- "$app")/layoutlib-check.XXXXXXXX")
mkdir "$probe"/{classes,compiled,framework,home}
install -m644 "$build_prop" "$probe/layoutlib-build.prop"
unzip -oq "$resources" -d "$probe/framework"

aapt2="$sdk/build-tools/36.0.0/aapt2"
"$aapt2" compile --dir "$fixture/res" -o "$probe/resources.zip"
"$aapt2" link --manifest "$fixture/AndroidManifest.xml" -I "$sdk/platforms/android-37.0/android.jar" \
    -o "$probe/app.apk" "$probe/resources.zip"

classpath="$design/lib/layoutlib.jar:$app/lib/*:$app/plugins/android/lib/*:$design/lib/*:$app/plugins/junit/lib/*"
cp -aT "$common/bridge-client" "$probe/bridge-client"
patch --batch --forward --fuzz=0 -p1 -d "$probe/bridge-client" < "$root/patches/layoutlib-bridge-client-resources.patch"
mapfile -d '' sources < <(find "$probe/bridge-client" -name '*.java' -type f -print0 | LC_ALL=C sort -z)
"$app/jbr/bin/javac" --release 21 -cp "$classpath" -d "$probe/compiled" \
    "${sources[@]}" "$root/tests/LayoutlibXmlProbe.java"
mapfile -t modules < <(jq -r '.launch[0].additionalJvmArguments[] | select(test("^--add-(opens|exports)="))' "$app/product-info.json")
LD_LIBRARY_PATH="$native" "$app/jbr/bin/java" "${modules[@]}" --enable-native-access=ALL-UNNAMED \
    -Djava.awt.headless=true -Duser.home="$probe/home" -Dprobe.project="$probe" \
    -Dbase.dir="$probe/framework" -Dbuild.prop.dir="$probe" \
    -Dfont.dir="$data/fonts" -Dkeyboard.dir="$data/keyboards" \
    -Dhyphen.data.dir="$data/hyphen-data" -Dicu.data.path="$data/icu/icudt78l.dat" \
    -Dplatform.res.zip="$resources" -Dnative.lib.path="$native" \
    -cp "$probe/compiled:$classpath" LayoutlibXmlProbe
