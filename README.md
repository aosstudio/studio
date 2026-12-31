# AOSStudio

AOSStudio is an open-source Android development environment built from IntelliJ Platform and the public Android Studio sources.

![](./screenshots/studio.png)

Download the `aosstudio-<triplet>.tar.zst` archive for your system from [Releases](https://github.com/aosstudio/studio/releases).

- Linux x86-64 with glibc 2.38 or later (`x86_64-linux-gnu`) or musl (`x86_64-linux-musl`)
- Linux ARM64 with glibc 2.38 or later (`aarch64-linux-gnu`) or musl (`aarch64-linux-musl`)
- macOS 12 or later on Apple Silicon (`aarch64-macos`) and Intel (`x86_64-macos`)
- Windows 10 or later on x86-64 (`x86_64-windows`) and ARM64 (`aarch64-windows`)

Linux glibc builds require a systemd distribution providing `libsystemd.so.0`.

On macOS, remove the quarantine attribute from the downloaded archive **before extracting it**.

```sh
xattr -d com.apple.quarantine /path/to/aosstudio-*-macos.tar.zst
```

Extract the archive and launch `AOSStudio/bin/aosstudio` on Linux, `AOSStudio.app` on macOS or `AOSStudio\bin\aosstudio.exe` on Windows.

**Installing and using AOSStudio and its SDK packages requires no end-user license agreement (EULA).**

The build and integration code in this repository is licensed under [LICENSE](LICENSE). Upstream sources and bundled components retain their own licenses.
