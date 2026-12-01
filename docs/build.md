# Local Linux x86-64 build

The local build uses the public `studio-2026.2.2` manifest and the source revisions in `locks/projects.tsv`. The local input intake records the exact archives in `locks/inputs.sha256`. Store those archives in `out/inputs/`. The prepared cache holds upstream sources, published AOSStudio components, Ubuntu host packages, locked Bazel inputs and audited Linux Layoutlib and profiler files.

The dependency archives contain the input registries, primary artifacts and workspace metadata. Populate them from the audited local intake for this revision. Keep a copy of the input archives if you remove the workspace used to acquire them. The offline builder checks all archive hashes before unpacking. It uses Bubblewrap, an ext4 or other disk-backed build directory, the Ubuntu build tools, and no system package changes. Assembly renders the splash screen from `assets/logo.svg` with `rsvg-convert`, provided by Ubuntu's `librsvg2-bin` package.

Run `bash scripts/fetch-sources.sh` to populate `out/inputs/source/` from the public Git commits and JBR source archive. Run `bash scripts/fetch-binaries.sh` to fetch the locked upstream Bazel tools, AOSStudio releases and Ubuntu bootstrap packages. Run `bash scripts/fetch-layoutlib.sh` to fetch the qualified Linux files from the locked Layoutlib checkout and the font notices from their pinned AOSP source. Run `bash scripts/fetch-registries.sh` to recreate both Bazel registries and the selected patch files from one fixed upstream commit. These commands verify new and existing inputs against `locks/inputs.sha256`. The remaining archives come from the audited local intake described above.

Run the following commands from the repository root.

```sh
run="$PWD/out/runs/cold-linux-x86_64"
scripts/cold.sh prepare "$run"
scripts/cold.sh preflight "$run"
scripts/cold.sh build "$run"
scripts/cold.sh verify "$run"
```

Preflight configures JBR and runs Bazel analysis for the whole IntelliJ launcher and Android plugin archive targets. It validates the declared leaf artifacts in both resolved action graphs. Android plugin analysis uses an independently checksummed `out/reference-intellij-sdk.tar` from the prior public-source build solely to qualify the dependency graph before compiling. The builder moves that SDK out of the source workspace after preflight, uses empty compilation output bases, and compares the real SDK specification against the qualified reference before rebuilding the Android plugin archive.

The build produces `AOSStudio/bin/aosstudio` inside the run directory. The application directory contains the IDE, its bundled plugins and JBR. Assembly omits JBR's `lib/src.zip` and separate debug files and uses the locked NDK's `llvm-strip` on the packaged ELF executables and shared libraries. The source archive and debug information remain available in the build outputs. SDK packages, the NDK, the host emulator and system images are installed separately as needed. The GUI test uses an empty X11 profile, the separately installed AOSStudio SDK 37, and the local SDK repository. Set `ANDROID_HOME` to an installed SDK and `AOSSTUDIO_SDK_REPOSITORY` to its repository URL when testing the development application outside the build sandbox. The development launcher defaults to an empty local repository.

Build and analysis logs remain in the run directory. Reuse of the prepared download inputs still allows a cold build because the runtime, IntelliJ and Android plugin compilation outputs are generated in the new run.

See [Linux user paths](paths.md) for the IDE profile, SDK and emulator defaults and the paths shared with Android Studio.
