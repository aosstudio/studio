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
vm_options=()
launch_arguments=()
boot_jars=()
while IFS= read -r line || [[ -n $line ]]; do vm_options+=("$line"); done <"$app/bin/studio64.vmoptions"
while IFS= read -r line || [[ -n $line ]]; do
    launch_arguments+=("$line")
    if [[ $line == -Didea.paths.selector=* ]]; then selector=${line#*=}; fi
done <"$app/bin/aosstudio-jvm-args.txt"
while IFS= read -r line || [[ -n $line ]]; do boot_jars+=("$line"); done <"$app/bin/aosstudio-boot-jars.txt"

java="$app/jbr/bin/java"
update_dir="$app"
cache=${XDG_CACHE_HOME:-}
[[ $cache == /* ]] || cache="$HOME/.cache"
if [[ $(uname -s) == Darwin ]]; then
    cache="$HOME/Library/Caches"
    java="$app/jbr/Contents/Home/bin/java"
    update_dir="$app/Resources"
    launch_arguments+=("-Xdock:name=AOSStudio" "-Xdock:icon=$app/Resources/aosstudio.icns")
fi
log_dir="$cache/AOSStudio/$selector/log"
mkdir -p -- "$log_dir"

repository=${AOSSTUDIO_SDK_REPOSITORY:-}
if [[ -z $repository ]]; then
    case $(uname -sm) in
        "Darwin arm64") host=aarch64-macos ;;
        "Darwin x86_64") host=x86_64-macos ;;
        "Linux aarch64"|"Linux x86_64")
            if grep -qx 'LIBC="musl"' "$app/jbr/release"; then
                libc=musl
            elif grep -qx 'LIBC="gnu"' "$app/jbr/release"; then
                libc=gnu
            else
                echo "Unsupported Studio runtime libc" >&2
                exit 1
            fi
            host="$(uname -m)-linux-$libc"
            ;;
        *) echo "Unsupported SDK host" >&2; exit 1 ;;
    esac
    repository="https://github.com/aosstudio/sdk/releases/download/latest/$host-"
fi

export AS_UPDATE_URL="file://$update_dir"
boot_paths=()
for name in "${boot_jars[@]}"; do
    boot_paths+=("$app/lib/$name")
done
classpath=$(IFS=:; printf '%s' "${boot_paths[*]}")

exec "$java" "${vm_options[@]}" "${launch_arguments[@]//\$IDE_HOME/$app}" \
    "-XX:ErrorFile=$log_dir/java_error_in_aosstudio_%p.log" \
    -Didea.home.path="$app" -Ddisable.android.first.run=true \
    -Dgradle.ide.agp.version.to.use=9.5.2 \
    "-Dsdk.test.base.url=$repository" \
    -cp "$classpath" com.intellij.idea.Main "$@"
