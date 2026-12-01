#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
app=${1:?Missing AOSStudio directory}
run=${2:?Missing build run}
profile=$(mktemp -d "$run/gui.XXXXXXXX")
xvfb="$run/dependencies/gui/bin/Xvfb"
LD_LIBRARY_PATH="$run/dependencies/gui/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    "$xvfb" -displayfd 3 -screen 0 1600x1000x24 -nolisten tcp -ac \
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
export AOSSTUDIO_SDK_REPOSITORY="file://$run/dependencies/feed/"
python3 "$root/scripts/register-sdk.py" "$profile/config" "$ANDROID_HOME"
export JDK_JAVA_OPTIONS="-Duser.home=\"$profile\" -Didea.config.path=\"$profile/config\" -Didea.system.path=\"$profile/system\" -Didea.log.path=\"$profile/log\""
"$app/bin/aosstudio" >"$profile/studio.log" 2>&1 &
studio_pid=$!
for (( attempt=0; attempt<150; attempt++ )); do
    if xwininfo -root -tree >"$profile/windows" && rg -q 'Welcome to AOSStudio' "$profile/windows"; then
        touch "$run/gui-passed"
        printf 'AOSStudio welcome window verified. Evidence: %s\n' "$profile"
        exit 0
    fi
    kill -0 "$studio_pid"
    sleep 1
done
printf 'No AOSStudio welcome window. Evidence: %s\n' "$profile" >&2
exit 1
