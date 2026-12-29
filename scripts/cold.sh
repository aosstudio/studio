#!/usr/bin/env bash
set -euo pipefail
umask 022
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
input="$root/out/inputs"
command=${1:?Expected prepare, prepare-jbr, prepare-shared, preflight, jbr, intellij, native, studio, build or verify}
run=${2:?Provide a path under out/runs}
run=$(realpath -m -- "$run")
case "$run" in "$root/out/runs/"*) ;; *) printf 'Use a run directory under out/runs.\n' >&2; exit 2 ;; esac
case $(findmnt -no FSTYPE -T "$root/out") in tmpfs|ramfs) exit 2 ;; esac

if [[ ${STUDIO_OFFLINE:-} != 1 ]]; then
    mkdir -p -- "$run"/{home,tmp}
    exec bwrap --unshare-net --die-with-parent --ro-bind / / --proc /proc --dev /dev \
        --tmpfs "$(dirname -- "$root")" --ro-bind "$root" "$root" \
        --bind "$run" "$run" --bind "$run/tmp" /tmp \
        --setenv STUDIO_OFFLINE 1 --setenv HOME "$run/home" --setenv TMPDIR /tmp \
        --setenv LANG C.UTF-8 --setenv LC_ALL C.UTF-8 --setenv TZ UTC \
        --unsetenv JAVA_TOOL_OPTIONS --unsetenv JDK_JAVA_OPTIONS --unsetenv CLASSPATH \
        bash "$root/scripts/cold.sh" "$@"
fi

checkout="$run/checkout"
deps="$run/dependencies"
host="$deps/ubuntu"
jdk25="${BOOT_JDK:-$host/usr/lib/jvm/java-25-openjdk-amd64}"
jbr="$run/jbr/images/jdk"
jbr_source=source/jbr-4af5e1194b7f34a396bd56f25eef17624eb60400.tar.gz
sdk="$checkout/prebuilts/studio/sdk/linux"
ndk="$deps/ndk-28.2.13676358"
ndk_bin="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
adt_output="$run/compile/adt"
native_cache="$run/native-cache"
adt_target=//tools/adt/idea/studio:aosstudio-local-plugins
idea_target=//build:android_studio
entry_jdk=$jdk25
jobs=${BUILD_JOBS:-4}
SOURCE_DATE_EPOCH=$(awk -F '\t' '$1=="tools/idea" { print $4 }' "$root/locks/projects.tsv")
[[ $SOURCE_DATE_EPOCH =~ ^[0-9]+$ ]]
export SOURCE_DATE_EPOCH

release_archive() {
    local name
    name=$(awk -F '\t' -v repo="$1" '$1 == repo {print $2}' "$root/locks/releases.tsv")
    [[ -n $name && $name != */* ]]
    printf '%s/release/%s\n' "$input" "$name"
}

relocate_host_jdks() {
    local link target
    while IFS= read -r -d '' link; do
        target="$host$(readlink -- "$link")"
        if [[ -f $target ]]; then
            ln -sfn -- "$(realpath --relative-to="$(dirname -- "$link")" -- "$target")" "$link"
        fi
    done < <(find "$host/usr/lib/jvm" -type l -lname '/etc/java-*' -print0)
}

prepare_jbr() {
    local package
    (
        cd -- "$input"
        awk -v source="$jbr_source" -v boot="${BOOT_JDK:-}" \
            '$2 == source || (boot == "" && $2 ~ /^ubuntu\/boot\/openjdk-25-/)' \
            "$root/locks/inputs.sha256" | sha256sum --check --strict --quiet
    )
    mkdir -p "$run/logs" "$run/jbr-source"
    if [[ -z ${BOOT_JDK:-} ]]; then
        mkdir -p "$host"
        for package in "$input"/ubuntu/boot/openjdk-25-*.deb; do
            dpkg-deb -x "$package" "$host"
        done
        relocate_host_jdks
    fi
    "$jdk25/bin/java" -version
    tar -xzf "$input/$jbr_source" --strip-components=1 -C "$run/jbr-source"
}

prepare_shared() {
    local layoutlib="$checkout/prebuilts/studio/layoutlib"
    local resources=layoutlib/layoutlib-java-resources.tar.gz
    local archive
    archive=$(release_archive ndk)
    (
        cd -- "$input"
        for path in "release/${archive##*/}" "$resources"; do
            awk -v path="$path" '$2 == path' "$root/locks/inputs.sha256" | sha256sum --check --strict --quiet
        done
    )
    mkdir -p "$sdk" "$layoutlib" "$deps" "$run/logs"
    unzip -q "$archive" '*/bin/llvm-strip' -d "$deps"
    tar -xzf "$input/$resources" -C "$layoutlib" build.prop
    SDK_HOST=x86_64-linux-gnu python3 "$root/scripts/studio_sdk.py" "$input" "$deps/feed" "$sdk"
}

