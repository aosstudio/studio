#!/usr/bin/env bash
set -euo pipefail
umask 022

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing host triplet}
input=$(realpath -e -- "${2:?Missing input directory}")
out=$(realpath -m -- "${3:?Missing native output directory}")
[[ $target == "$(uname -m)"-linux-* ]]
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
tar -xzf "$input/source/$idea.tar.gz" -C "$scratch/$idea" "$fsnotifier/"
tar -xzf "$input/source/$adt.tar.gz" -C "$scratch/$adt" \
    "$heap/jniObjectTagger.cpp" "$heap/jniObjectTagger.h" "$streaming/ImageConverter.c"

epoch=$(awk -F '\t' '$1 == "tools/idea" { print $4 }' "$root/locks/projects.tsv")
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
        awk -F '\t' '{ print $1 "  " $2 }' "$root/locks/host-native.tsv" | sha256sum --check --strict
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
