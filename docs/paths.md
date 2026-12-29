# User paths on Linux, macOS and Windows

These defaults apply to AOSStudio (`AOSStudio2026.2`) and Android Studio Rabbit 2 Patch 2 (`AndroidStudio2026.2.2`). For another release, substitute its profile name. On Linux and macOS, `~` is your home directory. On Windows, paste paths containing `%USERPROFILE%`, `%APPDATA%` or `%LOCALAPPDATA%` into the File Explorer address bar.

## IDE profiles

The configuration directory holds preferences, keymaps and recent projects. The IDE saves its SDK selection in `options/android.sdk.path.xml` under that directory. The system directory holds indexes, caches and Local History. Logs include `idea.log`. User-installed plugins live in the profile, while bundled plugins ship inside the application. Local discovery records identify running IDE instances across versions from the same vendor.

### Linux

| Purpose | Android Studio | AOSStudio |
| --- | --- | --- |
| Configuration | `~/.config/Google/AndroidStudio2026.2.2/` | `~/.config/AOSStudio/AOSStudio2026.2/` |
| System directory | `~/.cache/Google/AndroidStudio2026.2.2/` | `~/.cache/AOSStudio/AOSStudio2026.2/` |
| User-installed plugins | `~/.local/share/Google/AndroidStudio2026.2.2/plugins/` | `~/.local/share/AOSStudio/AOSStudio2026.2/plugins/` |
| Logs | `~/.cache/Google/AndroidStudio2026.2.2/log/` | `~/.cache/AOSStudio/AOSStudio2026.2/log/` |
| Local IDE discovery | `~/.local/share/Google/discovery/` | `~/.local/share/AOSStudio/discovery/` |

`XDG_CONFIG_HOME`, `XDG_CACHE_HOME` and `XDG_DATA_HOME` replace `~/.config`, `~/.cache` and `~/.local/share` respectively when configured.

### macOS

| Purpose | Android Studio | AOSStudio |
| --- | --- | --- |
| Configuration | `~/Library/Application Support/Google/AndroidStudio2026.2.2/` | `~/Library/Application Support/AOSStudio/AOSStudio2026.2/` |
| System directory | `~/Library/Caches/Google/AndroidStudio2026.2.2/` | `~/Library/Caches/AOSStudio/AOSStudio2026.2/` |
| User-installed plugins | `~/Library/Application Support/Google/AndroidStudio2026.2.2/plugins/` | `~/Library/Application Support/AOSStudio/AOSStudio2026.2/plugins/` |
| Logs | `~/Library/Logs/Google/AndroidStudio2026.2.2/` | `~/Library/Logs/AOSStudio/AOSStudio2026.2/` |
| Local IDE discovery | `~/Library/Application Support/Google/discovery/` | `~/Library/Application Support/AOSStudio/discovery/` |

In Finder, press **Shift–Command–G** to open a path under `~/Library`.

### Windows

| Purpose | Android Studio | AOSStudio |
| --- | --- | --- |
| Configuration | `%APPDATA%\Google\AndroidStudio2026.2.2` | `%APPDATA%\AOSStudio\AOSStudio2026.2` |
| System directory | `%LOCALAPPDATA%\Google\AndroidStudio2026.2.2` | `%LOCALAPPDATA%\AOSStudio\AOSStudio2026.2` |
| User-installed plugins | `%APPDATA%\Google\AndroidStudio2026.2.2\plugins` | `%APPDATA%\AOSStudio\AOSStudio2026.2\plugins` |
| Logs | `%LOCALAPPDATA%\Google\AndroidStudio2026.2.2\log` | `%LOCALAPPDATA%\AOSStudio\AOSStudio2026.2\log` |
| Local IDE discovery | `%APPDATA%\Google\discovery` | `%APPDATA%\AOSStudio\discovery` |

By default, `%APPDATA%` expands to `%USERPROFILE%\AppData\Roaming` and `%LOCALAPPDATA%` to `%USERPROFILE%\AppData\Local`.