prepare() {
    local tool source_patch
    for tool in gcc g++ make autoconf bison file pkg-config zip unzip patch dpkg-deb jq python3 rg xmllint xwininfo; do
        if ! command -v "$tool" >/dev/null; then
            printf 'Missing host tool: %s\n' "$tool" >&2
            return 1
        fi
    done
    [[ ! -e $run/prepared ]]
    mkdir -p "$checkout" "$deps" "$host" "$sdk" "$run/logs"
    if [[ ! -e $run/sources-unpacked ]]; then
        (cd -- "$input" && sha256sum --check --strict --quiet "$root/locks/inputs.sha256")
        tar -xf "$input/registries/registries.tar" -C "$deps"
        tar -xf "$input/maven/maven.tar" -C "$deps"
        tar -xf "$input/toolchains/toolchains.tar" -C "$deps"
        tar -xf "$input/overrides/overrides.tar" -C "$deps"
        mkdir -p "$deps/re2" "$deps/jbr-repository"
        tar -xzf "$deps/re2.tar.gz" --strip-components=1 -C "$deps/re2"
        install -m 644 "$root/assets/overrides/jbr.BUILD.bazel" "$deps/jbr-repository/BUILD.bazel"
        install -m 644 "$root/assets/overrides/worker-maven.BUILD.bazel" "$deps/worker-maven/BUILD.bazel"
        touch "$deps/jbr-repository/WORKSPACE" "$deps/worker-maven/WORKSPACE.bazel"
        tar -xf "$input/workspace/workspace.tar" -C "$checkout"
        install -Dm 644 "$root/assets/overrides/r8.BUILD.bazel" "$checkout/prebuilts/r8/BUILD.bazel"
        # Match the TensorFlow metadata version selected by tools/base/bazel/maven.
        sed -i 's#tensorflow-lite-metadata/0\.1\.0-rc2/tensorflow-lite-metadata-0\.1\.0-rc2\.jar#tensorflow-lite-metadata/0.2.0/tensorflow-lite-metadata-0.2.0.jar#' \
            "$checkout/prebuilts/tools/common/m2/BUILD"
        local skylib="$checkout/prebuilts/tools/common/external-src-archives/bazel-skylib/bazel-skylib-1.6.1"
        tar -xzf "$deps/distdir/bazel-skylib-1.6.1.tar.gz" -C "$skylib" MODULE.bazel WORKSPACE
        local layoutlib="$checkout/prebuilts/studio/layoutlib"
        mkdir -p "$layoutlib/licenses/fonts"
        tar -xzf "$input/layoutlib/layoutlib-java-resources.tar.gz" -C "$layoutlib"
        install -m 644 -- "$input/layoutlib/"{emoji-compat.LICENSE_OFL,emoji-compat.LICENSE_UNICODE,notosanshanifirohingya.NOTICE} \
            "$layoutlib/licenses/fonts/"
        while IFS=$'\t' read -r path commit url epoch archive; do
            [[ $commit =~ ^[0-9a-f]{40}$ && $url == https://* && $epoch =~ ^[0-9]+$ ]]
            mkdir -p -- "$checkout/$path"
            tar -xzf "$input/source/$archive.tar.gz" -C "$checkout/$path"
            for source_patch in "$root/patches/$archive.patch" "$root/patches/$archive"/*.patch; do
                [[ -f $source_patch ]] || continue
                patch --batch --forward --fuzz=0 --no-backup-if-mismatch -p1 \
                    -d "$checkout/$path" < "$source_patch"
            done
        done < "$root/locks/projects.tsv"
        cp -- "$root/locks/inputs.sha256" "$run/sources-unpacked"
    fi
    cmp -- "$root/locks/inputs.sha256" "$run/sources-unpacked"
    python3 "$root/scripts/link-workspace.py" "$root/locks/studio-2026.2.2.xml" "$checkout"
    install -d "$checkout/aosstudio/native"
    install -m 644 "$root/assets/native/"{BUILD.bazel,shards.bzl} "$checkout/aosstudio/native/"
    for package in "$input"/ubuntu/boot/*.deb; do
        dpkg-deb -x "$package" "$host"
    done
    relocate_host_jdks
    "${jdk25}/bin/java" -version
    mkdir -p "$deps/jdk21"
    tar -xzf "$(release_archive jdk)" -C "$deps/jdk21"
    tar -xzf "$(release_archive r8)" --strip-components=1 \
        -C "$checkout/prebuilts/r8" --wildcards '*/lib/*' '*/LICENSE' '*/LIBRARY-LICENSE'
    unzip -q "$(release_archive ndk)" -d "$deps"
    SDK_HOST=x86_64-linux-gnu python3 "$root/scripts/studio_sdk.py" "$input" "$deps/feed" "$sdk"
    mkdir -p "$checkout/prebuilts/studio/jdk/"{jdk8,jdk21,jbrjdk-next}
    ln -s "$host/usr/lib/jvm/java-11-openjdk-amd64" "$checkout/prebuilts/studio/jdk/jdk11/linux"
    ln -s "$host/usr/lib/jvm/java-17-openjdk-amd64" "$checkout/prebuilts/studio/jdk/jdk17/linux"
    ln -s "$host/usr/lib/jvm/java-8-openjdk-amd64" "$checkout/prebuilts/studio/jdk/jdk8/linux"
    ln -s "$deps/jdk21" "$checkout/prebuilts/studio/jdk/jdk21/linux"
    ln -s "$deps/jdk21" "$checkout/prebuilts/studio/jdk/jbr-next/linux"
    ln -s "$run/current-jbr" "$checkout/prebuilts/studio/jdk/jbr25/linux"
    ln -s "$run/current-jbr" "$checkout/prebuilts/studio/jdk/jbrjdk-next/linux"
    ln -s "$jdk25" "$run/current-jbr"
    for path in bin conf include jmods legal lib release; do
        ln -s "$run/current-jbr/$path" "$deps/jbr-repository/$path"
    done
    "$sdk/build-tools/36.0.0/aapt2" version
    "$ndk_bin/clang" --version
    "$ndk_bin/llvm-strip" --version
    touch "$run/prepared"
}

bazel() {
    local workspace=$1
    local output=$2
    shift 2
    local -a distdirs=("--distdir=$deps/distdir")
    local patch_dir
    shopt -s globstar nullglob
    for patch_dir in "$deps"/bcr-patches/*; do
        distdirs+=("--distdir=$patch_dir")
    done
    if [[ $workspace == adt ]]; then
        for patch_dir in "$deps"/registry-adt/modules/*/*/{patches,overlay,overlay/**/*}; do
            if [[ -d $patch_dir ]]; then distdirs+=("--distdir=$patch_dir"); fi
        done
    fi
    local -a options=(--repository_disable_download "${distdirs[@]}"
        --lockfile_mode=off --java_runtime_version=local_jdk --tool_java_runtime_version=local_jdk
        "--action_env=SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH"
        --java_language_version=25 --tool_java_language_version=25 "--repo_env=JAVA_HOME=$entry_jdk")
    if [[ $1 == build ]]; then
        # Drain multiplex workers before the batch JVM runs shutdown hooks.
        options+=(--worker_quit_after_build)
    fi
    local toolchain_home
    local version
    # A hostless file URI can crash Bazel's download progress callback.
    local registry="file://localhost$deps"
    if [[ $workspace == idea ]]; then
        version=9.1.0
        toolchain_home="$checkout/tools/idea"
        options+=(--registry="$registry/registry-idea" --incompatible_autoload_externally=
            --extra_toolchains=@@rules_cc++cc_configure_extension+local_config_cc_toolchains//:cc-toolchain-k8
            --java_header_compilation=false
            --@rules_jvm//:default-javac-opts=@community//:default-javac-opts
            --@rules_jvm//:default-kotlinc-opts=@community//:k25)
    else
        version=9.3.0
        toolchain_home=$checkout
        options+=(--registry="$registry/registry-adt"
            --override_module="re2=$deps/re2"
            --override_repository="rules_java++toolchains+remotejdk25_linux=$deps/jbr-repository"
            --override_repository="rules_jvm_external++maven+bazel_worker_maven=$deps/worker-maven"
            --noexperimental_collect_system_network_usage --noincompatible_disallow_empty_glob
            "--incompatible_autoload_externally=+@rules_cc,+@rules_java,+py_runtime,+py_library,+py_binary,+py_test,+sh_library,+sh_binary,+sh_test,+proto_library,+ProtoInfo,+java_proto_library,+cc_proto_library,+java_lite_proto_library"
            --noincompatible_disable_autoloads_in_main_repo --define=always_true=true --define=grpc_no_ares=true
            "--android_platforms=@rules_android//:x86,@rules_android//:x86_64,@rules_android//:armeabi-v7a,@rules_android//:arm64-v8a"
            "--repo_env=GOPROXY=file://$deps/go-proxy" --repo_env=GOSUMDB=off "--repo_env=ANDROID_HOME=$sdk"
            "--repo_env=ANDROID_NDK_HOME=$ndk" --//tools/base/bazel:without-vendor)
    fi
    (
        cd -- "$toolchain_home"
        export JAVA_HOME=$entry_jdk
        "$input/bazel/bazel_nojdk-$version-linux-x86_64" --batch \
            --output_user_root="$run/bazel-$version" --output_base="$output" \
            --server_javabase="$entry_jdk" --nosystem_rc --nohome_rc --noworkspace_rc \
            "$@" "${options[@]}"
    )
}

check_graph() {
    local workspace=$1
    local output=$2
    local target=$3
    local tree=$checkout
    if [[ $workspace == idea ]]; then tree="$checkout/tools/idea"; fi
    {
        bazel "$workspace" "$output" aquery --keep_going --output=jsonproto --include_commandline=false "deps($target)" \
            > "$run/logs/$workspace-graph.json"
    } 2>&1 | tee "$run/logs/$workspace-analysis.log" >&2
    bash "$root/scripts/check-graph.sh" "$run/logs/$workspace-graph.json" "$tree" "$output"
}

configure_jbr() {
    local host_triplet
    local -a configure_options=()
    host_triplet=$(gcc -dumpmachine)
    if [[ -n ${BOOT_JDK:-} ]]; then
        # In containers on WSL, use the native compiler triplet for the Linux userspace.
        configure_options+=(--build="$host_triplet")
    fi
    if [[ $host_triplet == *-linux-gnu ]]; then
        # Omit unpublished DWARF before linking so it cannot change the JVM build ID or JMOD debuglink.
        configure_options+=(--with-native-debug-symbols=none)
    fi
    mkdir -p "$run/jbr"
    (
        cd -- "$run/jbr"
        bash "$run/jbr-source/configure" --with-boot-jdk="$jdk25" --with-debug-level=release \
            --without-version-pre --with-version-opt=aosstudio \
            --disable-warnings-as-errors --disable-javac-server \
            --with-source-date="$SOURCE_DATE_EPOCH" --with-build-user=aosstudio \
            --with-vendor-name="JetBrains s.r.o." "${configure_options[@]}"
    ) 2>&1 | tee "$run/logs/jbr-configure.log"
}

preflight() {
    [[ -f $run/prepared && ! -e $run/preflight-passed ]]
    prepare_jbr
    configure_jbr
    touch "$run/jbr-configured"
    check_graph idea "$run/analysis/idea" "$idea_target"
    touch "$run/preflight-passed"
}

build_jbr() {
    test -f "$run/jbr-source/configure"
    if [[ ! -e $run/jbr-configured ]]; then
        configure_jbr
        touch "$run/jbr-configured"
    fi
    if [[ ! -e $run/jbr-built ]]; then
        make -C "$run/jbr" images JOBS="$jobs" 2>&1 | tee "$run/logs/jbr-build.log"
        test -x "$jbr/bin/java"
        touch "$run/jbr-built"
    fi
}

use_jbr() {
    test -x "$jbr/bin/java"
    ln -sfn "$jbr" "$run/current-jbr"
    entry_jdk=$jbr
}

build_intellij() {
    [[ -f $run/prepared && ! -e $run/build-completed ]]
    use_jbr
    local platform="$checkout/prebuilts/studio/intellij-sdk"
    local idea_output="$run/compile/idea"
    if [[ ! -e $run/preflight-passed ]]; then
        check_graph idea "$run/analysis/idea" "$idea_target"
        touch "$run/preflight-passed"
    fi
    if [[ ! -e $run/compile-started ]]; then
        test ! -e "$idea_output"
        touch "$run/compile-started"
    fi
    if [[ ! -e $run/idea-built ]]; then
        bazel idea "$idea_output" build --jobs="$jobs" --worker_max_multiplex_instances=JvmCompile=3 \
            "$idea_target" 2>&1 | tee "$run/logs/idea-build.log"
        touch "$run/idea-built"
    fi
    if [[ ! -e $run/platform-ready ]]; then
        bash "$root/scripts/export-platform.sh" "$checkout" "$idea_output" "$jbr" "$run"
        test -s "$platform/spec.bzl"
        touch "$run/platform-ready"
    fi
}

prepare_adt_build() {
    [[ -f $run/prepared && ! -e $run/build-completed ]]
    use_jbr
    test -s "$checkout/prebuilts/studio/intellij-sdk/spec.bzl"
    if [[ ! -e $run/adt-compile-started ]]; then
        test ! -e "$adt_output"
        touch "$run/adt-compile-started"
    fi
}

preflight_adt() {
    if [[ ! -e $run/adt-graph-passed ]]; then
        check_graph adt "$run/analysis/adt-built-platform" "$adt_target"
        touch "$run/adt-graph-passed"
    fi
}

build_native() {
    local shard=${1:?Missing native shard}
    case $shard in host|x86|x86_64|armeabi-v7a|arm64-v8a) ;; *) exit 2 ;; esac
    prepare_adt_build
    if [[ $shard == host ]]; then
        preflight_adt
        # Select internal Protobuf executables in the same exec configuration used by ADT.
        bazel adt "$adt_output" build --jobs="$jobs" --disk_cache="$native_cache" \
            --check_visibility=false //aosstudio/native:host-tools 2>&1 | tee "$run/logs/native-host.log"
        return
    fi
    bazel adt "$adt_output" build --jobs="$jobs" --disk_cache="$native_cache" \
        --check_visibility=false "--output_groups=native_${shard//-/_}" \
        //aosstudio/native:android-shards 2>&1 | tee "$run/logs/native-$shard.log"
}

build_plugins() {
    prepare_adt_build
    preflight_adt
    local -a cache_options=()
    if [[ -d $native_cache ]]; then
        # Repack ZIPs locally instead of transferring another copy of the plugin bundle.
        cache_options=(--disk_cache="$native_cache" '--modify_execution_info=^zipper$=+no-cache')
    fi
    bazel adt "$adt_output" build --jobs="$jobs" "${cache_options[@]}" "$adt_target" \
        2>&1 | tee "$run/logs/adt-build.log"
    local plugins
    plugins=$(realpath "$checkout/bazel-bin/tools/adt/idea/studio/aosstudio-local-plugins.zip")
    bash "$root/scripts/assemble.sh" "$checkout" "$plugins" "$run/AOSStudio"
}

build_studio() {
    local app="$run/AOSStudio" strip_root="$run/AOSStudio"
    test -x "$ndk_bin/llvm-strip"
    test -x "$jbr/bin/java"
    if [[ -n ${1:-} ]]; then
        test ! -e "$app"
        tar --zstd -xf "$1" -C "$run"
        test ! -e "$app/jbr"
        strip_root="$app/jbr"
    else
        build_plugins
    fi
    cp -a --reflink=auto "$jbr" "$app/jbr"
    rm -f -- "$app/jbr/lib/src.zip"
    find "$app/jbr" -type f -name '*.debuginfo' -delete
    # The Android plugin includes executables and shared libraries for four Android ABIs.
    find "$strip_root" -type f -exec file -N -0 -0 -- {} + |
        while IFS= read -r -d '' native_path && IFS= read -r -d '' description; do
            case $description in
                ELF\ *executable*|ELF\ *'shared object'*)
                    "$ndk_bin/llvm-strip" --strip-unneeded --remove-section=.gnu_debuglink -- "$native_path"
                    ;;
            esac
        done
    python3 "$root/scripts/host_tools.py" x86_64-linux-gnu "$root/out/inputs" "$app"
    python3 "$root/scripts/write-about-notices.py" "$app"
    printf '%s\n' "$app/bin/aosstudio"
    touch "$run/build-completed"
}

case $command in
    prepare) prepare ;;
    prepare-jbr) prepare_jbr ;;
    prepare-shared) prepare_shared ;;
    preflight) preflight ;;
    jbr) build_jbr ;;
    intellij) build_intellij ;;
    native) build_native "${3:-}" ;;
    studio) build_studio "${3:-}" ;;
    build)
        test -f "$run/preflight-passed"
        build_jbr
        build_intellij
        build_studio
        ;;
    verify)
        test -f "$run/build-completed"
        app=$(realpath -e -- "${3:-$run/AOSStudio}")
        case "$app" in "$run/"*) ;; *) printf 'Use an application directory under the run directory.\n' >&2; exit 2 ;; esac
        bash "$root/scripts/verify.sh" "$app" "$run"
        ;;
    *) exit 2 ;;
esac
