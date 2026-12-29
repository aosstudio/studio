#!/usr/bin/env sh
set -eu

apk add --no-cache \
    alsa-lib-dev aom-dev autoconf bash binutils bison bubblewrap build-base ca-certificates clang coreutils cups-dev dbus-dev \
    expat-dev file findutils font-dejavu fontconfig-dev freetype-dev gawk gn grep harfbuzz-dev \
    icu-data-full icu-dev jq libffi-dev libjpeg-turbo-dev libpng-dev libwebp-dev \
    libcurl libxml2 zstd-libs \
    libice-dev libsm-dev libx11-dev libxext-dev libxi-dev libxkbcommon-dev libxrandr-dev \
    libxrender-dev libxt-dev libxtst-dev linux-headers mesa-dev nasm ninja-build openjdk25-jdk patch \
    pkgconf python3 ripgrep tar unzip util-linux wayland-dev wayland-protocols \
    xauth xvfb xwininfo xz zip zlib-dev zstd
