package org.aosstudio.tests;

import com.android.tools.idea.gradle.project.sync.SdkSync;
import com.android.tools.idea.gradle.project.sync.idea.SdkSyncUtil;
import com.android.tools.idea.gradle.util.LocalProperties;
import com.android.tools.idea.sdk.AndroidSdks;
import com.android.tools.idea.sdk.IdeSdks;
import com.intellij.ide.AppLifecycleListener;
import com.intellij.openapi.application.ApplicationManager;
import com.intellij.openapi.project.ProjectManager;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Objects;
import org.jetbrains.android.sdk.AndroidSdkUtils;

public final class SdkIsolation implements AppLifecycleListener {
    @Override
    public void welcomeScreenDisplayed() {
        ApplicationManager.getApplication().invokeLater(() -> {
            try {
                checkSdkSelection();
            } catch (Throwable failure) {
                failure.printStackTrace();
                System.exit(1);
            }
        });
    }

    private static void checkSdkSelection() throws IOException {
        if (!Boolean.getBoolean("ide.native.launcher")) {
            throw new AssertionError("Expected the native IDE launcher");
        }
        expect("SDK catalog", System.getenv("AOSSTUDIO_SDK_REPOSITORY"), System.getProperty("sdk.test.base.url"));
        Path home = Path.of(System.getProperty("user.home"));
        File external = new File(System.getenv("ANDROID_HOME"));
        File managed = home.resolve("AOSP/Sdk").toFile();
        File project = Files.createDirectory(home.resolve("existing")).toFile();
        LocalProperties properties = new LocalProperties(project);
        properties.setAndroidSdkPath(external);
        properties.save();
        var ide = IdeSdks.getInstance();
        var sync = SdkSync.getInstance();
        var tools = AndroidSdks.getInstance();

        sync.syncIdeAndProjectAndroidSdks(new LocalProperties(project), null);
        expect("existing project", external, new LocalProperties(project).getAndroidSdkPath());
        expect("unconfigured IDE", null, ide.getAndroidSdkPath());
        expect("device tools", null, tools.tryToChooseSdkHandler().getLocation());
        expect("first SDK installation", managed, AndroidSdkUtils.getAndroidSdkPathOrDefault());

        ApplicationManager.getApplication().runWriteAction(() -> { ide.setAndroidSdkPath(managed); });
        sync.syncIdeAndProjectAndroidSdks(new LocalProperties(project), null);
        expect("project with a different SDK", external, new LocalProperties(project).getAndroidSdkPath());
        expect("IDE after import", managed.toPath(), tools.tryToChooseSdkHandler().getLocation());
        for (File sdk : List.of(external, managed)) {
            File framework = new File(sdk, "platforms/android-37.0/android.jar");
            var selected = SdkSyncUtil.computeSdkReloadingAsNeeded(
                tools, ProjectManager.getInstance().getDefaultProject(), "app", "android-37.0",
                List.of(framework.getPath()), ide);
            expect("module SDK for " + framework, sdk.getPath(), selected == null ? null : selected.getHomePath());
        }
        File fresh = Files.createDirectory(home.resolve("fresh")).toFile();
        sync.syncIdeAndProjectAndroidSdks(new LocalProperties(fresh), null);
        expect("new project", managed, new LocalProperties(fresh).getAndroidSdkPath());

        ApplicationManager.getApplication().runWriteAction(() -> { ide.setAndroidSdkPath(external); });
        expect("explicit sharing", external.toPath(), tools.tryToChooseSdkHandler().getLocation());
        Files.createFile(home.resolve("sdk-isolation-passed"));
    }

    private static void expect(String scenario, Object expected, Object actual) {
        if (!Objects.equals(expected, actual)) {
            throw new AssertionError(scenario + " expected " + expected + ", got " + actual);
        }
    }
}
