#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
component=${1:?Supply the Layoutlib component}
source=$(realpath -e -- "${2:?Supply the prepared AOSP source directory}")
output=$(realpath -m -- "${3:?Supply the Layoutlib output directory}")
jbr=$(realpath -e -- "${4:?Supply the Linux x86-64 glibc JBR directory}")
jobs=${BUILD_JOBS:-4}
# Commit time of frameworks/layoutlib at android-17.0.0_r2.
read -r epoch < "$root/locks/layoutlib-source-date-epoch"
[[ $(uname -m) == x86_64 && $jobs =~ ^[1-9][0-9]*$ && $epoch =~ ^[0-9]+$ ]]
native_variant=
host_dir=
case "$component" in
    native)
        analysis=(--setenv SOONG_PARTIAL_ANALYSIS layoutlib_jni --unsetenv SOONG_SPLIT_ALL_VARIANTS)
        targets=(layoutlib_jni)
        read -r inputs_digest < "$root/locks/layoutlib-native-x86_64-linux-gnu.inputs.sha256"
        native_variant=linux_glibc_x86_64
        host_dir=linux-x86
        ;;
    x86_64-linux-musl|aarch64-linux-musl|aarch64-linux-gnu)
        arch=arm64
        [[ $component != x86_64-* ]] || arch=x86_64
        os=linux_musl
        [[ $component != *-gnu ]] || os=linux_glibc
        analysis=(--setenv SOONG_PARTIAL_ANALYSIS layoutlib_jni --unsetenv SOONG_SPLIT_ALL_VARIANTS
            --setenv HOST_CROSS_OS "$os" --setenv HOST_CROSS_ARCH "$arch")
        targets=(layoutlib_jni)
        inputs_digest=
        native_variant="${os}_${arch}"
        host_dir=linux-arm64
        [[ $os != linux_musl ]] || host_dir=linux_musl-arm64
        [[ $arch != x86_64 ]] || host_dir=linux_musl-x86
        ;;
    windows-arm64)
        analysis=(--setenv SOONG_PARTIAL_ANALYSIS layoutlib_jni --unsetenv SOONG_SPLIT_ALL_VARIANTS
            --setenv HOST_CROSS_OS windows --setenv HOST_CROSS_ARCH arm64)
        targets=(layoutlib_jni)
        inputs_digest=
        ;;
    common)
        targets=(layoutlib layoutlib-res)
        # Activate the runtime variants needed during dependency analysis. The
        # two Ninja targets still build only the shared Java and resource outputs.
        roots=layoutlib,layoutlib_jni,libandroid_runtime,layoutlib_create,temp_layoutlib,layoutlib_create-classpath,conscrypt-for-host,core-icu4j-for-host,core-libart-for-host,ext,framework-all,iconloader_base,icu4j-icudata-jarjar,icu4j-icutzdata-jarjar,aosstudio-layoutlib-atf,layoutlib-res,sdk_platforms_data_res,layoutlib-overlays-sources,framework-res-dynamiccolors-zip,device-overlays
        analysis=(--setenv SOONG_PARTIAL_ANALYSIS "$roots" --unsetenv SOONG_SPLIT_ALL_VARIANTS)
        read -r inputs_digest < "$root/locks/layoutlib-common-source.inputs.sha256"
        ;;
    *) exit 2 ;;
esac
test -x "$jbr/bin/java"
test ! -e "$source/external/dng_sdk"
# Soong identifies Java tools and their sandbox inputs by this JDK 25 path.
java_home=prebuilts/jdk/jdk25/linux-x86
mkdir -p -- "$output"/{home,python,tmp} "$source/out" "$source/$java_home"
for path in "$source" "$output"; do
    case $(findmnt -no FSTYPE -T "$path") in tmpfs|ramfs) exit 2 ;; esac
done
ln -sfn -- /mnt/layoutlib/prebuilts/build-tools/path/linux-x86/python3 "$output/python/python3"

