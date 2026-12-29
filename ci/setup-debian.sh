#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

apt-get update
if [[ $(dpkg --print-architecture) == amd64 ]]; then
    set -- "$@" libipt2
fi
apt-get install --yes --no-install-recommends \
    autoconf binutils bison bubblewrap build-essential ca-certificates curl file git jq \
    libasound2-dev libcups2-dev libdbus-1-dev libfontconfig1-dev libfreetype-dev \
    libcurl4t64 libedit2 libexpat1 libffi8 liblzma5 libncurses6 libz3-4 libzstd1 zlib1g \
    libgl1 libwayland-dev libx11-dev libxext-dev libxi-dev libxkbcommon-dev \
    libsystemd0 libxml2-utils libxrandr-dev libxrender-dev libxt-dev libxtst-dev patchelf pkg-config procps \
    python3 ripgrep unzip util-linux wayland-protocols x11-utils xauth xvfb xz-utils zip zstd "$@"
rm -rf -- /var/lib/apt/lists/*
