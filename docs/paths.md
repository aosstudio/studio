# Linux user paths

The paths below assume the default XDG directories. The comparison uses the current AOSStudio development build (`AOSStudio2026.2`) and Android Studio Rabbit 2 Patch 2 (`AndroidStudio2026.2.2`). `~` refers to the current user's home directory.

## IDE profile

| Purpose | Android Studio | AOSStudio | Contents |
| --- | --- | --- | --- |
| Configuration (`idea.config.path`) | `~/.config/Google/AndroidStudio2026.2.2/` | `~/.config/AOSStudio/AOSStudio2026.2/` | IDE preferences, keymaps, recent projects and application-level settings. |
| System directory (`idea.system.path`) | `~/.cache/Google/AndroidStudio2026.2.2/` | `~/.cache/AOSStudio/AOSStudio2026.2/` | Indexes, caches, Local History and temporary IDE data. |
| User-installed plugins (`idea.plugins.path`) | `~/.local/share/Google/AndroidStudio2026.2.2/plugins/` | `~/.local/share/AOSStudio/AOSStudio2026.2/plugins/` | Plugins installed by the user. Bundled plugins live in the application directory. |
| Logs (`idea.log.path`) | `~/.cache/Google/AndroidStudio2026.2.2/log/` | `~/.cache/AOSStudio/AOSStudio2026.2/log/` | `idea.log` and diagnostic logs. |
| Local IDE discovery | `~/.local/share/Google/discovery/` | `~/.local/share/AOSStudio/discovery/` | Instance records for the IDE's local built-in server, scoped to the vendor across versions. |

`XDG_CONFIG_HOME`, `XDG_CACHE_HOME` and `XDG_DATA_HOME` replace `~/.config`, `~/.cache` and `~/.local/share` respectively when configured. AOSStudio sets its own vendor and profile name during assembly. [Android Studio directory reference](https://developer.android.com/studio/troubleshoot#directories), [AOSStudio assembler](../scripts/assemble.sh).

## Projects, SDK and Android user state

| Purpose | Android Studio | AOSStudio | Contents or behavior |
| --- | --- | --- | --- |
| New projects | `~/AndroidStudioProjects/` | `~/AOSStudioProjects/` | Fallback parent directory in the New Project wizard. A configured default or the last project creation location takes precedence. |
| SDK installation | `~/Android/Sdk/` | `~/AOSP/Sdk/` | Installed platforms, build tools, platform tools, NDKs, emulator binaries and base system images. An existing SDK selection or an explicit `ANDROID_HOME` can supply the SDK path. |
| Android user directory (`ANDROID_USER_HOME`) | `~/.android/` | `~/.aosp/` | User settings for Android tools, including the `repositories.cfg` SDK source list and the repository metadata cache under `cache/`. |
| Debug keystore | `~/.android/debug.keystore` | `~/.aosp/debug.keystore` | Default signing key for debug APKs built using the respective Android user directory. Projects with an explicit signing configuration use their configured key. |
| Emulator user settings (`ANDROID_EMULATOR_HOME`) | `~/.android/` | `~/.aosp/` | Per-user emulator configuration, separate from the installed SDK packages. |
| Virtual devices (`ANDROID_AVD_HOME`) | `~/.android/avd/` | `~/.aosp/avd/` | Device definitions, writable disk images and snapshots. |

The AOSStudio launcher sets the Android user paths for the IDE and its child processes. Explicit Android user, emulator and AVD paths take precedence. A legacy `ANDROID_PREFS_ROOT` or `ANDROID_SDK_HOME` setting also takes precedence over the default Android user directory. SDK commands invoked directly from a separate shell use that shell's environment. Existing files remain in their original locations. [AOSStudio launcher](../scripts/launch.sh), [Android tools environment variables](https://developer.android.com/tools/variables).

The new-project and SDK fallbacks are in the Android plugin source and take effect when that plugin is rebuilt and packaged. The older local PoC uses an explicitly configured SDK and sample AVD directory inside the application. [AOSStudio Android plugin patch](../patches/tools-adt-idea.patch).

## Shared paths

| Purpose | Path for both IDEs | Contents or behavior |
| --- | --- | --- |
| Gradle User Home | `~/.gradle/` or the configured Gradle User Home | Gradle properties, init scripts, caches, wrapper distributions and daemon logs. |
| Files inside a project | `<project>/.idea/`, `<project>/local.properties`, `<project>/.gradle/` and project or module `build/` directories | IDE project settings, the project's SDK path (`sdk.dir`), Gradle state and build output. Both IDEs opening the same checkout see the same files. |
| ADB host identity | `~/.android/adbkey` and `~/.android/adbkey.pub` | Host authentication keys owned by the native ADB server. Both IDEs use the local server on port `5037` by default. |
| Emulator console authentication | `~/.emulator_console_auth_token` | Token used by the emulator's local console. |

[Gradle directory layout](https://docs.gradle.org/current/userguide/directory_layout.html), [ADB client and server](https://developer.android.com/tools/adb#howadbworks), [ADB user directory source](https://android.googlesource.com/platform/packages/modules/adb/%2B/da537075677d85a6c3614020ee2fed893d191534/adb_utils.cpp#314), [Emulator console authentication](https://developer.android.com/studio/run/emulator-console).
