# Google integrations

This inventory covers the Studio 2026.2.2 sources in [the project lock](../locks/projects.tsv) and the bundled plugins. Android client names below refer to `tools/adt/idea` unless another source is named. A project, a separately installed plugin or a build tool running outside the IDE can make its own requests.

## Product services

| Purpose | Client and upstream destination | AOSStudio behavior |
| --- | --- | --- |
| Usage statistics | `AndroidStudioInitializer`, `AndroidStudioAnalyticsImpl` and `tools/analytics-library` publishers for `play.google.com/log?format=raw` and `play.googleapis.com/log` | Disable the Android tracker and settings at startup. Never start anonymous or signed-in publishing, including after a data-sharing preference change. |
| IDE crashes and performance reports | `AndroidStudioErrorReportSubmitter` and `StudioCrashReporter` use Google's registered Android Studio product at `clients2.google.com/cr/report` or `/cr/staging_report`. | Omit the error submitter and reject direct background submissions before HTTP dispatch. **Collect Logs and Diagnostic Data** saves a local ZIP. Review its contents before sharing. |
| Feedback | `SubmitBugReportAction`, Profiler `Notification` and `tools/idea`'s `StudioStartupErrorHandler` previously opened `issuetracker.google.com`. | Open an editable [GitHub issue](https://github.com/aosstudio/studio/issues/new). Opening the form sends prefilled fields in the URL. The main form includes IDE, runtime, OS, display, toolchain and enabled third-party plugin details. It reports whether a CMake directory was specified. Profiler and startup links include runtime and host details, plus the exception class for startup failures. Filing requires a GitHub account and manual submission. |
| Remote flags, surveys and notifications | `ServerFlagDownloader` fetches `dl.google.com/android/studio/server_flags/release/<version>/serverflaglist.protobuf` without an account. | Skip the project-open download. Both ordinary and refreshable flag lookups use built-in defaults and ignore any cached file. |
| IDE and SDK updates | `AndroidStudioResourceUrls` and `tools/base`'s `AndroidSdkHandler` have upstream defaults under `dl.google.com/android/studio/patches` and `dl.google.com/android/repository`. | IDE updates use local `updates.xml`. SDK Manager and Device Manager use the AOSStudio SDK catalog for the host, which points to the matching system image catalog. |

## Public resources

Build Analyzer reads the bundled `knownGradlePluginsData/plugins.json` through `LocalKnownGradlePluginsServiceImpl`. Its refresh method does nothing. The URL for `known_gradle_plugins.json` belongs to a separate implementation that the Android plugin does not register.

The following clients can request public data without signing in to Studio. Bundled indexes support lookups offline. Downloading the corresponding artifacts still requires a local copy or network access.

| Purpose | Client | Destination |
| --- | --- | --- |
| Class-to-dependency suggestions | `GMavenIndexRepository` can refresh in the background on project open. An offline index ships with the IDE. | `dl.google.com/android/studio/gmaven/index/release/` |
| API-level distribution and SDK lint advisories | `DistributionService` and `IdeGooglePlaySdkIndex` can fall back to bundled distribution data and a Play SDK Index snapshot. | `dl.google.com/android/studio/metadata/distributions.json`, `dl.google.com/play-sdk/index/snapshot.gz` |
| Android libraries and inspection artifacts | Gradle's Google repository and `HttpArtifactResolver` | `maven.google.com`, `dl.google.com/dl/android/maven2/` |
| Fonts and Material icons | The IDE includes a font directory and icon metadata. `FontFileDownloader`, `MaterialIconsMetadataDownloadService` and `MaterialSymbolsUpdater` fetch files or refresh metadata. | `fonts.google.com`, `fonts.googleapis.com`, `fonts.gstatic.com` |
| Sample search | `SampleImportAction` uses `SamplesService` to fetch the sample list. This action requires network access. | `gsamplesindex.appspot.com/_ah/api/` |
| Documentation and support | Help actions and `AndroidStudioBrowserLauncher` open browser links. | `developer.android.com`, `d.android.com`, `developers.google.com`, `support.google.com` and related reference pages |

## Optional providers

The Android plugin omits Google login, bundled Google API keys, App Quality Insights and Play publishing registrations. The general publishing group requires an available `AppPublisher`. OAuth libraries, generated API types, Gradle support for Firebase projects and endpoint constants can still appear in the package.

The `StudioFlags` defaults include `firebasecrashlytics.googleapis.com`, `playdeveloperreporting.googleapis.com`, `androidpublisher.googleapis.com`, `devicestreaming.googleapis.com`, `testing.googleapis.com`, `monitoring.googleapis.com`, `deeplinkassistant-pa.googleapis.com` and `notifications-pa.googleapis.com`. These integrations depend on separate service clients, account access, project permissions or service credentials. The packaged IDE supplies no Google account or official service credentials.

`GeminiPluginApi` falls back to an unavailable implementation. The general assistant framework and USB connection assistant support IDE workflows. The distribution includes no AI assistant or agent implementation.

The Agent Client Protocol (ACP) plugin from `tools/idea/platform/acp` exposes extension points for an agent catalog and a process launcher. Neither has a bundled provider. Adding an `acp.json` file alone cannot populate the catalog or launch agents. Without a launcher, the platform reports that AI Assistant is required. An independent plugin can implement `AcpAgentsCatalogProvider` and `AcpProcessLauncherProvider` to supply both services.

## Offline checks for an upstream update

Start with an empty system directory. After the Google Maven refresh fails offline, check that `RecyclerView` resolves to `androidx.recyclerview:recyclerview`. Look up the Kotlin Gradle plugin, a platform distribution, a library in the Play SDK Index, a font family and a Material icon. Confirm the ACP catalog starts empty and a temporary provider can receive a launch request without starting a process.

Inspect the plugin descriptors and the callers of endpoint constants in the assembled package. Start an isolated IDE with external networking blocked. Use distinct local flag files for the existing cache and the download source. Check project open and explicit refresh, a data-sharing change with consent granted, error handlers, direct crash submission, ZIP export, Google key and publishing extensions, Gemini availability and ACP providers. Capture browser URLs locally and check their decoded fields. Offline checks establish client behavior only. They cannot establish availability or access rights on the remote servers.
