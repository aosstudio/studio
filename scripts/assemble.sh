#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
checkout=${1:?Missing source tree}
plugins=${2:?Missing Android plugin archive}
jbr=${3:?Missing runtime}
app=${4:?Missing application directory}
llvm_strip=${5:?Missing NDK llvm-strip}
test -x "$llvm_strip"
platform="$checkout/prebuilts/studio/intellij-sdk"
mkdir -- "$app"
app=$(cd -- "$app" && pwd -P)

cp -a --reflink=auto "$platform"/{bin,lib,plugins,build.txt} "$app/"
install -m 755 -- "$checkout/tools/idea/bin/linux/amd64/fsnotifier" "$app/bin/fsnotifier"
# The development index enumerates only the platform's original plugins.
rm -- "$app/plugins/plugin-classpath.txt"
unzip -q "$plugins" -d "$app"
cp -a --reflink=auto "$jbr" "$app/jbr"
rm -f -- "$app/jbr/lib/src.zip"
find "$app/jbr" -type f -name '*.debuginfo' -delete
# The Android plugin includes executables and shared libraries for four Android ABIs.
find "$app" -type f -exec file -N -0 -0 -- {} + |
    while IFS= read -r -d '' native_path && IFS= read -r -d '' description; do
        case $description in
            ELF\ *executable*|ELF\ *'shared object'*)
                "$llvm_strip" --strip-unneeded --remove-section=.gnu_debuglink -- "$native_path"
                ;;
        esac
    done
mkdir "$app/feed"
printf '%s\n' '<products/>' >"$app/updates.xml"

jq '
    .name = "AOSStudio"
    | .productVendor = "AOSStudio"
    | .dataDirectoryName = "AOSStudio2026.2"
    | .svgIconPath = "bin/aosstudio.svg"
    | .launch |= map(select(.os == "Linux" and .arch == "amd64")
        | .launcherPath = "bin/aosstudio"
        | .additionalJvmArguments |= map(
            sub("^-Didea.vendor.name=.*"; "-Didea.vendor.name=AOSStudio")
            | sub("_ANDROID_STUDIO_SYSTEM_SELECTOR_"; "AOSStudio2026.2")))
' "$platform/product-info.json" >"$app/product-info.json"
cp -- "$app/product-info.json" "$app/bin/product-info.json"
jq -er '.launch[0].additionalJvmArguments[]' "$app/product-info.json" >"$app/bin/aosstudio-jvm-args.txt"
jq -er '.launch[0].bootClassPathJarNames[]' "$app/product-info.json" >"$app/bin/aosstudio-boot-jars.txt"
install -m 755 -- "$root/scripts/launch.sh" "$app/bin/aosstudio"
install -m 644 -- "$root/assets/logo.svg" "$app/bin/aosstudio.svg"

branding=$(mktemp -d "$app/.aosstudio-branding.XXXXXXXX")
trap 'rm -rf -- "$branding"' EXIT
mkdir -- "$branding/idea" "$branding/artwork"
descriptor=idea/AndroidStudioApplicationInfo.xml
build=$(<"$app/build.txt")
epoch=$(awk -F '\t' '$1=="tools/idea" { print $4 }' "$root/locks/projects.tsv")
build_date=$(date -u -d "@$epoch" +%Y%m%d%H%M)
unzip -p "$app/lib/resources.jar" "$descriptor" |
    sed -e 's/<company name="Google" url="http:\/\/developer.android.com"\//<company name="AOSStudio"\//' \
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
rsvg-convert --output "$branding/artwork/aosstudio-splash.png" "$root/assets/logo.svg"
(
    cd -- "$branding"
    files=("$descriptor" artwork/aosstudio.svg artwork/aosstudio-small.svg artwork/aosstudio-splash.png)
    touch -d "@$epoch" -- "${files[@]}"
    TZ=UTC zip -Xq "$app/lib/resources.jar" "${files[@]}"
)
# Rewriting the archive invalidates the IntelliJ index and its offset in the ZIP comment.
zip -qd "$app/lib/resources.jar" __index__
zip -qz "$app/lib/resources.jar" <<< .
printf '%s\n' "$app/bin/aosstudio"
