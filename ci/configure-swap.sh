#!/usr/bin/env bash
set -euo pipefail
disk_gib=${1:?Expected disk swap size in GiB}
zram_gib=${2:?Expected zram swap size in GiB}
[[ $disk_gib =~ ^(0|[1-9][0-9]*)$ && $zram_gib =~ ^(0|[1-9][0-9]*)$ ]]

if [[ $disk_gib != 0 ]]; then
    mkdir -p out
    swap_file=$(mktemp "$PWD/out/.platform-swap.XXXXXXXX")
    fallocate -l "${disk_gib}G" "$swap_file"
    sudo mkswap "$swap_file"
    sudo swapon --priority 10 "$swap_file"
fi

if [[ $zram_gib != 0 ]]; then
    if ! sudo modprobe zram; then
        sudo apt-get update
        sudo apt-get install -y --no-install-recommends "linux-modules-extra-$(uname -r)"
        sudo modprobe zram
    fi
    zram_device=$(sudo zramctl --find --size "${zram_gib}G")
    sudo mkswap "$zram_device"
    sudo swapon --priority 100 "$zram_device"
fi
swapon --show
