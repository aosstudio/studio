# AOSStudio

AOSStudio is a source-built Android development environment based on IntelliJ Platform and the public Android Studio sources. The IDE ships with JetBrains Runtime. SDK packages are available through the AOSStudio SDK repository.

Download the `aosstudio-<triplet>.tar.zst` archive for your system from the [Nightly release](https://github.com/aosstudio/studio/releases/tag/latest). A successful Build on `main` updates the Nightly archives for the targets selected for that run.

AOSStudio supports the following platforms:

- Linux x86-64 glibc (`x86_64-linux-gnu`) and musl (`x86_64-linux-musl`)
- Linux ARM64 glibc (`aarch64-linux-gnu`) and musl (`aarch64-linux-musl`)
- macOS 12 or later on Apple Silicon (`aarch64-macos`) and Intel (`x86_64-macos`)
- Windows 10 or later on x86-64 (`x86_64-windows`) and ARM64 (`aarch64-windows`)

On macOS, remove the quarantine attribute from the downloaded archive **before extracting it**.

```sh
xattr -d com.apple.quarantine /path/to/aosstudio-*-macos.tar.zst
```

**Installing and using AOSStudio and its SDK packages requires no end-user license agreement (EULA).** AOSStudio releases exclude packages governed by the Google Android SDK EULA.

For build requirements, see the [build guide](docs/build.md).

The build and integration code in this repository is licensed under [LICENSE](LICENSE). Upstream sources and bundled components retain their own licenses.
