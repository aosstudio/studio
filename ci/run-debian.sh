#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
test "$#" -gt 0

image=docker.io/library/debian:trixie-slim@sha256:ab3b3c8c5159eebfca4376430132d53c4d425f869c765ecbe47177a030da575d
exec docker run --rm --init --workdir /workspace/studio \
    --mount "type=bind,src=$PWD,dst=/workspace/studio" \
    --security-opt seccomp=unconfined --security-opt apparmor=unconfined --security-opt systempaths=unconfined \
    --env "RUN_UID=$(id -u)" --env "RUN_GID=$(id -g)" --env BUILD_JOBS \
    "$image" bash -ec '
        bash ci/setup-debian.sh
        export HOME=/home/studio LC_ALL=C.UTF-8 TZ=UTC
        if ! getent group "$RUN_GID" >/dev/null; then
            groupadd --gid "$RUN_GID" studio
        fi
        if ! getent passwd "$RUN_UID" >/dev/null; then
            useradd --no-create-home --home-dir "$HOME" --shell /bin/bash \
                --gid "$RUN_GID" --uid "$RUN_UID" studio
        fi
        install -d -o "$RUN_UID" -g "$RUN_GID" "$HOME"
        runner=(setpriv --reuid "$RUN_UID" --regid "$RUN_GID" --clear-groups --)
        "${runner[@]}" bwrap --unshare-net --ro-bind / / --proc /proc --dev /dev /bin/true
        dpkg-query -W -f="\${binary:Package}\t\${Version}\n"
        exec "${runner[@]}" "$@"
    ' bash "$@"