# shellcheck disable=SC2016
exec bwrap --unshare-net --die-with-parent --ro-bind / / --dev /dev --proc /proc \
    --tmpfs /mnt --ro-bind "$source" /mnt/layoutlib \
    --bind "$output" /mnt/layoutlib/out \
    --bind "$output/tmp" /tmp \
    --ro-bind "$jbr" "/mnt/layoutlib/$java_home" \
    --chdir /mnt/layoutlib --setenv HOME /mnt/layoutlib/out/home \
    --setenv TMPDIR /mnt/layoutlib/out/tmp --setenv PATH "/mnt/layoutlib/$java_home/bin:/mnt/layoutlib/out/python:$PATH" \
    --setenv LC_ALL C.UTF-8 --setenv TZ UTC \
    --setenv SOURCE_DATE_EPOCH "$epoch" --setenv BUILD_DATETIME "$epoch" \
    --setenv BUILD_NUMBER AOSStudioLayoutlib --setenv OUT_DIR out \
    --setenv TARGET_PRODUCT aosp_arm64 --setenv TARGET_RELEASE aosp_current \
    --setenv TARGET_BUILD_VARIANT userdebug --unsetenv USE_HOST_MUSL \
    --setenv OVERRIDE_ANDROID_JAVA_HOME "$java_home" \
    --setenv SOONG_NINJA ninja --setenv GOMAXPROCS "$jobs" --setenv GOMEMLIMIT 8GiB \
    "${analysis[@]}" \
    --setenv SOONG_INCREMENTAL_ANALYSIS false --setenv USE_RBE false \
    --setenv ALLOW_MISSING_DEPENDENCIES true \
    bash -ec '
        set -o pipefail
        component=$1 jobs=$2 inputs_digest=$3 native_variant=$4 host_dir=$5
        shift 5
        targets=("$@")
        build/soong/soong_ui.bash --make-mode --soong-only --skip-ninja --skip-soong-tests \
            -j"$jobs" "${targets[@]}"
        ninja=prebuilts/build-tools/linux-x86/bin/ninja
        graph=out/combined-aosp_arm64.ninja
        if [[ -n $native_variant ]]; then
            libraries=(out/host/"$host_dir"/lib64/{layoutlib_jni,libandroid_runtime}.so)
            targets=("${libraries[@]}")
        fi
        if [[ -n $native_variant ]]; then
            mkdir -p out/native
        elif [[ $component == windows-arm64 ]]; then
            libraries=(out/host/windows-arm64/lib64/{layoutlib_jni,libandroid_runtime}.dll)
            targets=("${libraries[@]}")
        fi
        input_targets=("${targets[@]}")
        if [[ $component == common ]]; then
            # Include the source API checks that the Layoutlib phony targets
            # omit from the input listing.
            api=out/soong/.intermediates/frameworks/base/api
            input_targets+=("$api"/{api,system-api,module-lib-api}-stubs-docs-non-updatable/android_common/everything/check_last_released_api.timestamp)
        fi
        "$ninja" -f "$graph" -t inputs "${input_targets[@]}" |
            awk '\''!/^out\// && !/^\/mnt\/layoutlib\/out\// {
                sub(/^\/mnt\/layoutlib\//, "")
                print
            }'\'' | LC_ALL=C sort -u > "out/$component-source-inputs.txt"
        # The partial graph can omit unrelated modules. Check the expected input set.
        if [[ -n $inputs_digest ]]; then
            printf "%s  %s\n" "$inputs_digest" "out/$component-source-inputs.txt" | sha256sum --check --strict
        fi
        "$ninja" -f "$graph" -t commands "${targets[@]}" > "out/$component-commands.txt"
        if grep -E "external/dng_sdk|libdng_sdk|SkRawCodec[.]cpp|prebuilts/cmdline-tools/tools|atf_classes_557133692[.]jar|module .* missing dependencies" "out/$component-commands.txt"; then
            exit 1
        fi
        "$ninja" -f "$graph" -d keepdepfile -n -j"$jobs" "${targets[@]}" > "out/$component-dry-run.log"
        "$ninja" -f "$graph" -d keepdepfile -j"$jobs" "${targets[@]}" 2>&1 | tee "out/$component-build.log"
        if [[ $component == windows-arm64 ]]; then
            mkdir -p out/layoutlib-windows-arm64
        else
            mkdir -p "out/$component"
        fi
        notice=out/host/linux-x86/bin/textnotice
        metadata=out/soong/.intermediates/frameworks
        if [[ -n $native_variant ]]; then
            layoutlib_lic="$metadata/layoutlib/layoutlib_jni/${native_variant}_shared/meta_lic"
            android_lic="$metadata/base/core/jni/libandroid_runtime/${native_variant}_shared/meta_lic"
            "$ninja" -f "$graph" -j"$jobs" "$notice" "$layoutlib_lic" "$android_lic"
            "$notice" -strip_prefix "out/host/$host_dir/" -o out/native/layoutlib_jni.so.txt "$layoutlib_lic"
            "$notice" -strip_prefix "out/host/$host_dir/" -o out/native/libandroid_runtime.so.txt "$android_lic"
            llvm=prebuilts/clang/host/linux-x86/clang-r596125/bin
            case "$component" in
                native|x86_64-linux-musl) machine=EM_X86_64 ;;
                aarch64-*) machine=EM_AARCH64 ;;
            esac
            libc=libc.so.6
            if [[ $component == *-musl ]]; then
                libc="libc.musl-${component%%-*}.so.1"
            fi
            for library in "${libraries[@]}"; do
                if grep -aEq "external/dng_sdk/|Adobe DNG SDK" "$library"; then
                    printf "Unexpected Adobe DNG SDK code in %s\n" "$library" >&2
                    exit 1
                fi
                "$llvm/llvm-readobj" --file-headers "$library" | grep -F "Machine: $machine"
                "$llvm/llvm-readelf" -d "$library" | grep -F "Shared library: [$libc]"
                install -m755 "$library" out/native/
                "$llvm/llvm-strip" --strip-unneeded --remove-section=.gnu_debuglink "out/native/${library##*/}"
            done
            if [[ $component == aarch64-linux-gnu ]]; then
                # Debian uses the same copyright file for these LLVM runtime packages.
                for library in layoutlib_jni.so libandroid_runtime.so; do
                    printf "\nDebian LLVM runtime notices\n\n" >> "out/native/$library.txt"
                    cat prebuilts/layoutlib-arm64-gnu/usr/share/doc/libclang-rt-19-dev/copyright >> "out/native/$library.txt"
                done
            fi
        elif [[ $component == windows-arm64 ]]; then
            layoutlib_lic="$metadata/layoutlib/layoutlib_jni/windows_arm64_shared/meta_lic"
            android_lic="$metadata/base/core/jni/libandroid_runtime/windows_arm64_shared/meta_lic"
            "$ninja" -f "$graph" -j"$jobs" "$notice" "$layoutlib_lic" "$android_lic"
            destination=out/layoutlib-windows-arm64
            "$notice" -strip_prefix out/host/windows-arm64/ -o "$destination/layoutlib_jni.dll.txt" "$layoutlib_lic"
            "$notice" -strip_prefix out/host/windows-arm64/ -o "$destination/libandroid_runtime.dll.txt" "$android_lic"
            for library in "${libraries[@]}"; do
                install -m755 "$library" "$destination/"
                prebuilts/llvm-mingw/bin/llvm-strip --strip-debug "$destination/${library##*/}"
                prebuilts/llvm-mingw/bin/llvm-readobj --file-headers "$destination/${library##*/}" |
                    grep -F "Machine: IMAGE_FILE_MACHINE_ARM64"
            done
        else
            install -m644 out/host/linux-x86/framework/layoutlib.jar out/common/
            install -m644 out/soong/.intermediates/frameworks/layoutlib/layoutlib-res/linux_glibc_common/gen/res.zip out/common/
            # Studio retains the upstream Layoutlib notice. Carry the additional
            # notices from the selected sources and the public ATF import here.
            install -d out/common/notices
            install -m644 external/conscrypt/LICENSE out/common/notices/layoutlib-conscrypt.txt
            install -m644 external/cronet/stable/LICENSE out/common/notices/layoutlib-cronet.txt
            install -m644 external/perfetto/LICENSE out/common/notices/layoutlib-perfetto.txt
            install -m644 frameworks/layoutlib/atf-4.1.1.LICENSE out/common/notices/accessibility-test-framework.txt
            for text in build/soong/licenses/LICENSE frameworks/base/NOTICE frameworks/base/core/res/NOTICE; do
                printf "\n%s\n\n" "$text"
                cat "$text"
            done > out/common/notices/framework_res.jar.txt
            cp -aT frameworks/layoutlib/bridge/bridge_client/src out/common/bridge-client
        fi
    ' bash "$component" "$jobs" "$inputs_digest" "$native_variant" "$host_dir" "${targets[@]}"
