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

These open-source clients can request public data without signing in to Studio. Network access depends on the feature and local caches.

| Purpose | Client | Destination |
| --- | --- | --- |
| Class-to-dependency suggestions | `GMavenIndexRepository` can refresh in the background on project open. An offline index ships with the IDE. | `dl.google.com/android/studio/gmaven/index/release/` |
| Gradle plugins, API-level distribution and SDK lint advisories | `KnownGradlePluginsService`, `DistributionService`, `tools/base`'s `GooglePlaySdkIndex` | `dl.google.com/android/studio/metadata/known_gradle_plugins.json`, `distributions.json` in the same directory, `dl.google.com/play-sdk/index/snapshot.gz` |
| Android libraries and inspection artifacts | Gradle's Google repository and `HttpArtifactResolver` | `maven.google.com`, `dl.google.com/dl/android/maven2/` |
| Fonts and Material icons | `FontFileDownloader`, `MaterialIconsMetadataDownloadService`, `MaterialSymbolsUpdater` | `fonts.google.com`, `fonts.googleapis.com`, `fonts.gstatic.com` |
| Sample search | `samples-browser`'s `SamplesService` constructs an unauthenticated index client. | `gsamplesindex.appspot.com/_ah/api/` |
| Documentation and support | Help actions and `AndroidStudioBrowserLauncher` open browser links. | `developer.android.com`, `d.android.com`, `developers.google.com`, `support.google.com` and related reference pages |

## Optional providers

The Android plugin omits Google login, bundled Google API keys, App Quality Insights and Play publishing registrations. The general publishing group requires an available `AppPublisher`. OAuth libraries, generated API types, Gradle support for Firebase projects and endpoint constants can still appear in the package.

The `StudioFlags` defaults include `firebasecrashlytics.googleapis.com`, `playdeveloperreporting.googleapis.com`, `androidpublisher.googleapis.com`, `devicestreaming.googleapis.com`, `testing.googleapis.com`, `monitoring.googleapis.com`, `deeplinkassistant-pa.googleapis.com` and `notifications-pa.googleapis.com`. These integrations depend on separate service clients, account access, project permissions or service credentials. The packaged IDE supplies no Google account or official service credentials.

`GeminiPluginApi` falls back to an unavailable implementation. The general assistant framework and USB connection assistant support IDE workflows. The Agent Client Protocol plugin from `tools/idea/platform/acp` provides the API for user-configured agents. Its catalog starts empty without a provider. The distribution includes no AI assistant or agent implementation.

## Offline checks for an upstream update

Inspect the plugin descriptors and the callers of endpoint constants in the assembled package. Start an isolated IDE with external networking blocked. Use distinct local flag files for the existing cache and the download source. Check project open and explicit refresh, a data-sharing change with consent granted, error handlers, direct crash submission, ZIP export, Google key and publishing extensions, Gemini availability and ACP providers. Capture browser URLs locally and check their decoded fields. Offline checks establish client behavior only. They cannot establish availability or access rights on the remote servers.
