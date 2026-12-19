#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing macOS host triplet}
base=${2:?Missing verified shared IDE archive}
native=${3:?Missing staged native components}
jbr=${4:?Missing host JBR image}
app=${5:?Missing destination application}
case $target in
    aarch64-macos) arch=aarch64 ;;
    x86_64-macos) arch=amd64 ;;
    *) exit 2 ;;
esac
[[ $(uname -s) == Darwin && $(basename -- "$app") == AOSStudio.app && ! -e $app ]]
test -x "$jbr/bin/java"
parent=$(cd -- "$(dirname -- "$app")" && pwd -P)
stage=$(mktemp -d "$parent/.aosstudio-macos.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
tar -xf "$base" -C "$stage"
bundle="$stage/AOSStudio.app"
tree="$bundle/Contents"
mkdir "$bundle"
mv "$stage/AOSStudio" "$tree"
mkdir -p "$tree/MacOS" "$tree/Resources" "$tree/jbr/Contents"
cp -aX "$jbr" "$tree/jbr/Contents/Home"
rm -f -- "$tree/jbr/Contents/Home/lib/src.zip"

# Replace Linux host payloads while retaining the shared IDE and Android files.
rm -- "$tree/bin/fsnotifier" "$tree/lib/jna/amd64/libjnidispatch.so" \
    "$tree/lib/native/linux-x86_64/libsqliteij.so" "$tree/lib/pty4j/linux/x86-64/libpty.so" \
    "$tree/lib/skiko-awt-runtime-all/libskiko-linux-x64.so" \
    "$tree/plugins/android/resources/native/libimage_converter.so" \
    "$tree/plugins/android/resources/native/libjni_object_tagger.so" \
    "$tree/plugins/android/lib/ffmpeg-7.1.1-1.5.12-linux-x86_64.jar" \
    "$tree/plugins/android/lib/javacpp-1.5.12-linux-x86_64.jar"
cp -aX "$native/." "$tree/"
install -m 755 "$root/scripts/launch.sh" "$tree/bin/aosstudio"
install -m 644 "$root/assets/macos/Info.plist" "$tree/Info.plist"
version=$(jq -er '.version' "$root/assets/branding.json")
build=$(jq -er '.buildNumber' "$tree/product-info.json")
plutil -replace CFBundleShortVersionString -string "$version" "$tree/Info.plist"
plutil -replace CFBundleVersion -string "${build%.SNAPSHOT}" "$tree/Info.plist"

mkdir "$stage/aosstudio.iconset"
bash "$root/scripts/install-splash.sh" "$tree/lib/resources.jar"
rsvg-convert --output "$stage/logo.png" "$root/assets/logo.svg"
xcrun swift -module-cache-path "$stage/swift-cache" "$root/scripts/render-macos-icon.swift" \
    "$stage/logo.png" "$stage/dock-icon.png"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$stage/dock-icon.png" \
        --out "$stage/aosstudio.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" "$stage/dock-icon.png" \
        --out "$stage/aosstudio.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$stage/aosstudio.iconset" -o "$tree/Resources/aosstudio.icns"

jq --arg arch "$arch" '
    .launch[0] |= (
        .os = "macOS"
        | .arch = $arch
        | .launcherPath = "../MacOS/aosstudio"
        | .javaExecutablePath = "../jbr/Contents/Home/bin/java"
        | .vmOptionsFilePath = "../bin/studio64.vmoptions"
        | del(.startupWmClass)
        | .additionalJvmArguments |= (
            map(select(test("^--add-opens=java.desktop/(com[.]sun[.]java[.]swing[.]plaf[.]gtk|sun[.]awt[.]X11)=") | not)
                | if startswith("-Djna.boot.library.path=")
                  then "-Djna.boot.library.path=$IDE_HOME/lib/jna/" + $arch
                  else . end)
            + (["com.apple.eawt", "com.apple.eawt.event", "com.apple.laf", "sun.lwawt", "sun.lwawt.macosx"]
               | map("--add-opens=java.desktop/" + . + "=ALL-UNNAMED"))))
' "$tree/product-info.json" > "$tree/Resources/product-info.json"
rm -- "$tree/product-info.json" "$tree/bin/product-info.json"
find "$tree" -maxdepth 1 -type f ! -name Info.plist -exec mv {} "$tree/Resources/" \;
jq -er '.launch[0].additionalJvmArguments[]' "$tree/Resources/product-info.json" > "$tree/bin/aosstudio-jvm-args.txt"
"${PYTHON:-python3}" "$root/scripts/cidr.py" "$target" "$(dirname "$base")" "$tree"
"${PYTHON:-python3}" "$root/scripts/write-about-notices.py" "$tree"
plutil -lint "$tree/Info.plist"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
mv -- "$bundle" "$app"
