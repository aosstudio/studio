# Local Linux x86-64 build

The build uses the public `studio-2026.2.2` manifest and the source revisions in `locks/projects.tsv`. It obtains upstream sources, published AOSStudio components, Ubuntu bootstrap packages, locked Bazel dependencies and qualified Linux Layoutlib and profiler files. Downloaded inputs are stored under `out/inputs/` and checked against `locks/inputs.sha256`.

Use an ext4 or other disk-backed build directory and a Linux host with Bubblewrap and unprivileged user namespaces. The build expects the host compiler, standard build and X11 development tools, Python, and `rsvg-convert` from Ubuntu's `librsvg2-bin` package. JBR also requires `libdbus-1-dev`, `libwayland-dev`, `libxkbcommon-dev` and `wayland-protocols` on Ubuntu. GUI verification uses the host's Xvfb and `xwininfo`.

Fetch the locked inputs from the repository root. The file-set downloader verifies each file against its list in `locks/` before packing the archive.

```sh
for group in sources binaries layoutlib registries; do
    bash "scripts/fetch-$group.sh" || exit
done
for group in maven toolchains workspace overrides; do
    python3 scripts/fetch-file-set.py "$group" out/inputs || exit
done
(cd out/inputs && sha256sum --check --strict ../../locks/inputs.sha256)
```

Run the following commands from the repository root.

```sh
run="$PWD/out/runs/cold-linux-x86_64"
scripts/cold.sh prepare "$run"
scripts/cold.sh preflight "$run"
scripts/cold.sh build "$run"
scripts/cold.sh verify "$run"
```

The offline builder checks the input archive digests before unpacking. Preflight configures JBR and checks the IntelliJ launcher action graph. After the newly built IntelliJ platform is exported, the builder checks the Android plugin action graph against that export before compiling the plugins.

The build produces `AOSStudio/bin/aosstudio` inside the run directory. The application directory contains the IDE, its bundled plugins and JBR. Assembly omits JBR's `lib/src.zip` and separate debug files and uses the locked NDK's `llvm-strip` on the packaged ELF executables and shared libraries. The source archive and debug information remain available in the build outputs. SDK packages, the NDK, the host emulator and system images are installed separately as needed. The GUI test uses an empty X11 profile, the separately installed AOSStudio SDK 37, and the local SDK repository. Set `ANDROID_HOME` to an installed SDK and `AOSSTUDIO_SDK_REPOSITORY` to its repository URL when testing the development application outside the build sandbox. The development launcher defaults to an empty local repository.

Build and analysis logs remain in the run directory. Reuse of the prepared download inputs still allows a cold build because the runtime, IntelliJ and Android plugin compilation outputs are generated in the new run.

The manual GitHub Build fetches and verifies these same inputs on hosted runners and publishes each input cache group to GHCR. A second runner restores and checks each group. Enable `cache_only` to stop after this verification.

A full Build runs independent JBR and IntelliJ jobs before building the Android plugins. Each job checks the branch's draft Release for its own archive. On a miss it builds from the locked sources offline and uploads the archive. Cache restores check the release asset's size and SHA-256.

Remove `studio-intellij-linux-x86_64.tar.zst` from the branch draft to rebuild IntelliJ while reusing JBR. If a JBR input changes, remove both archives so IntelliJ is rebuilt with the new runtime. Changes limited to the Android plugins or application assembly can reuse both archives.

The native host job builds the Protobuf code generators. Four Android jobs then run in parallel for `x86`, `x86_64`, `armeabi-v7a` and `arm64-v8a`. Each job builds the native outputs consumed by the Android plugins using the same Bazel configuration transition as the plugin build. The jobs transfer Bazel disk caches as Actions artifacts. The Studio job restores the caches, builds the remaining actions, uploads the assembled application, and verifies it in Xvfb.

After verification passes on `main`, Build updates the `latest` tag and publishes `aosstudio-linux-x86_64.tar.zst` to the `Nightly build` prerelease.

See [Linux user paths](paths.md) for the IDE profile, SDK and emulator defaults and the paths shared with Android Studio.
