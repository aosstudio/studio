#!/usr/bin/env bash
set -euo pipefail

app=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
if [[ -z ${ANDROID_USER_HOME:-} && -z ${ANDROID_PREFS_ROOT:-} && -z ${ANDROID_SDK_HOME:-} ]]; then
    export ANDROID_USER_HOME="$HOME/.aosp"
fi
if [[ -n ${ANDROID_USER_HOME:-} ]]; then
    export ANDROID_EMULATOR_HOME="${ANDROID_EMULATOR_HOME:-$ANDROID_USER_HOME}"
    if [[ -z ${ANDROID_AVD_HOME:-} ]]; then
        export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
        mkdir -p -- "$ANDROID_AVD_HOME"
    fi
fi
export AS_UPDATE_URL="file://$app"
mapfile -t vm_options <"$app/bin/studio64.vmoptions"
mapfile -t launch_arguments <"$app/bin/aosstudio-jvm-args.txt"
mapfile -t boot_jars <"$app/bin/aosstudio-boot-jars.txt"

boot_paths=()
for name in "${boot_jars[@]}"; do
    boot_paths+=("$app/lib/$name")
done
classpath=$(IFS=:; printf '%s' "${boot_paths[*]}")

exec "$app/jbr/bin/java" "${vm_options[@]}" "${launch_arguments[@]//\$IDE_HOME/$app}" \
    -Didea.home.path="$app" -Ddisable.android.first.run=true \
    -Dgradle.ide.agp.version.to.use=9.5.2 \
    "-Dsdk.test.base.url=${AOSSTUDIO_SDK_REPOSITORY:-file://$app/feed/}" \
    -cp "$classpath" com.intellij.idea.Main "$@"
