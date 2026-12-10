#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
app=${1:?Missing candidate application directory}
run=${2:?Missing verification directory}
java="$app/jbr/bin/java"
lib="$app/plugins/android/lib"
media_jars=("$lib"/ffmpeg-7.1.1-1.5.12*.jar "$lib"/javacpp-1.5.12*.jar)
media_classpath=$(IFS=:; printf '%s' "${media_jars[*]}")
profile=$(mktemp -d "$run/runtimes.XXXXXXXX")
jvm_options=(--enable-native-access=ALL-UNNAMED "-Duser.home=$profile"
    "-XX:ErrorFile=$profile/hs_err_pid%p.log" -XX:-CreateCoredumpOnCrash)

"$run/checkout/prebuilts/studio/sdk/linux/build-tools/36.0.0/aapt2" version
"$java" "${jvm_options[@]}" -Djava.awt.headless=true \
    -Dskiko.library.path="$app/lib/skiko-awt-runtime-all" -cp "$app/lib/*" "$root/tests/SkikoRaster.java"
"$java" "${jvm_options[@]}" -cp "$media_classpath" "$root/tests/FFmpegDecoders.java"
bash "$root/scripts/verify.sh" "$app" "$run"
