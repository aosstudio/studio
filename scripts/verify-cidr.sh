#!/usr/bin/env bash
set -euo pipefail
app=${1:?Missing application directory}
plugin="$app/plugins/android-ndk"
debugger="$plugin/resources/lldb"
notices="$app/license/third-party-libraries.html"
unzip -p "$plugin/lib/android-ndk.jar" META-INF/plugin.xml | grep -F '<id>com.android.tools.ndk</id>'
for notice in 'lib/android-ndk.jar!/LICENSE' 'lib/android-ndk.jar!/icons/seti/LICENSE.txt' \
    clang/share/licenses/llvm/LICENSE.TXT resources/lldb/share/licenses/{lldb/LICENSE.TXT,llvm-symbolizer.txt}; do
    grep -Fq "plugins/android-ndk/$notice" "$notices"
done
for abi in arm64-v8a armeabi-v7a x86 x86_64; do
    test -s "$debugger/android/$abi/bin/lldb-server"
    test -s "$debugger/android/$abi/share/licenses/lldb/LICENSE.TXT"
done
for tool in "$plugin"/clang/bin/{clangd,clang-format} "$debugger"/bin/{lldb,lldb-dap,llvm-symbolizer}; do
    "$tool${2:-}" --version
done
