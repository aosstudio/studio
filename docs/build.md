# Local Linux x86-64 build

See [Google integrations](google-integrations.md) for the services used by the packaged IDE and the checks to repeat when changing the upstream revision.

Studio builds from the public `studio-2026.2.2` manifest and the revisions in `locks/projects.tsv`. The separately installed SDK and the build-time JDK, R8, and NDK come from the locked AOSStudio releases. The Ubuntu OpenJDK packages in the bootstrap lock supply JDKs required by the source build. Debian supplies the build compiler and system libraries.

When updating the upstream sources, set `version` and `upstreamRelease` in `assets/branding.json`. About and the welcome screen show the configured version. About also credits the configured upstream release.

Use Linux x86-64 with Docker and a disk-backed checkout. Initialize the build-common and SDK submodules and fetch the verified inputs from the repository root.

```sh
git submodule update --init -- build-common sdk
make fetch
```

The SDK submodule pins the SDK Platform, Build Tools, Platform Tools and Command-Line Tools ZIPs used for building and verifying Studio. Each Linux and macOS verification job creates a local SDK repository from those packages. The submodule also supplies the Gradle init script shared by all hosts. Studio passes its SDK path to the script during project sync and Gradle task execution.

Before assembly, populate `out/splash` as described in [Startup artwork](#startup-artwork).

Each host installs the same CIDR JAR and four Android debug servers with its own clangd, clang-format, LLDB, lldb-dap and llvm-symbolizer. The editor and debugger come from `llvm-toolchain` and use its [Linux runtime dependencies](https://github.com/aosstudio/llvm-toolchain#linux-runtime-dependencies). Only the symbolizer and its license are extracted from the host NDK. The bootstrap host reuses the NDK in `locks/releases.tsv`. The Profiler uses the matching Perfetto traceconv and trace_processor_daemon. The CIDR, LLVM and Perfetto tags are pinned in `locks/host-tools-releases.tsv`. The asset names and hashes are in `locks/host-tools.tsv`. To refresh the local inputs for a single host, run `PYTHONPATH=build-common/python python3 scripts/fetch-inputs.py host-tools --host x86_64-linux-gnu` with the desired triplet.

Local and hosted builds use the same digest-pinned Debian 13 image. The wrapper installs Debian packages inside the container and reports their versions. It mounts the checkout at a fixed path so local and hosted builds use the same workspace layout. Bubblewrap isolates source preparation, compilation and GUI verification from the network.

```sh
bash ci/run-debian.sh bash -ec '
    run=out/runs/actions
    archive=out/dist/aosstudio-x86_64-linux-gnu.tar.zst
    scripts/cold.sh prepare "$run"
    scripts/cold.sh preflight "$run"
    scripts/cold.sh build "$run"
    mkdir -p "$run/layoutlib"
    for part in common x86_64-linux-gnu; do
        tar --zstd -xf "out/inputs/layoutlib-runtime/$part.tar.zst" -C "$run/layoutlib"
    done
    bash scripts/install-layoutlib.sh "$run/AOSStudio" "$run/layoutlib/common" "$run/layoutlib/native"
    bash scripts/build-linux-launcher.sh x86_64-linux-gnu out/inputs "$run/launcher"
    bash scripts/package.sh studio "$run" "$archive" "$run/layoutlib/native"
    mkdir -p "$run/acceptance"
    tar --zstd -xf "$archive" -C "$run/acceptance"
    scripts/cold.sh verify "$run" "$run/acceptance/AOSStudio"
    bash scripts/verify-layoutlib.sh "$run/acceptance/AOSStudio" "$run/layoutlib/common" \
        "$run/checkout/prebuilts/studio/sdk/linux" "$run/checkout/prebuilts/studio/layoutlib/build.prop"
'
```

Preflight configures JBR and checks the IntelliJ action graph. The builder checks the Android plugin graph against the freshly built IntelliJ export before compiling the plugins. Logs and intermediate outputs remain under the run directory. Independent cold builds can reuse verified download inputs in separate checkouts while using the same relative run path.

The Linux GNU archive contains the IDE, bundled plugins and JBR. JBR's source archive and detached debug files are excluded, and packaged ELF binaries are stripped. The glibc JBR builds disable native debug symbols at configure time so DWARF differences cannot change the JVM build ID or the JVM copy in `java.base.jmod`. The locked IntelliJ source commit time sets the JBR source date, the branding JAR entry timestamps and the tar archive timestamps. JarJar preserves input timestamps when it renames gRPC resource entries. Archive entry order, owners and permissions are normalized. The SDK, NDK, emulator and system images are installed separately.

The locked Studio Layoutlib input supplies the Bazel compile classpath and preview support data. Studio fetches the preview runtime from [AOSStudio Layoutlib](https://github.com/aosstudio/layoutlib). Update the tag in `locks/layoutlib-release`, the seven SHA-256 digests in `locks/layoutlib-runtime.tsv` and the framework resource timestamp in `locks/layoutlib-source-date-epoch` together. To fetch a single Linux target, run `PYTHONPATH=build-common/python python3 scripts/fetch-inputs.py layoutlib-runtime --host x86_64-linux-gnu`.

Windows ARM64 uses the shared IDE's Java runtime and the ARM64 DLLs from the Layoutlib release. Windows x64 uses Google's Layoutlib 17.0.4 JAR and DLLs from Google Maven. The input JARs are pinned in `locks/host-native.tsv`. Studio also checks the extracted DLLs and notices against `locks/windows-layoutlib.sha256`.

GUI verification uses Xvfb, an isolated IDE profile and the local AOSStudio SDK repository. To launch the built application outside the sandbox, run `AOSStudio/bin/aosstudio` from the product directory. Select or install the IDE's SDK in SDK Manager. The launchers select the host-specific XML files in the SDK Nightly release. Publish the system image catalog before the SDK catalog so the add-on links resolve. To use an offline mirror, set `AOSSTUDIO_SDK_REPOSITORY` to its directory URL with a trailing slash. See [User paths on Linux, macOS and Windows](paths.md) for defaults.

The manual Build workflow obtains inputs through the same fetch command. Direct third-party downloads use the shared verified GHCR cache when available. GitHub downloads go straight to their locked URLs. If fetching toolchains fails, CI can restore the toolchain archive from a recent `main` build after checking its locked SHA-256. Git-derived archives are reconstructed from their pinned revisions and are transferred together with the other inputs through this run's artifacts. `cache_only` fetches and verifies the inputs without compiling Studio.

The branch draft Release caches JBR, IntelliJ, the native host generators, one Bazel cache for each Android ABI and a separate Android plugin cache. The build checks the current branch first and falls back to the corresponding `main` asset. The JBR job shares the selected `main` assets with all Linux build stages. The shared client checks digests and handles multipart assets.

To force a fresh build, remove the component archive or multipart manifest from both the current branch and `main` drafts. To rebuild the IntelliJ export after changing JBR, invalidate its asset too. The IntelliJ job configures 24 GiB of disk swap and 4 GiB of zram on the runner before starting the Debian container. The manual Build inputs `intellij_swap_gib` and `intellij_zram_gib` set those sizes in GiB.

On a cache miss, the Android ABI job uses the shared Protobuf host generators to populate its own Bazel disk cache. A hit skips that prebuild. Each Android ABI archive is keyed by the SHA-256 of the build NDK. An NDK change triggers parallel ABI builds instead of recompiling all four ABIs in the final Studio job. For other native input changes, remove the corresponding draft assets to refresh them. Each ABI archive includes the host actions, so invalidate the four ABI archives as well when refreshing the generators.

Before scheduling compilation, Build looks for a shared IDE in the branch draft and then in the `main` draft. Its key covers the build workflows, scripts, CI environment, assets, patches, license, submodule commits and locks except the two CIDR lock files. Each host installs its own JBR, CIDR tools and native Layoutlib libraries. Updating only the CIDR or LLVM versions reuses the shared IDE.

On a miss, Studio restores the four ABI caches and the Android plugin cache into one Bazel disk cache. Bazel checks the inputs and recompiles affected targets. If neither draft has `studio-android-plugins.tar.zst`, the job saves the entries added during the plugin build. It also saves the shared IDE, including on a Linux x86-64 glibc-only build. Concurrent producers use separate run and attempt suffixes. To force a rebuild with the same inputs, also invalidate all matching `studio-shared-<key>-*` archives or manifests in both drafts.

On a hit, Build skips IntelliJ, native compilation and Android plugin assembly. Linux x86-64 glibc still needs the JBR and verification workspace. Its package is uploaded before GUI verification. Other hosts can use the restored archive without preparing that workspace.

After the selected targets pass verification, a Build on `main` updates their `aosstudio-<triplet>.tar.zst` assets in the `latest` Nightly prerelease. Select any subset of targets to refresh those assets.

Once all eight Nightly archives have passed acceptance, run **Release** on `main` with `build_revision` set to `1` for the first release of that Studio version. The workflow reads the version from `assets/branding.json` and requires its matching Studio manifest. It checks the product metadata, launcher and bundled Java executable for each host before publishing the unchanged archives under `v<version>-<build_revision>`. It shares the Nightly publication queue and does not rebuild Studio.

The runner needs temporary space for all eight archives on the first run. To resume an interrupted upload, rerun the same workflow run while the Nightly files are unchanged. Only missing archives are downloaded and uploaded again. Use a new revision to publish changed files. Published tags and assets stay in place.

## Linux host candidates

The manual Build defaults to `x86_64-linux-gnu`. Select the four Linux targets individually as needed. The `all` option includes every supported platform.

The host matrix uses a shared IDE archive from the same Build run. The handoff omits JBR and the CIDR plugin directory. The matrix builds JBR and selected host libraries in native Alpine for `x86_64-linux-musl` and `aarch64-linux-musl`, and in native Debian for `aarch64-linux-gnu`. The repack step selects the launcher architecture and installs the target host libraries and CIDR package.

Each Linux package builds IntelliJ’s XPlatLauncher from the locked platform sources with Rust 1.95.0. Fetch the compiler, Cargo and standard library for a single host with `PYTHONPATH=build-common/python python3 scripts/fetch-inputs.py linux-rust --host <triplet>`. The launcher build retrieves crates using the upstream `Cargo.lock`, checks their licenses and compiles offline. The native entry point is `bin/aosstudio`. The fallback script is `bin/aosstudio.sh`.

Linux assembly adds private host libraries to `lib/runtime` and notices to `license/linux-runtime` after the shared archive is created. Each ELF object locates its direct dependencies relative to itself. Both XPlatLauncher and the JBR launcher make these libraries available to JNI modules extracted from JARs. Verification includes the original Layoutlib binaries and skips Android device payloads.

On musl, Clang and LLDB share one copy of LLVM 23 and libclang-cpp in `lib/`. Assembly checks that the two tool archives carry matching ELF build IDs before consolidating the libraries. Mesa keeps its separate LLVM 22 dependency in `lib/runtime/`.

The Build run provides `studio-candidate-<triplet>.tar.zst` artifacts for the Linux host matrix and verifies the welcome window, Skiko raster rendering, FFmpeg decoder and parser initialization, and native AAPT2. Each triplet uses its own checksum-locked verification SDK. Each Linux package also verifies XML layout rendering and an accessibility finding with its source-built Layoutlib. Profiling and device mirroring require separate runtime testing.

## macOS host candidates

Select `aarch64-macos` or `x86_64-macos` in Build. A macOS-only run restores a matching shared IDE or builds it on Linux on a cache miss. Each macOS candidate installs the locked Layoutlib Java runtime and matching Darwin libraries.

Apple Silicon builds both targets using Xcode 27.2 and its Metal Toolchain. The deployment target is macOS 12. Intel JBR and native tools cross-compile on Apple Silicon using the ARM64 Boot JDK. JNA, SQLite, pty4j and Skiko come from the Darwin entries in the existing pinned runtime JARs. FFmpeg shares the Linux IDE's Java classes and builds its macOS libraries against libaom. The Intel libaom build selects NASM explicitly. Both host builds use the same checksum-locked JavaCPP generator with stable JNI method ordering.

Use a disk-backed checkout and GNU Make, GNU coreutils, GNU tar, Autoconf, CMake, librsvg, Ninja, NASM, pkg-config, Zstandard and Python 3.14. For a local build, place `studio-shared.tar.zst`, `studio-inputs-source.tar` and `studio-inputs-host-maven.tar` from the same Studio Build in `out/inputs`. Use separate build directories for the two targets and the [generated splash PNGs](#startup-artwork) in `out/splash`.

```sh
export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
export PATH="$(brew --prefix coreutils)/libexec/gnubin:$PATH"
bash scripts/build-macos.sh aarch64-macos out/inputs out/macos-arm64 \
    out/dist/studio-candidate-aarch64-macos.tar.zst
bash scripts/build-macos.sh x86_64-macos out/inputs out/macos-x86_64 \
    out/dist/studio-candidate-x86_64-macos.tar.zst
```

The candidate archive contains `AOSStudio.app`. CI uploads the archive before checking the bundle, native architecture and deployment targets. ARM64 acceptance renders an Android XML layout and checks an accessibility finding in addition to the welcome window, Skiko, FFmpeg and AAPT2. Intel acceptance checks the bundle and its Mach-O libraries on Apple Silicon. Its runtime checks require an Intel host or Rosetta.

## Startup artwork

The Build workflow renders the splash screens and Windows icon once on Linux. The `studio-splash` artifact supplies the PNGs for Linux and macOS assembly and the multi-resolution icon embedded in both Windows launchers. The renderer verifies the original Rabbit 2 Retina artwork and the Inter SemiBold 4.0 font from the locked IntelliJ sources. The application includes the artwork credit and license.

For a local build that reproduces a hosted build, download that run's generated artwork before assembly.

```sh
gh run download RUN_ID --repo aosstudio/studio --name studio-splash --dir out/splash
```

To render the artwork locally, use Ubuntu 26.04 with librsvg 2.61.3, CPython 3.14, and the official Pillow 13.0.0 wheel with FreeType 2.14.3 and zlib-ng 2.3.3. The renderer downloads the two verified sources into `out/inputs/splash` and writes `splash.png`, `splash@2x.png` and `aosstudio.ico` to `out/splash`.

```sh
python3.14 -m venv out/splash-renderer
out/splash-renderer/bin/python -m pip install --only-binary=:all: Pillow==13.0.0
PYTHONPATH=build-common/python out/splash-renderer/bin/python scripts/render-splash.py out/inputs/splash out/splash
```

The macOS Dock icon is rendered independently from the product logo.
