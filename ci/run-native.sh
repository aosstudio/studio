#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

target=${1:?Missing host triplet}
output=$(realpath -e -- "${2:?Missing build output directory}")
shift 2
test "$#" -gt 0
[[ $target == "$(uname -m)"-linux-* ]]
case $(findmnt -no FSTYPE -T "$output") in tmpfs|ramfs) exit 2 ;; esac
case $target in
    x86_64-linux-musl)
        image=docker.io/library/alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf ;;
    aarch64-linux-musl)
        image=docker.io/library/alpine:3.24.4@sha256:1829893486be257df5049ab3b7fc95afbd0fc09d89803cbc580bda1ba5386b29 ;;
    aarch64-linux-gnu)
        image=docker.io/library/debian:trixie-20261123-slim@sha256:65d15c0ac2dd6639a130a05ffaf36b9d60697ef8d07125d79aecaaa9871bc97b ;;
    *) exit 2 ;;
esac
mkdir -p -- out

exec docker run --rm --init --workdir /workspace/studio \
    --mount "type=bind,src=$PWD,dst=/workspace/studio,readonly" \
    --mount "type=bind,src=$output,dst=/workspace/studio/out" \
    --security-opt seccomp=unconfined --security-opt apparmor=unconfined --security-opt systempaths=unconfined \
    --env "RUN_UID=$(id -u)" --env "RUN_GID=$(id -g)" --env BUILD_JOBS \
    "$image" sh -ec '
        target=$1
        shift
        export HOME=/workspace/studio/out/home
        case $target in
            *-musl)
                sh ci/setup-alpine.sh
                addgroup -g "$RUN_GID" studio
                adduser -D -H -u "$RUN_UID" -G studio studio
                apk info -v | sort
                BOOT_JDK=/usr/lib/jvm/java-25-openjdk ;;
            *-gnu)
                bash ci/setup-debian.sh openjdk-25-jdk-headless libaom-dev libegl1 libffi-dev
                groupadd --gid "$RUN_GID" studio
                useradd --no-create-home --uid "$RUN_UID" --gid "$RUN_GID" studio
                dpkg-query -W
                BOOT_JDK=/usr/lib/jvm/java-25-openjdk-arm64 ;;
        esac
        install -d -o "$RUN_UID" -g "$RUN_GID" "$HOME"
        export BOOT_JDK LC_ALL=C.UTF-8 TZ=UTC
        exec setpriv --reuid "$RUN_UID" --regid "$RUN_GID" --clear-groups -- "$@"
    ' sh "$target" "$@"
