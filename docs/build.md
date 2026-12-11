# Local Linux x86-64 build

Studio builds from the public `studio-2026.2.2` manifest and the revisions in `locks/projects.tsv`. The separately installed SDK and the build-time JDK, R8, and NDK come from the locked AOSStudio releases. The Ubuntu OpenJDK packages in the bootstrap lock supply JDKs required by the source build. Debian supplies the build compiler and system libraries.

Use Linux x86-64 with Docker and a disk-backed checkout. Initialize the shared build submodule and fetch the verified inputs from the repository root.

```sh
git submodule update --init -- build-common
make fetch
```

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

JBR and IntelliJ each have an independent branch draft Release asset. The shared client checks digests and handles multipart assets. To rebuild one, remove its archive or multipart manifest from the branch draft. A changed JBR requires a fresh IntelliJ export. The IntelliJ job configures 24 GiB of disk swap and 4 GiB of zram on the runner before starting the Debian container. The manual Build inputs `intellij_swap_gib` and `intellij_zram_gib` set those sizes in GiB.

Four Android ABI jobs consume the same Protobuf host generators. The Studio job restores their Bazel caches and compiles the Android plugins. For x86-64 glibc, it packages Studio and uploads the archive before the GUI check. A successful Build of this target on `main` publishes `aosstudio-x86_64-linux-gnu.tar.zst` to the `latest` Nightly prerelease.

## Linux host candidates

The manual Build defaults to `x86_64-linux-gnu`. Select `all` to build every supported Linux target, or select any combination of the four individual targets.

The host matrix uses a shared IDE archive from the same Build run. The handoff omits JBR. The matrix builds JBR and selected host libraries in native Alpine for `x86_64-linux-musl` and `aarch64-linux-musl`, and in native Debian for `aarch64-linux-gnu`. The repack step selects the launcher architecture and installs the target host libraries. The JARs and all four Android device-side ABIs come from the shared build.

The Build run provides `studio-candidate-<triplet>.tar.zst` artifacts and verifies the welcome window, Skiko raster rendering, FFmpeg decoder and parser initialization, and native AAPT2. Each triplet uses its own checksum-locked verification SDK. The Linux x86-64 glibc candidate also verifies XML layout rendering and an accessibility finding with the source-built Layoutlib. Other candidates share the Java and resource build and still need their own Layoutlib JNI libraries. Profiling and device mirroring require additional runtime coverage before publication.

## Local Layoutlib build

The Linux x86-64 glibc Layoutlib build uses the AOSP 17 r2 sources in `locks/layoutlib-native-x86_64-linux-gnu.tsv`. It exports the locked revisions directly from AOSP. Soong resolves the host dependencies inside a network namespace. The build checks the source input set against the full AOSP reference graph and runs a Ninja dry run before compiling either library.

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
