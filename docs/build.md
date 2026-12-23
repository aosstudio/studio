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

Each host installs the same CIDR JAR and four Android debug servers with its own clangd, clang-format, LLDB, lldb-dap and llvm-symbolizer. The editor and debugger come from `llvm-toolchain` and use its [Linux runtime dependencies](https://github.com/aosstudio/llvm-toolchain#linux-runtime-dependencies). Only the symbolizer and its license are extracted from the host NDK. The bootstrap host reuses the NDK in `locks/releases.tsv`. The CIDR and LLVM tags are pinned in `locks/cidr-releases.tsv`. The asset names and hashes are in `locks/cidr.tsv`. To refresh the local inputs for a single host, run `PYTHONPATH=build-common/python python3 scripts/fetch-inputs.py cidr --host x86_64-linux-gnu` with the desired triplet.

Local and hosted builds use the same digest-pinned Debian 13 image. The wrapper installs Debian packages inside the container and reports their versions. It mounts the checkout at a fixed path so local and hosted builds use the same workspace layout. Bubblewrap isolates source preparation, compilation and GUI verification from the network.

```sh
bash ci/run-debian.sh bash -ec '
    run=out/runs/actions
    archive=out/dist/aosstudio-x86_64-linux-gnu.tar.zst
    scripts/cold.sh prepare "$run"
    scripts/cold.sh preflight "$run"
    scripts/cold.sh build "$run"
    bash scripts/package.sh studio "$run" "$archive"
    mkdir -p "$run/acceptance"
    tar --zstd -xf "$archive" -C "$run/acceptance"
    scripts/cold.sh verify "$run" "$run/acceptance/AOSStudio"
'
```

Preflight configures JBR and checks the IntelliJ action graph. The builder checks the Android plugin graph against the freshly built IntelliJ export before compiling the plugins. Logs and intermediate outputs remain under the run directory. Independent cold builds can reuse verified download inputs in separate checkouts while using the same relative run path.

The Linux GNU archive contains the IDE, bundled plugins and JBR. JBR's source archive and detached debug files are excluded, and packaged ELF binaries are stripped. The glibc JBR builds disable native debug symbols at configure time so DWARF differences cannot change the JVM build ID or the JVM copy in `java.base.jmod`. The locked IntelliJ source commit time sets the JBR source date, the branding JAR entry timestamps and the tar archive timestamps. JarJar preserves input timestamps when it renames gRPC resource entries. Archive entry order, owners and permissions are normalized. The SDK, NDK, emulator and system images are installed separately.

The locked Studio Layoutlib input supplies the Bazel compile classpath and the preview support data. The Linux packages share the Java runtime and framework resources built from AOSP. Each package includes the matching Layoutlib JNI libraries for its host ABI.

GUI verification uses Xvfb, an empty IDE profile and the local AOSStudio SDK repository. To launch the built application outside the sandbox, run `AOSStudio/bin/aosstudio` from the product directory. Set `ANDROID_HOME` to an installed SDK. The launchers select the host-specific XML files in the SDK Nightly release. Publish the system image catalog before the SDK catalog so the add-on links resolve. To use an offline mirror, set `AOSSTUDIO_SDK_REPOSITORY` to its directory URL with a trailing slash. See [Linux user paths](paths.md) for defaults.

The manual Build workflow obtains inputs through the same fetch command. Direct third-party downloads use the shared verified GHCR cache when available. GitHub downloads go straight to their locked URLs. If fetching toolchains fails, CI can restore the toolchain archive from a recent `main` build after checking its locked SHA-256. Git-derived archives are reconstructed from their pinned revisions and are transferred together with the other inputs through this run's artifacts. `cache_only` fetches and verifies the inputs without compiling Studio.

JBR and IntelliJ each have an independent branch draft Release asset. The build checks the current branch first and uses the corresponding `main` asset when the branch asset is missing. The JBR job shares the selected `main` assets with all Linux build stages. The shared client checks digests and handles multipart assets.

To force a fresh build, remove the component archive or multipart manifest from both the current branch and `main` drafts. To rebuild the IntelliJ export after changing JBR, invalidate its asset too. The IntelliJ job configures 24 GiB of disk swap and 4 GiB of zram on the runner before starting the Debian container. The manual Build inputs `intellij_swap_gib` and `intellij_zram_gib` set those sizes in GiB.

Four Android ABI jobs consume the same Protobuf host generators. The Studio job restores their Bazel caches and compiles the Android plugins. For x86-64 glibc, it packages Studio and uploads the archive before the GUI check.

After the selected targets pass verification, a Build on `main` updates their `aosstudio-<triplet>.tar.zst` assets in the `latest` Nightly prerelease. Select any subset of targets to refresh those assets.

## Linux host candidates

The manual Build defaults to `x86_64-linux-gnu`. Select the four Linux targets individually as needed. The `all` option includes every supported platform.

The host matrix uses a shared IDE archive from the same Build run. The handoff omits JBR and the CIDR plugin directory. The matrix builds JBR and selected host libraries in native Alpine for `x86_64-linux-musl` and `aarch64-linux-musl`, and in native Debian for `aarch64-linux-gnu`. The repack step selects the launcher architecture and installs the target host libraries and CIDR package.

The Build run provides `studio-candidate-<triplet>.tar.zst` artifacts for the Linux host matrix and verifies the welcome window, Skiko raster rendering, FFmpeg decoder and parser initialization, and native AAPT2. Each triplet uses its own checksum-locked verification SDK. Each Linux package also verifies XML layout rendering and an accessibility finding with its source-built Layoutlib. Profiling and device mirroring require separate runtime testing.

## macOS host candidates

Select `aarch64-macos` or `x86_64-macos` in Build. The default remains Linux x86-64 glibc. The macOS jobs download the checksum-locked Linux shared IDE and input artifacts from the successful run recorded in `locks/macos-inputs.tsv`. The macOS candidates reuse the IDE JARs, Android plugins, Android device binaries and the common Layoutlib Java and resources. A single Apple Silicon job builds both Darwin Layoutlib JNI libraries and provides the matching architecture to each candidate. Refresh the artifact IDs and SHA-256 digests together when updating the shared build or when GitHub expires the locked artifacts.

Apple Silicon builds both targets using Xcode 27.2 and its Metal Toolchain. The deployment target is macOS 12. Intel JBR and native tools cross-compile on Apple Silicon using the ARM64 Boot JDK. JNA, SQLite, pty4j and Skiko come from the Darwin entries in the existing pinned runtime JARs. FFmpeg shares the Linux IDE's Java classes and builds its macOS libraries against libaom. The Intel libaom build selects NASM explicitly. Both host builds use the same checksum-locked JavaCPP generator with stable JNI method ordering.

Use a disk-backed checkout and GNU Make, GNU coreutils, GNU tar, Autoconf, CMake, librsvg, Ninja, NASM, pkg-config, Zstandard and Python 3.14. The GitHub CLI needs read access to the pinned Studio Actions artifacts. Use the shared input cache for the two targets, separate build directories, and the [generated splash PNGs](#startup-artwork) in `out/splash`.

Prepare the Layoutlib sources in a case-sensitive, disk-backed directory. An APFS case-sensitive sparsebundle works on a standard macOS checkout. Use the macOS ARM64 JDK 25 recorded in `locks/macos-inputs.tsv`. Soong runs on ARM64 and builds one universal library pair. The script splits it into signed slices and verifies their deployment targets before assembly. The Rust host tools and both target standard libraries are pinned in `locks/layoutlib-rust-macos.tsv`.

```sh
export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
export PATH="$(brew --prefix coreutils)/libexec/gnubin:$PATH"
PYTHONPATH=build-common/python python3 scripts/fetch-inputs.py macos out/inputs
boot_archive=$(awk -F '\t' '$2 ~ /^OpenJDK25U-jdk_/ { print $2 }' locks/macos-inputs.tsv)
mkdir -p out/layoutlib-boot
tar -xf "out/inputs/$boot_archive" -C out/layoutlib-boot --strip-components=1
bash scripts/prepare-layoutlib-source.sh macos /Volumes/StudioLayoutlib/source
bash scripts/build-macos-layoutlib.sh /Volumes/StudioLayoutlib/source \
    out/layoutlib-boot/Contents/Home out/inputs/layoutlib-macos
bash scripts/build-macos.sh aarch64-macos out/inputs out/macos-arm64 \
    out/dist/studio-candidate-aarch64-macos.tar.zst
bash scripts/build-macos.sh x86_64-macos out/inputs out/macos-x86_64 \
    out/dist/studio-candidate-x86_64-macos.tar.zst
```

The candidate archive contains `AOSStudio.app`. CI uploads the archive before checking the bundle, native architecture and deployment targets. ARM64 acceptance renders an Android XML layout and checks an accessibility finding in addition to the welcome window, Skiko, FFmpeg and AAPT2. Intel acceptance checks the bundle and its Mach-O libraries on Apple Silicon. Its runtime checks require an Intel host or Rosetta.

## Startup artwork

The Build workflow renders the splash once on Linux. Linux and macOS assembly both consume the `studio-splash` artifact from the same run. The renderer verifies the original Rabbit 2 Retina artwork and the Inter SemiBold 4.0 font from the locked IntelliJ sources. The application includes the artwork credit and license.

For a local build that reproduces a hosted build, download that run's generated PNGs before assembly.

```sh
gh run download RUN_ID --repo aosstudio/studio --name studio-splash --dir out/splash
```

To render the PNGs locally, use Ubuntu 26.04 with librsvg 2.61.3, CPython 3.14, and the official Pillow 13.0.0 wheel with FreeType 2.14.3 and zlib-ng 2.3.3. The renderer downloads the two verified sources into `out/inputs/splash` and generates `out/splash/splash.png` and `out/splash/splash@2x.png`.

```sh
python3.14 -m venv out/splash-renderer
out/splash-renderer/bin/python -m pip install --only-binary=:all: Pillow==13.0.0
PYTHONPATH=build-common/python out/splash-renderer/bin/python scripts/render-splash.py out/inputs/splash out/splash
```

The macOS Dock icon is rendered independently from the product logo.

## Local Layoutlib build

The Linux x86-64 glibc Layoutlib build uses the AOSP 17 r2 sources in `locks/layoutlib-native-x86_64-linux-gnu.tsv`. Source preparation uses shallow Git fetches and retries individual transfers. On GitHub runners, native and common jobs share Git object packs in the repository's GHCR download cache when the URL, commit and path selection match. GitHub origins are fetched directly. The exporter rebuilds pack indexes and uses the locked commit to recreate the source tree on a cache hit. Soong resolves host dependencies inside a network namespace. The build checks the source input set against the full AOSP reference graph and runs a Ninja dry run before compiling either library.

When updating the AOSP revision, regenerate the reference with the full manifest, the same DNG-removal patch, `aosp_arm64` / `aosp_current` / `userdebug`, and `SOONG_PARTIAL_ANALYSIS=layoutlib_jni`. Set `ALLOW_MISSING_DEPENDENCIES=false` for this reference. Hash the sorted, unique `ninja -t inputs` paths for the two installed host libraries after removing the output directories and source-root prefix. Check that the sparse build produces the same list before updating the digest lock.

```sh
bash scripts/prepare-layoutlib-source.sh native out/layoutlib/source-native
bash ci/run-debian.sh bash scripts/build-layoutlib.sh native \
    out/layoutlib/source-native out/layoutlib/build-native out/runs/actions/AOSStudio/jbr
```

Use the JBR from a completed Linux x86-64 glibc Studio build. The offline build mounts it at Soong's standard Linux JDK 25 path so that sandboxed Java tools receive their runtime dependencies. The native qualification used 18 GiB for the exported sources and 5.1 GiB for the native build directory. The two stripped libraries are written to `out/layoutlib/build-native/native/`.

The host-independent Java and resource build uses the additional source selections in `locks/layoutlib-common-source.tsv`. Its input check also covers the public, system, and module-library API compatibility targets that generate the framework stubs. Prepare the published Kotlin 2.2.0 and Accessibility Test Framework (ATF) 4.1.1 dependencies and the pinned AOSStudio Lint binaries before starting the offline build.

```sh
bash scripts/prepare-layoutlib-source.sh common out/layoutlib/source-common
PYTHONPATH=build-common/python PYTHONDONTWRITEBYTECODE=1 \
    python3 scripts/prepare-layoutlib-java.py out/layoutlib/source-common out/layoutlib/inputs
bash ci/run-debian.sh bash scripts/build-layoutlib.sh common \
    out/layoutlib/source-common out/layoutlib/build-common out/runs/actions/AOSStudio/jbr
bash scripts/install-layoutlib.sh out/runs/actions/AOSStudio \
    out/layoutlib/build-common/common out/layoutlib/build-native/native
```

The ATF host JAR includes `BuildCompat` from its AndroidX Core dependency. The validator uses the public `View` hierarchy builder. The combined `View` and `AccessibilityNodeInfo` hierarchy is unavailable with this release. Packaging preserves the locked upstream Layoutlib notice and adds the source notices for Conscrypt, Cronet, Perfetto, public ATF, and the framework resource JAR. When updating the source locks, compare the shipped Layoutlib dependency notices with the upstream notice again. The component archives and framework resource JAR use `locks/layoutlib-source-date-epoch`, the commit time of the pinned AOSP Layoutlib source. Build Layoutlib packages the component handoffs in the same Debian container as compilation.
