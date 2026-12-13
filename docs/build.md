# Local Linux x86-64 build

Studio builds from the public `studio-2026.2.2` manifest and the revisions in `locks/projects.tsv`. The separately installed SDK and the build-time JDK, R8, and NDK come from the locked AOSStudio releases. The Ubuntu OpenJDK packages in the bootstrap lock supply JDKs required by the source build. Debian supplies the build compiler and system libraries.

When updating the upstream sources, set `version` and `upstreamRelease` in `assets/branding.json`. About and the welcome screen show the configured version. About also credits the configured upstream release.

Use Linux x86-64 with Docker and a disk-backed checkout. Initialize the shared build submodule and fetch the verified inputs from the repository root.

```sh
git submodule update --init -- build-common
make fetch
```

Before assembly, populate `out/splash` as described in [Startup artwork](#startup-artwork).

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

The Linux GNU archive contains the IDE, bundled plugins and JBR. JBR's source archive and detached debug files are excluded, and packaged ELF binaries are stripped. The x86-64 glibc JBR build disables native debug symbols at configure time so DWARF differences cannot change the JVM build ID or the JVM copy in `java.base.jmod`. The locked IntelliJ source commit time sets the JBR source date, the branding JAR entry timestamps and the tar archive timestamps. JarJar preserves input timestamps when it renames gRPC resource entries. Archive entry order, owners and permissions are normalized. The SDK, NDK, emulator and system images are installed separately.

The locked Studio Layoutlib input supplies the Bazel compile classpath and the preview support data. The Linux x86-64 glibc package replaces the Java runtime, framework resources and JNI libraries with the matching AOSP source build. The other Linux candidate packages share the Java runtime and resources. Preview also needs the corresponding host JNI libraries for each candidate.

GUI verification uses Xvfb, an empty IDE profile and the local AOSStudio SDK repository. To launch the built application outside the sandbox, run `AOSStudio/bin/aosstudio` from the product directory. Set `ANDROID_HOME` to an installed SDK and `AOSSTUDIO_SDK_REPOSITORY` to its repository URL if needed. See [Linux user paths](paths.md) for defaults.

The manual Build workflow obtains inputs through the same fetch command. Direct third-party downloads use the shared verified GHCR cache when available. GitHub downloads go straight to their locked URLs. Git-derived archives are reconstructed from their pinned revisions and are transferred together with the other inputs through this run's artifacts. `cache_only` fetches and verifies the inputs without compiling Studio.

JBR and IntelliJ each have an independent branch draft Release asset. The build checks the current branch first. If an asset is missing, it can reuse the corresponding asset from `main` when the locked inputs and build scripts match. An IntelliJ export from `main` also requires the same JBR bytes. The workflow selects the eligible `main` assets in the JBR job and shares that selection with the Linux build stages. The shared client checks digests and handles multipart assets.

To invalidate a branch cache, remove its archive or multipart manifest from that branch's draft. A build can still reuse an eligible `main` asset. A changed JBR requires a fresh IntelliJ export. The IntelliJ job configures 24 GiB of disk swap and 4 GiB of zram on the runner before starting the Debian container. The manual Build inputs `intellij_swap_gib` and `intellij_zram_gib` set those sizes in GiB.

Four Android ABI jobs consume the same Protobuf host generators. The Studio job restores their Bazel caches and compiles the Android plugins. For x86-64 glibc, it packages Studio and uploads the archive before the GUI check. A successful Build of this target on `main` publishes `aosstudio-x86_64-linux-gnu.tar.zst` to the `latest` Nightly prerelease.

## Linux host candidates

The manual Build defaults to `x86_64-linux-gnu`. Select `all` to build every supported Linux target, or select any combination of the four individual targets.

The host matrix uses a shared IDE archive from the same Build run. The handoff omits JBR. The matrix builds JBR and selected host libraries in native Alpine for `x86_64-linux-musl` and `aarch64-linux-musl`, and in native Debian for `aarch64-linux-gnu`. The repack step selects the launcher architecture and installs the target host libraries. The JARs and all four Android device-side ABIs come from the shared build.

The Build run provides `studio-candidate-<triplet>.tar.zst` artifacts and verifies the welcome window, Skiko raster rendering, FFmpeg decoder and parser initialization, and native AAPT2. Each triplet uses its own checksum-locked verification SDK. The Linux x86-64 glibc candidate also verifies XML layout rendering and an accessibility finding with the source-built Layoutlib. Other candidates share the Java and resource build and still need their own Layoutlib JNI libraries. Profiling and device mirroring require additional runtime coverage before publication.

## macOS host candidates

Select `aarch64-macos` or `x86_64-macos` in Build. The default remains Linux x86-64 glibc. The macOS jobs download the checksum-locked Linux shared IDE and input artifacts from the successful run recorded in `locks/macos-inputs.tsv`. It reuses the IDE JARs, Android plugins, Android device binaries and the common Layoutlib Java and resources. The Darwin Layoutlib JNI libraries are still required for XML layout preview. Refresh the artifact IDs and SHA-256 digests together when updating the shared build or when GitHub expires the locked artifacts.

Apple Silicon builds both targets using Xcode 27.2 and its Metal Toolchain. The deployment target is macOS 12. Intel JBR and native tools cross-compile on Apple Silicon using the ARM64 Boot JDK. JNA, SQLite, pty4j and Skiko come from the Darwin entries in the existing pinned runtime JARs. FFmpeg shares the Linux IDE's Java classes and builds its macOS libraries against libaom. The Intel libaom build selects NASM explicitly. Both host builds use the same checksum-locked JavaCPP generator with stable JNI method ordering.

Use a disk-backed checkout and GNU Make, GNU tar, Autoconf, CMake, librsvg, Ninja, NASM, pkg-config, Zstandard and Python 3.14. The GitHub CLI needs read access to the pinned Studio Actions artifacts. Use the shared input cache for the two targets, separate build directories, and the [generated splash PNGs](#startup-artwork) in `out/splash`.

```sh
export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
bash scripts/build-macos.sh aarch64-macos out/inputs out/macos-arm64 \
    out/dist/studio-candidate-aarch64-macos.tar.zst
bash scripts/build-macos.sh x86_64-macos out/inputs out/macos-x86_64 \
    out/dist/studio-candidate-x86_64-macos.tar.zst
```

The candidate archive contains `AOSStudio.app`. CI uploads the archive before checking the bundle, native architecture and deployment targets. ARM64 acceptance also launches the IDE with an isolated profile and checks Skiko, FFmpeg and AAPT2. The Intel runtime checks require an Intel host or Rosetta.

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
