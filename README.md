# AOSStudio

AOSStudio is a source-built Android development environment based on IntelliJ Platform and the public Android Studio sources. The IDE ships with JetBrains Runtime. SDK packages are available through the AOSStudio SDK repository.

The published Linux distribution targets `x86_64-linux-gnu`. Candidate builds are also available for these host ABIs.

- `x86_64-linux-musl`
- `aarch64-linux-gnu`
- `aarch64-linux-musl`
- `aarch64-macos`
- `x86_64-macos`

On macOS 12 or later, extract the candidate archive and open `AOSStudio.app`. XML layout preview is currently unavailable in the macOS candidates. See [the build guide](docs/build.md) for candidate requirements.

**Installing and using AOSStudio and its SDK packages requires no end-user license agreement (EULA).** AOSStudio releases exclude packages governed by the Google Android SDK EULA.

The build and integration code in this repository is licensed under [LICENSE](LICENSE). Upstream sources and bundled components retain their own licenses.
