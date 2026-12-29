#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing macOS host triplet}
app=$(cd -- "${2:?Missing candidate application}" && pwd -P)
run=${3:?Missing verification directory}
sdk=${4:-}
feed=${5:-}
case $target in
    aarch64-macos) arch=arm64; classifier=macosx-arm64; layoutlib_platform=mac-arm ;;
    x86_64-macos) arch=x86_64; classifier=macosx-x86_64; layoutlib_platform=mac ;;
    *) exit 2 ;;
esac

tree="$app/Contents"
jbr="$tree/jbr/Contents/Home"
java="$jbr/bin/java"
mkdir -p "$run"
run=$(cd "$run" && pwd -P)
profile=$(mktemp -d "$run/gui.XXXXXXXX")
studio_pid=
trap 'if [[ -n $studio_pid ]]; then kill "$studio_pid" 2>/dev/null || :; fi' EXIT
plutil -lint "$tree/Info.plist"
resources="$tree/plugins/android/resources"
PYTHONPATH="${PYTHONPATH:-$root/build-common/python}" "${PYTHON:-python3}" -B -m build_common.native "$target" "$tree" \
    "$resources/traceconv/traceconv" "$resources/trace_processor_daemon/trace_processor_daemon"
cidr="$tree/plugins/android-ndk"
debugger="$cidr/resources/lldb"
bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 \
    "$resources/traceconv/traceconv" "$resources/trace_processor_daemon/trace_processor_daemon" \
    "$cidr/clang/bin/"{clangd,clang-format} "$debugger/bin/"{lldb,lldb-dap,lldb-argdumper,llvm-symbolizer} \
    "$debugger/python/bin/"python3.*
find "$debugger/lib" "$debugger/python/lib" -type f \( -name '*.dylib' -o -name '*.so' \) \
    -exec bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 {} +
bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 \
    "$tree/MacOS/aosstudio" "$tree/bin/fsnotifier" "$java" "$jbr/lib/server/libjvm.dylib"
layoutlib="$tree/plugins/design-tools/resources/layoutlib/data/$layoutlib_platform/lib64"
bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 \
    "$layoutlib/layoutlib_jni.dylib" "$layoutlib/libandroid_runtime.dylib"
find "$jbr/bin" -type f -exec bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 {} +
find "$jbr/lib" -type f \( -name '*.dylib' -o -name jspawnhelper \) \
    -exec bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 {} +
find "$tree/lib" "$tree/plugins/android/resources/native" -type f \
    \( -name '*.dylib' -o -name '*.jnilib' -o -name pty4j-unix-spawn-helper \) \
    -exec bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 {} +

lib="$tree/plugins/android/lib"
media=("$lib/ffmpeg-7.1.1-1.5.12-$classifier.jar" "$lib/javacpp-1.5.12-$classifier.jar")
for jar in "${media[@]}"; do
    unzip -q -DD "$jar" '*.dylib' -d "$profile/media"
done
find "$profile/media" -type f -name '*.dylib' \
    -exec bash "$root/build-common/scripts/check-macho.sh" "$arch" 12.0 {} +
if [[ $arch == x86_64 && $(uname -m) == arm64 ]] && ! /usr/bin/arch -x86_64 /usr/bin/true; then
    printf '%s\n' 'Intel package passed static Mach-O and Info.plist checks.'
    exit 0
fi

bash "$root/scripts/verify-cidr.sh" "$tree"
test -x "$sdk/build-tools/36.0.0/aapt2"
test -s "$feed/repository2-4.xml"
"$sdk/build-tools/36.0.0/aapt2" version
"$java" -version
jvm_options=(--enable-native-access=ALL-UNNAMED "-Duser.home=$profile"
    "-Dorg.bytedeco.javacpp.cachedir=$profile/javacpp" "-XX:ErrorFile=$profile/hs_err_pid%p.log"
    -XX:-CreateCoredumpOnCrash)
"$java" "${jvm_options[@]}" -Djava.awt.headless=true \
    "-Dskiko.library.path=$tree/lib/skiko-awt-runtime-all" -cp "$tree/lib/*" "$root/tests/SkikoRaster.java"
"$java" "${jvm_options[@]}" -cp "$lib/ffmpeg-7.1.1-1.5.12.jar:$lib/javacpp-1.5.12.jar:${media[0]}:${media[1]}" \
    "$root/tests/FFmpegDecoders.java"

bash "$root/scripts/verify-layoutlib.sh" "$app" "$run/layoutlib/common" "$sdk" "$run/layoutlib/build.prop"

export ANDROID_HOME="$sdk" ANDROID_SDK_ROOT="$sdk" ANDROID_USER_HOME="$profile/android"
export AOSSTUDIO_SDK_REPOSITORY="file://$feed/"
"${PYTHON:-python3}" "$root/scripts/register-sdk.py" "$profile/config" "$sdk"
export JDK_JAVA_OPTIONS="-Duser.home=\"$profile\" -Didea.config.path=\"$profile/config\" -Didea.system.path=\"$profile/system\" -Didea.log.path=\"$profile/log\""
"$tree/MacOS/aosstudio" >"$profile/studio.log" 2>&1 &
studio_pid=$!
for ((attempt=0; attempt<150; attempt++)); do
    kill -0 "$studio_pid"
    if osascript -l JavaScript - "$studio_pid" >"$profile/windows" 2>/dev/null <<'JXA'
ObjC.import("CoreGraphics");
function run(args) {
    const pid = Number(args[0]);
    const list = $.CGWindowListCopyWindowInfo(17, 0);
    const windows = ObjC.deepUnwrap(ObjC.castRefToObject(list));
    const visible = windows.filter(w => w.kCGWindowOwnerPID === pid &&
        w.kCGWindowLayer === 0 && w.kCGWindowBounds.Width >= 600 &&
        w.kCGWindowBounds.Height >= 400);
    return visible.map(w => w.kCGWindowName).join("\n");
}
JXA
    then
        if grep -Fxq 'Welcome to AOSStudio' "$profile/windows"; then
            printf 'AOSStudio welcome window verified. Evidence: %s\n' "$profile"
            exit 0
        fi
    fi
    sleep 1
done
printf 'No AOSStudio welcome window. Evidence: %s\n' "$profile" >&2
exit 1
