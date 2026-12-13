#!/usr/bin/env bash
set -euo pipefail
umask 022
export LC_ALL=C TZ=UTC VSLANG=1033

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing Windows host triplet}
source_archive=$(realpath -e -- "${2:?Missing locked JBR source archive}")
boot_archive=$(realpath -e -- "${3:?Missing locked Boot JDK archive}")
work=$(realpath -m -- "${4:?Missing JBR work directory}")
case "$target:$(uname -s)" in
    x86_64-windows:MSYS* | x86_64-windows:MINGW* | x86_64-windows:UCRT* | \
    aarch64-windows:MSYS* | aarch64-windows:MINGW* | aarch64-windows:UCRT*) ;;
    *) printf 'Host environment does not match %s\n' "$target" >&2; exit 2 ;;
esac
arch=${target%-windows}
read -r boot_sha boot_url < <(awk -F '\t' -v target="$target" '$1 == target { print $2, $3 }' "$root/locks/windows-boot-jdk.tsv")
test "${boot_archive##*/}" = "${boot_url##*/}"
source_sha=$(awk -v file="source/${source_archive##*/}" '$2 == file && $2 ~ /^source\/jbr-/ { print $1 }' "$root/locks/inputs.sha256")
printf '%s  %s\n' "$source_sha" "$source_archive" "$boot_sha" "$boot_archive" | sha256sum --check --strict

mkdir -p "$work"/{source,build,tmp}
export TMPDIR="$work/tmp" TEMP TMP
TEMP=$(cygpath -w "$TMPDIR")
TMP=$TEMP
if [[ ! -f $work/source/configure ]]; then
    tar -xzf "$source_archive" --strip-components=1 -C "$work/source"
    # The Windows resource macros encode the copyright character as byte 0xa9.
    # https://bugs.openjdk.org/browse/JDK-8301971
    resource_rules="$work/source/make/common/native/CompileFile.gmk"
    sed -i '/_RCFLAGS).*_SYSROOT_CFLAGS).*CC_OUT_OPTION/s/_RC) /_RC) -c1252 /' "$resource_rules"
    grep -Fq '_RC) -c1252' "$resource_rules"
    # The generated classlist otherwise depends on the host console encoding and JIT.
    # https://bugs.openjdk.org/browse/JDK-8378371
    classlist_rules="$work/source/make/GenerateLinkOptData.gmk"
    sed -i '/-Duser.language=en -Duser.country=US/s//& -Xint -Dstdin.encoding=UTF-8 -Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8/' \
        "$classlist_rules"
    # jlink consumes the trace signatures. The resolution result can vary between builds.
    sed -i -f - "$classlist_rules" <<'SED'
/^\t$(GREP) -v HelloClasslist \$@\.raw\.2/i\
\t$(SED) -i -E 's/^(\\[(LF|SPECIES)_RESOLVE\\] .*) \\((success|fail)\\)(\\r?)$$/\\1\\4/' $(JLI_TRACE_FILE)
SED
    # The JVM also reads the ANSI code page for native file names.
    # Apply UTF-8 to the build-only launcher used to generate the classlist.
    # https://bugs.openjdk.org/browse/JDK-8209381
    cat > "$work/source/make/data/interim-java-codepage.manifest" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
    </windowsSettings>
  </application>
</assembly>
XML
    sed -i -f - "$work/source/make/InterimImage.gmk" <<'SED'
s|^    DEPS := |    DEPS := $(TOPDIR)/make/data/interim-java-codepage.manifest |
/^    PRE_COMMAND :=/a\
    POST_COMMAND := $(MT) -nologo -updateresource:"$(INTERIM_IMAGE_DIR)/bin/java.exe" \\\
        -manifest "$(TOPDIR)/make/data/interim-java-codepage.manifest", \\
SED
fi
if [[ ! -f $work/boot/bin/javac.exe ]]; then
    unpacked=$(mktemp -d "$work/.boot.XXXXXXXX")
    if [[ $boot_archive == *.zip ]]; then
        unzip -q "$boot_archive" -d "$unpacked"
        boot=("$unpacked"/jdk-*)
    else
        tar -xzf "$boot_archive" -C "$unpacked"
        boot=("$unpacked"/jbrsdk-*)
    fi
    test -f "${boot[0]}/bin/javac.exe"
    mv -- "${boot[0]}" "$work/boot"
    rmdir -- "$unpacked"
fi

epoch=$(awk -F '\t' '$1 == "tools/idea" { print $4 }' "$root/locks/projects.tsv")
export SOURCE_DATE_EPOCH="$epoch"
cd -- "$work/build"
if [[ ! -f spec.gmk ]]; then
    configure_args=()
    if [[ $arch == x86_64 ]]; then
        sdk_dir=$(cygpath -u "$(printenv 'ProgramFiles(x86)')")
        configure_args+=("--with-ucrt-dll-dir=$sdk_dir/Windows Kits/10/Redist/10.0.26100.0/ucrt/DLLs/x64")
    else
        # The runner's installed ARM64 import libraries use different GDI32 and Shell32 hints.
        sdk_package=microsoft.windows.sdk.cpp.arm64
        sdk_version=10.0.26100.9457
        sdk_file="$sdk_package.$sdk_version.nupkg"
        sdk_sha=a53006db28d7beb3125228b7bdb00b33fbaf11475b1f6be7c4923ed693c33998
        sdk_url="https://api.nuget.org/v3-flatcontainer/$sdk_package/$sdk_version/$sdk_file"
        # Fetch the licensed SDK directly from Microsoft's package registry.
        GITHUB_REPOSITORY='' PYTHONPATH="$(cygpath -m "$root/build-common/python")" \
            "${PYTHON:-python}" -c 'import sys; from pathlib import Path; from build_common.fetch import fetch_verified; fetch_verified(Path(sys.argv[1]), sys.argv[2], sys.argv[3])' \
            "$work/$sdk_file" "$sdk_url" "$sdk_sha"
        unzip -oq "$work/$sdk_file" 'c/ucrt/arm64/*' 'c/um/arm64/*' -d "$work/sdk"
        sdk_lib_dir=$(cygpath -u "$(cygpath -d "$work/sdk/c")")
        configure_args+=("--with-extra-ldflags=-libpath:$sdk_lib_dir/ucrt/arm64 -libpath:$sdk_lib_dir/um/arm64")
    fi
    bash "$work/source/configure" --build="$arch-pc-mingw32" --openjdk-target="$arch-pc-mingw32" \
        --with-boot-jdk="$work/boot" --with-toolchain-version=2026 \
        --with-debug-level=release --with-native-debug-symbols=none --disable-cds-archive \
        --disable-warnings-as-errors --disable-javac-server --without-version-pre \
        --with-version-opt=aosstudio --with-vendor-name="JetBrains s.r.o." \
        --with-source-date="$epoch" --with-build-user=aosstudio "${configure_args[@]}"
fi
grep -E "^OPENJDK_TARGET_CPU[[:space:]]*:=[[:space:]]*$arch$" spec.gmk
if ! grep -Eq '^CC_VERSION_NUMBER[[:space:]]*:=[[:space:]]*19\.52\.37032$' spec.gmk; then
    grep -E '^CC_VERSION_NUMBER[[:space:]]*:=' spec.gmk >&2
    printf '%s\n' 'JBR requires MSVC 19.52.37032 from Visual Studio 2026 Build Tools 18.13.0.' >&2
    exit 1
fi
env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL make JOBS="${BUILD_JOBS:-4}" jdk-image
images/jdk/bin/java.exe -version
