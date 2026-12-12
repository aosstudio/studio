#!/usr/bin/env bash
set -euo pipefail
feed=${1:?Missing SDK repository}
sdk=${2:?Missing destination}
target=${3:-x86_64-linux-gnu}
[[ $target =~ ^(x86_64|aarch64)-(linux-(gnu|musl)|macos)$ ]]
stage=$(mktemp -d "$sdk/.install.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
unzip -q "$feed/aosstudio-build-tools-36.0.0-$target.zip" -d "$stage"
unzip -q "$feed/aosstudio-cmdline-tools-24.0-$target.zip" -d "$stage"
unzip -q "$feed/aosstudio-sdk-platform-37.0.zip" -d "$stage"
unzip -q "$feed/aosstudio-platform-tools-37.0.0-$target.zip" -d "$stage"
mkdir "$sdk"/{build-tools,platforms,cmdline-tools}
mv -- "$stage/build-tools" "$sdk/build-tools/36.0.0"
mv -- "$stage/cmdline-tools" "$sdk/cmdline-tools/24.0"
mv -- "$stage/android-37.0" "$sdk/platforms/android-37.0"
mv -- "$stage/platform-tools" "$sdk/platform-tools"
test -s "$sdk/platforms/android-37.0/android.jar"
test -x "$sdk/cmdline-tools/24.0/bin/sdkmanager"
