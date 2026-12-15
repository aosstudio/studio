#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
bundle=$(cd -- "${1:?Supply the extracted IDE directory}" && pwd -P)
common=$(cd -- "${2:?Supply the Layoutlib common build outputs}" && pwd -P)
sdk=$(cd -- "${3:?Supply the installed AOSStudio SDK}" && pwd -P)
build_prop=$(realpath -- "${4:?Supply the locked Layoutlib build.prop}")
resources="$common/res.zip"
app=$bundle
platform=linux
jbr="$app/jbr"
product="$app/product-info.json"
if [[ -d $bundle/Contents ]]; then
    app="$bundle/Contents"
    jbr="$app/jbr/Contents/Home"
    product="$app/Resources/product-info.json"
    case $(jq -er '.launch[0].arch' "$product") in
        aarch64) platform=mac-arm ;;
        amd64) platform=mac ;;
        *) exit 2 ;;
    esac
fi
design="$app/plugins/design-tools"
data="$design/resources/layoutlib/data"
native="$data/$platform/lib64"
fixture="$root/tests/layoutlib"
probe=$(mktemp -d "$(dirname -- "$bundle")/layoutlib-check.XXXXXXXX")
mkdir "$probe"/{classes,compiled,framework,home}
install -m644 "$build_prop" "$probe/layoutlib-build.prop"
unzip -oq "$resources" -d "$probe/framework"

aapt2="$sdk/build-tools/36.0.0/aapt2"
"$aapt2" compile --dir "$fixture/res" -o "$probe/resources.zip"
"$aapt2" link --manifest "$fixture/AndroidManifest.xml" -I "$sdk/platforms/android-37.0/android.jar" \
    -o "$probe/app.apk" "$probe/resources.zip"

classpath="$design/lib/layoutlib.jar:$app/lib/*:$app/plugins/android/lib/*:$design/lib/*:$app/plugins/junit/lib/*"
cp -a "$common/bridge-client" "$probe/bridge-client"
patch --batch --forward --fuzz=0 -p1 -d "$probe/bridge-client" < "$root/patches/layoutlib-bridge-client-resources.patch"
sources=()
while IFS= read -r -d '' path; do
    sources+=("$path")
done < <(find "$probe/bridge-client" -name '*.java' -type f -print0 | LC_ALL=C sort -z)
"$jbr/bin/javac" --release 21 -cp "$classpath" -d "$probe/compiled" \
    "${sources[@]}" "$root/tests/LayoutlibXmlProbe.java"
modules=()
while IFS= read -r option; do
    modules+=("$option")
done < <(jq -r '.launch[0].additionalJvmArguments[] | select(test("^--add-(opens|exports)="))' "$product")
env -u LD_LIBRARY_PATH -u DYLD_LIBRARY_PATH "$jbr/bin/java" "${modules[@]+"${modules[@]}"}" --enable-native-access=ALL-UNNAMED \
    -Djava.awt.headless=true -Duser.home="$probe/home" -Dprobe.project="$probe" \
    -Dbase.dir="$probe/framework" -Dbuild.prop.dir="$probe" \
    -Dfont.dir="$data/fonts" -Dkeyboard.dir="$data/keyboards" \
    -Dhyphen.data.dir="$data/hyphen-data" -Dicu.data.path="$data/icu/icudt78l.dat" \
    -Dplatform.res.zip="$resources" -Dnative.lib.path="$native" \
    -cp "$probe/compiled:$classpath" LayoutlibXmlProbe
