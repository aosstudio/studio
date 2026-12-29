#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing host triplet}
input=$(realpath -e -- "${2:?Missing input directory}")
out=$(realpath -m -- "${3:?Missing native output directory}")
case "$target:$(uname -s):$(uname -m)" in
    x86_64-windows:MSYS*:* | x86_64-windows:MINGW*:* | x86_64-windows:UCRT*:* | \
    aarch64-windows:MSYS*:* | aarch64-windows:MINGW*:* | aarch64-windows:UCRT*:*) ;;
    x86_64-linux-*:Linux:x86_64 | aarch64-linux-*:Linux:aarch64) ;;
    *) printf 'Host environment does not match %s\n' "$target" >&2; exit 2 ;;
esac
mkdir -p -- "$out"
scratch=$(mktemp -d "$out/.native.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

(
    cd -- "$input"
    awk '$2 == "source/tools-idea.tar.gz" || $2 == "source/tools-adt-idea.tar.gz"' \
        "$root/locks/inputs.sha256" | sha256sum --check --strict
)

idea=tools-idea
adt=tools-adt-idea
fsnotifier=native/fsNotifier/linux
heap=android/native/diagnostics/heap
streaming=streaming/native
mkdir -- "$scratch/$idea" "$scratch/$adt"
idea_sources=("$fsnotifier/")
if [[ $target == *-windows ]]; then
    idea_sources=(native/WinFsNotifier/ native/XPlatLauncher/)
fi
tar -xzf "$input/source/$idea.tar.gz" -C "$scratch/$idea" "${idea_sources[@]}"
tar -xzf "$input/source/$adt.tar.gz" -C "$scratch/$adt" \
    "$heap/jniObjectTagger.cpp" "$heap/jniObjectTagger.h" "$streaming/ImageConverter.c"

epoch=$(awk -F '\t' '$1 == "tools/idea" { print $4 }' "$root/locks/projects.tsv")
if [[ $target == *-windows ]]; then
    export SOURCE_DATE_EPOCH="$epoch" BUILD_NUMBER=0 LC_ALL=C TZ=UTC
    clang=$(cygpath -m "$(command -v clang-cl.exe)")
    lld=$(cygpath -m "$(command -v lld-link.exe)")
    boot=$(cygpath -u "$BOOT_JDK")
    rust_target="${target%-windows}-pc-windows-msvc"
    linker_env="CARGO_TARGET_${rust_target^^}_LINKER"
    linker_env=${linker_env//-/_}
    jni=("/I$(cygpath -m "$boot/include")" "/I$(cygpath -m "$boot/include/win32")")
    image_flags=()
    if [[ $target == x86_64-windows ]]; then image_flags=(/clang:-mmovbe); fi
    (
        cd -- "$out"
        export MSYS2_ARG_CONV_EXCL='*'
        "$clang" --target="$rust_target" /nologo /O2 /MD /LD /DNDEBUG \
            "${image_flags[@]+"${image_flags[@]}"}" "${jni[@]}" \
            "$(cygpath -m "$scratch/$adt/$streaming/ImageConverter.c")" \
            /Fe:image_converter.dll /link /Brepro
        "$clang" --target="$rust_target" /nologo /std:c++17 /O2 /MD /LD /EHsc "${jni[@]}" \
            "$(cygpath -m "$scratch/$adt/$heap/jniObjectTagger.cpp")" \
            /Fe:jni_object_tagger.dll /link /Brepro
    )
    watcher="$scratch/$idea/native/WinFsNotifier"
    if [[ $target == aarch64-windows ]]; then
        sed -i 's/\r$//' "$watcher/fileWatcher3.c"
        patch --batch --forward --fuzz=0 -p1 -d "$watcher" < "$root/patches/windows-arm64-fsnotifier-iocp.patch"
    fi
    cmake -S "$watcher" -B "$scratch/fsnotifier" -GNinja \
        "-DCMAKE_C_COMPILER=$clang" "-DCMAKE_CXX_COMPILER=$clang" \
        "-DCMAKE_C_COMPILER_TARGET=$rust_target" "-DCMAKE_CXX_COMPILER_TARGET=$rust_target" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.10
    cmake --build "$scratch/fsnotifier" --parallel "${BUILD_JOBS:-4}"
    install -D -m755 "$scratch/fsnotifier/fsnotifier.exe" "$out/fsnotifier-msvc/fsnotifier.exe"

    launcher="$scratch/$idea/native/XPlatLauncher"
    # XPlatLauncher embeds this icon as resource 2000, also used by JBR for Windows frames.
    install -m644 "$root/out/splash/aosstudio.ico" "$launcher/resources/windows/WinLauncher.ico"
    sed -i 's/\r$//' "$launcher/src/default.rs"
    patch --batch --forward --fuzz=0 -p1 -d "$launcher" < "$root/patches/launcher-aosstudio-paths.patch"
    (
        cd -- "$launcher"
        CARGO_HOME=$(cygpath -m "${CARGO_HOME:-$out/cargo-cache}")
        CARGO_TARGET_DIR=$(cygpath -m "$out/launcher")
        # Rust diagnostics embedded in the executable must refer to stable paths.
        rust_flags=(
            "--remap-path-prefix=$CARGO_HOME=/aosstudio/cargo"
            "--remap-path-prefix=$(cygpath -w "$CARGO_HOME")=/aosstudio/cargo"
            "--remap-path-prefix=$(cygpath -m "$launcher")=/aosstudio/launcher"
            "--remap-path-prefix=$(cygpath -w "$launcher")=/aosstudio/launcher"
            # The shipped launcher has no PDB. Omit the linker's path-dependent GUID.
            -C link-arg=/DEBUG:NONE -C link-arg=/build-id:no
        )
        # Cargo joins the target flags with the upstream MSVC flags from .cargo/config.toml.
        rust_flags_json=$("${PYTHON:-python3}" -c 'import json, sys; print(json.dumps(sys.argv[1:]))' "${rust_flags[@]}")
        export AOSSTUDIO_HOST="$target" CARGO_HOME CARGO_TARGET_DIR "$linker_env=$lld"
        cargo.exe metadata --locked --filter-platform "$rust_target" --format-version=1 \
            > "$scratch/launcher-metadata.json"
        "${PYTHON:-python3}" "$(cygpath -m "$root/scripts/install-launcher-notices.py")" \
            "$(cygpath -m "$scratch/launcher-metadata.json")" "$(cygpath -m "$out/launcher-notices")"
        cargo.exe --config "target.$rust_target.rustflags=$rust_flags_json" \
            build --locked --offline --release --target "$rust_target" \
            --bin xplat-launcher --jobs "${BUILD_JOBS:-4}"
    )
    install -m755 "$out/launcher/$rust_target/release/xplat-launcher.exe" "$out/aosstudio.exe"
    compiler_dir=$(cygpath -u "$(dirname "$clang")")
    install -m755 "$compiler_dir/libunwind.dll" "$out/libunwind.dll"
    install -m644 "$compiler_dir/../LICENSE.TXT" "$out/libunwind-LICENSE.txt"
    exit
fi

(
    cd -- "$scratch/$idea/$fsnotifier"
    CC=cc bash make.sh "$(date -u -d "@$epoch" +%Y%m%d.%H%M)"
    install -m755 fsnotifier "$out/fsnotifier"
)
jni=(-I"$BOOT_JDK/include" -I"$BOOT_JDK/include/linux")
image_cc=cc
image_flags=()
if [[ $target == x86_64-* ]]; then
    image_cc=clang
    image_flags+=(-mmovbe)
fi
"$image_cc" -O2 -DNDEBUG -shared -fPIC -Wl,--strip-all "${jni[@]}" "${image_flags[@]}" \
    "$scratch/$adt/$streaming/ImageConverter.c" -o "$out/libimage_converter.so"
c++ -O2 -shared -fPIC -Wl,--strip-all "${jni[@]}" \
    "$scratch/$adt/$heap/jniObjectTagger.cpp" -o "$out/libjni_object_tagger.so"

# JNA 5.17.0 has one Linux resource name per architecture for both libcs.
# https://github.com/java-native-access/jna/issues/1694
if [[ $target == *-gnu ]]; then
    (
        cd -- "$input"
        awk -F '\t' '$4 ~ /^distdir\/(jna-5\.17\.0|pty4j-0\.13\.12|native-3\.42\.0-jb\.1|skiko-awt-runtime-all-0\.150\.1)\.jar$/ {
            print $1 "  " $4
        }' "$root/locks/maven-files.tsv" | sha256sum --check --strict
    )
    unzip -p "$input/distdir/jna-5.17.0.jar" com/sun/jna/linux-aarch64/libjnidispatch.so > "$out/libjnidispatch.so"
    unzip -p "$input/distdir/pty4j-0.13.12.jar" resources/com/pty4j/native/linux/aarch64/libpty.so > "$out/libpty.so"
    unzip -p "$input/distdir/native-3.42.0-jb.1.jar" sqlite/linux-aarch64/libsqliteij.so > "$out/libsqliteij.so"
    unzip -p "$input/distdir/skiko-awt-runtime-all-0.150.1.jar" libskiko-linux-arm64.so > "$out/libskiko-linux-arm64.so"
else
    (
        cd -- "$input"
        awk -F '\t' '$2 !~ /^(windows|layoutlib-windows)\// { print $1 "  " $2 }' \
            "$root/locks/host-native.tsv" | sha256sum --check --strict
    )
    pty="$scratch/pty4j"
    mkdir -- "$pty"
    tar -xzf "$input/pty4j-0.13.12.tar.gz" -C "$pty" --strip-components=1
    cc -O2 -fPIC -D_REENTRANT -shared -Wl,-soname,libpty.so -Wl,--strip-all \
        "$pty/native/"{exec_pty,openpty,pfind}.c -o "$out/libpty.so"
    install -Dm644 "$pty/LICENSE" "$out/licenses/pty4j/LICENSE"
    install -Dm644 "$pty/NOTICE" "$out/licenses/pty4j/NOTICE"

    jna="$scratch/jna"
    mkdir -p "$jna/build/headers" "$jna/build/classes"
    tar -xzf "$input/jna-5.17.0.tar.gz" -C "$jna" --strip-components=1
    mapfile -d '' sources < <(find "$jna/src/com/sun/jna" -name '*.java' -print0)
    "$BOOT_JDK/bin/javac" -h "$jna/build/headers" -d "$jna/build/classes" "${sources[@]}"
    make -C "$jna/native" ../build/native/libjnidispatch.so \
        JAVA_HOME="$BOOT_JDK" JAVAH=../build/headers DYNAMIC_LIBFFI=true \
        JNA_JNI_VERSION=7.0.4 CHECKSUM=5fb98531302accd485c534c452dd952a
    install -m755 "$jna/build/native/libjnidispatch.so" "$out/libjnidispatch.so"
    install -Dm644 "$jna/AL2.0" "$out/licenses/jna/LICENSE"

    # Use the SQLite 3.42.0 options from IntelliJ's platform/sqlite/make.sh.
    sqlite="$input/sqlite"
    cc -O3 -fPIC -fvisibility=hidden -Wno-implicit-function-declaration -I"$sqlite" \
        -DSQLITE_DQS=1 -DSQLITE_THREADSAFE=1 -DSQLITE_DEFAULT_MEMSTATUS=0 \
        -DSQLITE_DEFAULT_WAL_SYNCHRONOUS=1 -DSQLITE_LIKE_DOESNT_MATCH_BLOBS \
        -DSQLITE_MAX_EXPR_DEPTH=0 -DSQLITE_OMIT_DECLTYPE -DSQLITE_OMIT_DEPRECATED \
        -DSQLITE_OMIT_PROGRESS_CALLBACK -DSQLITE_OMIT_SHARED_CACHE -DSQLITE_USE_ALLOCA \
        -DSQLITE_OMIT_AUTOINIT -DSQLITE_HAVE_ISNAN -DHAVE_USLEEP=1 -DSQLITE_TEMP_STORE=2 \
        -DSQLITE_DEFAULT_CACHE_SIZE=2000 -DSQLITE_CORE -DSQLITE_ENABLE_FTS5 \
        -DSQLITE_ENABLE_STAT4 -DSQLITE_MAX_MMAP_SIZE=1099511627776 \
        -shared -Wl,--strip-all "$sqlite/sqlite3.c" "$sqlite/NativeDB.c" \
        "${jni[@]}" -lm -o "$out/libsqliteij.so"
    install -d "$out/licenses/sqlite"
    sed -n '1,/^ \*\//p' "$sqlite/NativeDB.c" > "$out/licenses/sqlite/LICENSE"
    bash "$root/scripts/build-host-skiko.sh" "$target" "$input" "$out"
fi