On all three platforms, `idea.config.path`, `idea.system.path`, `idea.plugins.path` and `idea.log.path` can override the corresponding directories. [Android Studio directory reference](https://developer.android.com/studio/troubleshoot#directories), [AOSStudio assembler](../scripts/assemble.sh).

## Projects and SDK installation

| Platform | Purpose | Android Studio | AOSStudio |
| --- | --- | --- | --- |
| Linux | New projects | `~/AndroidStudioProjects/` | `~/AOSStudioProjects/` |
| Linux | SDK | `~/Android/Sdk/` | `~/AOSP/Sdk/` |
| macOS | New projects | `~/AndroidStudioProjects/` | `~/AOSStudioProjects/` |
| macOS | SDK | `~/Library/Android/sdk/` | `~/Library/AOSP/sdk/` |
| Windows | New projects | `%USERPROFILE%\AndroidStudioProjects` | `%USERPROFILE%\AOSStudioProjects` |
| Windows | SDK | `%LOCALAPPDATA%\Android\Sdk` | `%LOCALAPPDATA%\AOSP\Sdk` |

The New Project wizard uses a configured default or the last project location before falling back to the directory above. The SDK directory contains installed platforms, build tools, platform tools, NDKs, emulator binaries and base system images.

SDK Manager and Device Manager use the SDK selected in AOSStudio. To share an installation or change a previously saved path, use **SDK Manager → Android SDK Location → Edit**. Both IDEs can update packages in a shared SDK.

AOSStudio keeps a valid `sdk.dir` in a Gradle project's `local.properties` even when it points to a different SDK. Projects without `sdk.dir` use the SDK selected in AOSStudio. Neither opening a project nor setting `ANDROID_HOME` or `ANDROID_SDK_ROOT` changes that selection. [SDK and project defaults](../patches/tools-adt-idea.patch), [SDK selection](../patches/tools-adt-idea/sdk-selection.patch).

## Android tools and virtual devices

| Platform | Purpose | Android Studio | AOSStudio |
| --- | --- | --- | --- |
| Linux and macOS | Android user and emulator settings | `~/.android/` | `~/.aosp/` |
| Linux and macOS | Debug keystore | `~/.android/debug.keystore` | `~/.aosp/debug.keystore` |
| Linux and macOS | Virtual devices | `~/.android/avd/` | `~/.aosp/avd/` |
| Windows | Android user and emulator settings | `%USERPROFILE%\.android` | `%USERPROFILE%\.aosp` |
| Windows | Debug keystore | `%USERPROFILE%\.android\debug.keystore` | `%USERPROFILE%\.aosp\debug.keystore` |
| Windows | Virtual devices | `%USERPROFILE%\.android\avd` | `%USERPROFILE%\.aosp\avd` |

`ANDROID_USER_HOME` holds the `repositories.cfg` source list, the repository cache and the default debug keystore. Projects can specify a different signing configuration. `ANDROID_EMULATOR_HOME` holds emulator preferences. `ANDROID_AVD_HOME` holds device definitions, writable disk images and snapshots. Sharing an SDK lets both IDEs use the same base images while keeping their virtual devices separate.

The AOSStudio launchers set these paths for the IDE and its child processes. Explicit Android user, emulator and AVD paths take precedence. A legacy `ANDROID_PREFS_ROOT` or `ANDROID_SDK_HOME` setting also takes precedence over the default Android user directory. SDK commands run from a separate shell use that shell's environment. [Linux and Windows native launcher](../patches/launcher-aosstudio-paths.patch), [Linux fallback and macOS script](../scripts/launch.sh), [Android tools environment variables](https://developer.android.com/tools/variables).

## Shared paths

| Purpose | Linux and macOS | Windows |
| --- | --- | --- |
| Gradle User Home | `~/.gradle/` | `%USERPROFILE%\.gradle` |
| ADB host keys | `~/.android/adbkey` and `~/.android/adbkey.pub` | `%USERPROFILE%\.android\adbkey` and `%USERPROFILE%\.android\adbkey.pub` |
| Emulator console token | `~/.emulator_console_auth_token` | `%USERPROFILE%\.emulator_console_auth_token` |

Gradle User Home contains properties, init scripts, caches, wrapper distributions and daemon logs. A configured Gradle User Home overrides the default. Both IDEs use the local ADB server on port `5037` by default. The native server keeps its host keys in `.android` even when AOSStudio uses `.aosp`. The console token authenticates local emulator console connections.

Both IDEs opening the same checkout share the project's `local.properties` file, including its `sdk.dir` setting. They also share IDE project settings in `.idea/`, Gradle state in `.gradle/` and build output in each project or module's `build/` directory.

[Gradle directory layout](https://docs.gradle.org/current/userguide/directory_layout.html), [ADB client and server](https://developer.android.com/tools/adb#howadbworks), [ADB user directory source](https://android.googlesource.com/platform/packages/modules/adb/+/9084198a2d4b0f6a0f174260fb42da33485b684d/adb_utils.cpp#275), [Emulator console authentication](https://developer.android.com/studio/run/emulator-console).
