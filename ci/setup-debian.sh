#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install --yes --no-install-recommends \
    autoconf bison bubblewrap build-essential ca-certificates file git jq \
    libasound2-dev libcups2-dev libdbus-1-dev libfontconfig1-dev libfreetype-dev \
    libgl1 librsvg2-bin libwayland-dev libx11-dev libxext-dev libxi-dev libxkbcommon-dev \
    libxml2-utils libxrandr-dev libxrender-dev libxt-dev libxtst-dev pkg-config procps \
    python3 ripgrep unzip util-linux wayland-protocols x11-utils xauth xvfb zip zstd "$@"
rm -rf -- /var/lib/apt/lists/*
