#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
checkout=${1:?Missing source tree}
plugins=${2:?Missing Android plugin archive}
app=${3:?Missing application directory}
platform="$checkout/prebuilts/studio/intellij-sdk"
mkdir -- "$app"
app=$(cd -- "$app" && pwd -P)

cp -a --reflink=auto "$platform"/{bin,lib,plugins,build.txt} "$app/"
sed -i '/^-XX:+HeapDumpOnOutOfMemoryError$/d' "$app/bin/studio64.vmoptions"
install -m 755 -- "$checkout/tools/idea/bin/linux/amd64/fsnotifier" "$app/bin/fsnotifier"
# The development index enumerates only the platform's original plugins.
rm -- "$app/plugins/plugin-classpath.txt"
unzip -q "$plugins" -d "$app" -x 'plugins/android/resources/traceconv/*' 'plugins/android/resources/trace_processor_daemon/*'
mkdir "$app/feed"
printf '%s\n' '<products/>' >"$app/updates.xml"

branding_config="$root/assets/branding.json"
version=$(jq -er '.version | strings | select(test("\\A[0-9]+[.][0-9]+[.][0-9]+\\z"))' "$branding_config")
upstream_release=$(jq -er '.upstreamRelease | strings | select(length > 0)' "$branding_config")
IFS=. read -r version_major version_minor version_micro <<<"$version"
jq --arg version "$version" --arg upstream_release "$upstream_release" '
    .name = "AOSStudio"
    | .version = $version
    | .productVendor = "AOSStudio"
    | .dataDirectoryName = "AOSStudio2026.2"
    | .svgIconPath = "bin/aosstudio.svg"
    | .customProperties += [{key: "source.upstream.release", value: $upstream_release}]
    | .launch |= map(select(.os == "Linux" and .arch == "amd64")
        | .launcherPath = "bin/aosstudio"
        | .additionalJvmArguments |= map(
            sub("^-Didea.vendor.name=.*"; "-Didea.vendor.name=AOSStudio")
            | sub("_ANDROID_STUDIO_SYSTEM_SELECTOR_"; "AOSStudio2026.2"))
        | .additionalJvmArguments += [
            "-XX:-HeapDumpOnOutOfMemoryError", "-XX:-HeapDumpBeforeFullGC", "-XX:-HeapDumpAfterFullGC",
            "-Ddiagnostics.disable.heap.analysis=true"
        ])
' "$platform/product-info.json" >"$app/product-info.json"
cp -- "$app/product-info.json" "$app/bin/product-info.json"
jq -er '.launch[0].additionalJvmArguments[]' "$app/product-info.json" >"$app/bin/aosstudio-jvm-args.txt"
jq -er '.launch[0].bootClassPathJarNames[]' "$app/product-info.json" >"$app/bin/aosstudio-boot-jars.txt"
install -m 755 -- "$root/scripts/launch.sh" "$app/bin/aosstudio"
install -m 644 -- "$root/assets/logo.svg" "$app/bin/aosstudio.svg"

branding=$(mktemp -d "$app/.aosstudio-branding.XXXXXXXX")
trap 'rm -rf -- "$branding"' EXIT

# An extern "C" function definition needs no trailing semicolon. Match the
# keyword and let the ordinary C++ rules handle the declaration or block.
# https://github.com/jeff-hykin/better-cpp-syntax/issues/321
grammar="$app/plugins/textmate-plugin/lib/bundles/cpp/syntaxes/cpp.tmLanguage.json"
jq -ce 'select(.repository.extern_block.begin and .repository.extern_block.beginCaptures)
    | .repository.extern_block |= {match: .begin, captures: .beginCaptures}' "$grammar" >"$branding/cpp.json"
mv "$branding/cpp.json" "$grammar"

mkdir -- "$branding/idea" "$branding/artwork"
descriptor=idea/AndroidStudioApplicationInfo.xml
build=$(<"$app/build.txt")
epoch=$(awk -F '\t' '$1=="tools/idea" { print $4 }' "$root/locks/projects.tsv")
build_date=$(date -u -d "@$epoch" +%Y%m%d%H%M)
unzip -p "$app/lib/resources.jar" "$descriptor" |
    sed -e "/<version /s/major=\"[^\"]*\"/major=\"$version_major\"/" \
        -e "/<version /s/minor=\"[^\"]*\"/minor=\"$version_minor\"/" \
        -e "/<version /s/micro=\"[^\"]*\"/micro=\"$version_micro\"/" \
        -e "/<version /s/full=\"[^\"]*\"/full=\"$version\"/" \
        -e 's|<company name="Google" url="http://developer.android.com"/|<company name="AOSStudio" url="https://github.com/aosstudio" copyrightStart="2026"/|' \
        -e 's/<names product="Studio" fullname="Android Studio" script="studio"/<names product="AOSStudio" fullname="AOSStudio" script="aosstudio"/' \
        -e "s/AI-__BUILD__/$build/" -e "s/__BUILD_DATE__/$build_date/" \
        -e 's|/artwork/\(preview/\)\?androidstudio-small\.svg|/artwork/aosstudio-small.svg|g' \
        -e 's|/artwork/\(preview/\)\?androidstudio\.svg|/artwork/aosstudio.svg|g' \
        -e 's|/artwork/studio_splash\.png|/artwork/aosstudio-splash.png|g' >"$branding/$descriptor"
xmllint --nonet --noout "$branding/$descriptor"
sed '1s/width="[^"]*" height="[^"]*"/width="128" height="128"/' \
    "$root/assets/logo.svg" >"$branding/artwork/aosstudio.svg"
sed '1s/width="128" height="128"/width="16" height="16"/' \
    "$branding/artwork/aosstudio.svg" >"$branding/artwork/aosstudio-small.svg"
(
    cd -- "$branding"
    files=("$descriptor" artwork/aosstudio.svg artwork/aosstudio-small.svg)
    touch -d "@$epoch" -- "${files[@]}"
    TZ=UTC zip -Xq "$app/lib/resources.jar" "${files[@]}"
    wizard_icon=studio/illustrations/common/product-icon.svg
    mkdir -p "${wizard_icon%/*}"
    sed '1s/width="128" height="128"/width="64" height="64"/' artwork/aosstudio.svg > "$wizard_icon"
    touch -d "@$epoch" "$wizard_icon"
    chmod u+w "$app/plugins/android/lib/artwork.jar"
    TZ=UTC zip -Xq "$app/plugins/android/lib/artwork.jar" "$wizard_icon"
)
bash "$root/scripts/install-splash.sh" "$app/lib/resources.jar"
install -m644 "$root/sdk/aosstudio/agp.init.gradle" "$app/bin/agp.init.gradle"
install -Dm644 "$root/LICENSE" "$app/license/AOSStudio-LICENSE.txt"
install -m644 "$checkout/tools/idea/LICENSE.txt" "$app/license/IntelliJ-Platform-LICENSE.txt"
install -m644 "$checkout/tools/idea/NOTICE.txt" "$app/license/IntelliJ-Platform-NOTICE.txt"
