#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
checkout=${1:?Missing source tree}
output=${2:?Missing Bazel output base}
jbr=${3:?Missing JBR}
run=${4:?Missing run directory}
entry="$output/execroot/_main/bazel-out/k8-fastbuild/bin/build/android_studio"
directory="$output/execroot/_main/out/dev-run/AndroidStudio"
stage="$run/platform-export"
destination="$checkout/prebuilts/studio/intellij-sdk"
mkdir -p "$stage/home" "$destination"
(
    cd -- "$output/execroot/_main"
    export JAVA_HOME="$jbr"
    export BUILD_WORKSPACE_DIRECTORY="$stage"
    export JDK_JAVA_OPTIONS="-Duser.home=\"$stage/home\" -Djava.awt.headless=true -Dintellij.build.override.application.version.is.eap=true -Dintellij.build.store.git.revision=false -Didea.initially.ask.config=never"
    "$entry" listBundledPlugins "$stage/builtin-modules.json"
) 2>&1 | tee "$run/logs/idea-platform-export.log"
cp -a "$directory"/{bin,lib,plugins,build.txt} "$destination/"
awk -v prefix="$directory/lib/" '
    index($0, prefix) != 1 { print "Unexpected core classpath: " $0 > "/dev/stderr"; invalid=1; next }
    { print substr($0, length(prefix) + 1) }
    END { exit invalid }
' "$directory/core-classpath.txt" > "$stage/core-jars"
revision=$(awk -F '\t' '$1 == "tools/idea" { print substr($2, 1, 13) }' "$root/locks/projects.tsv")
[[ $revision =~ ^[0-9a-f]{13}$ ]]
jq --slurpfile modules "$stage/builtin-modules.json" --rawfile jars "$stage/core-jars" --arg revision "$revision" '
    .customProperties += [{key: "source.git.revision", value: $revision}]
    | .layout = $modules[0].layout
    | .bundledPlugins = $modules[0].plugins
    | .fileExtensions = $modules[0].fileExtensions
    | .launch[0].bootClassPathJarNames = ($jars | split("\n") | map(select(length > 0)))
' "$directory/bin/product-info.json" > "$destination/product-info.json"
cp "$root/assets/intellij-sdk.BUILD.bazel" "$destination/BUILD.bazel"
python3 "$checkout/tools/adt/idea/studio/mkspec.py" --path "$destination" --out "$destination/spec.bzl"
