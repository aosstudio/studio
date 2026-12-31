#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
app=${1:?Missing AOSStudio directory}
run=${2:?Missing build run}
cmp "$root/sdk/aosstudio/agp.init.gradle" "$app/bin/agp.init.gradle"
test -x "$app/bin/aosstudio.sh"
test -s "$app/lib/licenses/xplat-launcher/licenses.txt"
PYTHONPATH="$root/build-common/python" python3 -B "$root/scripts/linux-runtime.py" verify \
    "${HOST_TRIPLET:-x86_64-linux-gnu}" "$app"
bash "$root/scripts/verify-cidr.sh" "$app"
profile=$(mktemp -d "$run/gui.XXXXXXXX")
Xvfb -displayfd 3 -screen 0 1600x1000x24 -nolisten tcp -ac \
    3>"$profile/display" >"$profile/xvfb.log" 2>&1 &
xvfb_pid=$!
studio_pid=
trap 'if [[ -n $studio_pid ]]; then kill "$studio_pid" 2>/dev/null || :; fi; kill "$xvfb_pid" 2>/dev/null || :' EXIT
for (( attempt=0; attempt<30; attempt++ )); do
    [[ ! -s $profile/display ]] || break
    kill -0 "$xvfb_pid"
    sleep 1
done
display=$(<"$profile/display")
[[ $display =~ ^[0-9]+$ ]]
export DISPLAY=":$display"
export HOME="$profile"
export XDG_RUNTIME_DIR="$profile/runtime"
mkdir -m 0700 "$XDG_RUNTIME_DIR"
unset DBUS_SESSION_BUS_ADDRESS
export ANDROID_HOME="$run/checkout/prebuilts/studio/sdk/linux"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export AOSSTUDIO_SDK_REPOSITORY="file://$run/dependencies/feed/"
python3 "$root/scripts/register-sdk.py" "$profile/config" "$ANDROID_HOME"
mkdir -p "$profile/AOSP/Sdk" "$profile/probe/META-INF" "$profile/config/plugins/sdk-isolation/lib"
managers=("$ANDROID_HOME"/cmdline-tools/*/bin/sdkmanager)
SDK_TEST_BASE_URL="$AOSSTUDIO_SDK_REPOSITORY" ANDROID_USER_HOME="$profile/.aosp" JAVA_HOME="$app/jbr" \
    "${managers[0]}" --sdk_root="$profile/AOSP/Sdk" --install 'platforms;android-37.0' >"$profile/sdkmanager.log"
cp "$root/tests/sdk-isolation.xml" "$profile/probe/META-INF/plugin.xml"
"$app/jbr/bin/javac" -proc:none -cp "$app/lib/*:$app/plugins/android/lib/*:$app/plugins/textmate-plugin/lib/modules/*" \
    -d "$profile/probe" "$root/tests/SdkIsolation.java" "$root/tests/CppTyping.java"
"$app/jbr/bin/jar" cf "$profile/config/plugins/sdk-isolation/lib/test.jar" -C "$profile/probe" .
export IJ_JAVA_OPTIONS="-Duser.home=\"$profile\" -Didea.config.path=\"$profile/config\" -Didea.system.path=\"$profile/system\" -Didea.log.path=\"$profile/log\""
"$app/bin/aosstudio" >"$profile/studio.log" 2>&1 &
studio_pid=$!
for (( attempt=0; attempt<150; attempt++ )); do
    if [[ -e $profile/sdk-isolation-passed ]] && xwininfo -root -tree >"$profile/windows" && rg -q 'Welcome to AOSStudio' "$profile/windows"; then
        grep -q 'Loaded bundled plugins:.*AOSStudio CIDR (' "$profile/log/idea.log"
        touch "$run/gui-passed"
        printf 'AOSStudio welcome window verified. Evidence: %s\n' "$profile"
        exit 0
    fi
    if ! kill -0 "$studio_pid" 2>/dev/null; then
        tail -n 60 "$profile/studio.log" >&2
        exit 1
    fi
    sleep 1
done
printf 'No AOSStudio welcome window. Evidence: %s\n' "$profile" >&2
exit 1
