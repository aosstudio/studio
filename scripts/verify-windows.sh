#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing Windows host triplet}
app=$(realpath -e -- "${2:?Missing extracted Studio package}")
run=$(realpath -e -- "${3:?Missing verification directory}")
case $target in
    aarch64-windows) java_arch=aarch64; media_arch=arm64; machine=ARM64 ;;
    x86_64-windows) java_arch=amd64; media_arch=x86_64; machine=AMD64 ;;
    *) exit 2 ;;
esac

resources="$app/plugins/android/resources"
PYTHONPATH="${PYTHONPATH:-$root/build-common/python}" "${PYTHON:-python}" -B -m build_common.native "$target" "$app" \
    "$resources/traceconv/traceconv.exe" "$resources/trace_processor_daemon/trace_processor_daemon.exe"
bash "$root/scripts/verify-cidr.sh" "$app" .exe
design="$app/plugins/design-tools/resources/layoutlib/data/win/lib64"
java="$app/jbr/bin/java.exe"
cidr="$app/plugins/android-ndk"
for binary in "$java" "$app/bin/aosstudio.exe" "$app/bin/fsnotifier.exe" \
    "$cidr/clang/bin/"{clangd,clang-format}.exe "$cidr/resources/lldb/bin/"{lldb,lldb-dap,llvm-symbolizer}.exe \
    "$design/layoutlib_jni.dll" "$design/libandroid_runtime.dll"; do
    llvm-readobj --file-headers "$binary" | grep -F "Machine: IMAGE_FILE_MACHINE_$machine"
done
# JBR loads icon group 2000 from the launcher. Check the packaged images at every scale.
llvm-readobj --coff-resources "$app/bin/aosstudio.exe" | grep -F 'Name: (ID 2000)'
"${PYTHON:-python}" - "$root/out/splash/aosstudio.ico" "$app/bin/aosstudio.exe" <<'PY'
from pathlib import Path
from struct import unpack_from
import sys

icon, launcher = (Path(path).read_bytes() for path in sys.argv[1:])
count = unpack_from("<H", icon, 4)[0]
for index in range(count):
    size, offset = unpack_from("<II", icon, 6 + 16 * index + 8)
    if icon[offset : offset + size] not in launcher:
        raise SystemExit(f"Missing AOSStudio icon image {index} in aosstudio.exe")
PY
"$java" -XshowSettings:properties -version 2>&1 | grep -F "os.arch = $java_arch"
lib="$app/plugins/android/lib"
jars=("$lib/ffmpeg-7.1.1-1.5.12.jar" "$lib/ffmpeg-7.1.1-1.5.12-windows-$media_arch.jar"
    "$lib/javacpp-1.5.12.jar" "$lib/javacpp-1.5.12-windows-$media_arch.jar")
classpath=
for jar in "${jars[@]}"; do
    classpath+="$(cygpath -m "$jar");"
done
profile=$(mktemp -d "$run/runtimes.XXXXXXXX")
profile_win=$(cygpath -m "$profile")
jvm=(--enable-native-access=ALL-UNNAMED "-Duser.home=$profile_win" \
    "-Dorg.bytedeco.javacpp.cachedir=$profile_win/javacpp" "-XX:ErrorFile=$profile_win/hs_err_pid%p.log" \
    -XX:-CreateCoredumpOnCrash)
"$java" "${jvm[@]}" -Djava.awt.headless=true \
    "-Dskiko.library.path=$(cygpath -m "$app/lib/skiko-awt-runtime-all")" \
    -cp "$(cygpath -m "$app/lib")/*" "$root/tests/SkikoRaster.java"
"$java" "${jvm[@]}" -cp "${classpath%;}" "$root/tests/FFmpegDecoders.java"

properties="$profile/idea.properties"
printf '%s\n' "idea.config.path=$profile_win/config" "idea.system.path=$profile_win/system" \
    "idea.plugins.path=$profile_win/plugins" "idea.log.path=$profile_win/log" > "$properties"
AOSSTUDIO_PROPERTIES=$(cygpath -m "$properties")
export AOSSTUDIO_PROPERTIES
export LOCALAPPDATA="$profile_win/local" APPDATA="$profile_win/roaming"
export ANDROID_USER_HOME="$profile_win/android" ANDROID_EMULATOR_HOME="$profile_win/android"
export ANDROID_AVD_HOME="$profile_win/android/avd"
"$app/bin/aosstudio.exe" listBundledPlugins "$profile_win/bundled-plugins.json"
test -s "$profile/bundled-plugins.json"
