#!/usr/bin/env bash
set -euo pipefail
umask 022
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
target=${1:?Missing Linux host triplet}
inputs=$(realpath -e -- "${2:?Missing inputs}")
out=$(realpath -m -- "${3:?Missing launcher output}")
rust_target=${target/-linux-/-unknown-linux-}
mkdir -p "$out"
work=$(mktemp -d "$out/.build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"

# The launcher loads libjvm in-process, including on musl (-crt-static in Cargo config).
awk '$2 == "source/tools-idea.tar.gz"' "$root/locks/inputs.sha256" |
    (cd "$inputs" && sha256sum --check --strict)
tar -xzf "$inputs/source/tools-idea.tar.gz" native/XPlatLauncher/
awk -v suffix="-$rust_target.tar.xz" 'index($2, suffix)' "$root/locks/linux-rust.sha256" > rust.sha256
(cd "$inputs/rust" && sha256sum --check --strict "$work/rust.sha256")
while read -r _ archive; do
    tar -xJf "$inputs/rust/$archive"
    bash "${archive%.tar.xz}/install.sh" --prefix="$work/rust" --disable-ldconfig >/dev/null
done < rust.sha256
export PATH="$work/rust/bin:$PATH" CARGO_HOME="$work/cargo" AOSSTUDIO_HOST="$target"
cd native/XPlatLauncher
sed -i 's/\r$//' src/default.rs
patch --batch --forward --fuzz=0 -p1 < "$root/patches/launcher-aosstudio-paths.patch"
cargo metadata --locked --filter-platform "$rust_target" --format-version=1 > "$work/metadata.json"
python3 "$root/scripts/install-launcher-notices.py" "$work/metadata.json" "$out/notices"
flags=$(jq -cn --arg path "--remap-path-prefix=$work=/aosstudio" '[$path]')
link=()
if [[ $target == *-gnu ]]; then
    # Keep Rust's optional pidfd fast path unresolved on our glibc 2.38 baseline.
    # https://github.com/rust-lang/rust/pull/126827
    link=(-C "link-arg=-Wl,--wrap=pidfd_getpid,--wrap=pidfd_spawnp")
fi
cargo --config "target.$rust_target.rustflags=$flags" rustc --locked --offline --release \
    --target "$rust_target" --bin xplat-launcher --jobs "${BUILD_JOBS:-4}" -- "${link[@]}"
install -m755 "target/$rust_target/release/xplat-launcher" "$out/aosstudio"
