package org.aosstudio.tests;

import com.android.tools.idea.gradle.project.common.GradleInitScripts;
import com.android.tools.idea.gradle.project.sync.SdkSync;
import com.android.tools.idea.gradle.project.sync.idea.SdkSyncUtil;
import com.android.tools.idea.gradle.util.LocalProperties;
import com.android.tools.idea.sdk.AndroidSdks;
import com.android.tools.idea.sdk.IdeSdks;
import com.intellij.ide.AppLifecycleListener;
import com.intellij.openapi.actionSystem.ActionManager;
import com.intellij.openapi.application.ApplicationManager;
import com.intellij.openapi.application.PathManager;
import com.intellij.openapi.editor.highlighter.EditorHighlighterFactory;
import com.intellij.openapi.project.ProjectManager;
import com.intellij.util.MemoryDumpHelper;
import com.sun.management.HotSpotDiagnosticMXBean;
import java.io.File;
import java.io.IOException;
import java.lang.management.ManagementFactory;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import org.jetbrains.android.sdk.AndroidSdkUtils;

public final class SdkIsolation implements AppLifecycleListener {
    @Override
    public void welcomeScreenDisplayed() {
        ApplicationManager.getApplication().invokeLater(() -> {
            try {
                checkCrashDiagnostics();
                checkCppHighlighting();
                new CppTyping().check();
                checkSdkSelection();
            } catch (Throwable failure) {
                failure.printStackTrace();
                System.exit(1);
            }
        });
    }

    private static void checkCrashDiagnostics() {
        var vm = ManagementFactory.getPlatformMXBean(HotSpotDiagnosticMXBean.class);
        for (String option : List.of("HeapDumpOnOutOfMemoryError", "HeapDumpBeforeFullGC", "HeapDumpAfterFullGC")) {
            expect(option, "false", vm.getVMOption(option).getValue());
        }
        expect("IDE heap snapshots", false, MemoryDumpHelper.memoryDumpAvailable());
        expect("heap snapshot action", null, ActionManager.getInstance().getAction("UserInvokedHeapDumpSnapshot"));
        Path cache = Path.of(PathManager.getDefaultSystemPathFor(PathManager.getPathsSelector()));
        Path report = Path.of(vm.getVMOption("ErrorFile").getValue());
        if (!report.startsWith(cache) || !Files.isDirectory(report.getParent())) {
            throw new AssertionError("JVM crash logs must go to an existing cache directory: " + report);
        }
    }

    private static void checkCppHighlighting() {
        // Consecutive extern "C" definitions used to lose highlighting after about 25 functions.
        var code = new StringBuilder();
        for (int i = 0; i < 32; i++) {
            code.append("extern \"C\" int f").append(i).append("() { return 1; }\n");
        }
        var editor = EditorHighlighterFactory.getInstance().createEditorHighlighter(null, "native.cpp");
        editor.setText(code.toString());
        var first = editor.createIterator(code.indexOf("return")).getTextAttributes().getForegroundColor();
        if (first == null) throw new AssertionError("Missing C++ keyword highlighting");
        expect("C++ return after extern definitions", first,
            editor.createIterator(code.lastIndexOf("return")).getTextAttributes().getForegroundColor());

        // Identical lines need different highlighting when an earlier edit opens a comment.
        String commented = "/*\n" + code + "*/\n" + code;
        editor.setText(commented);
        if (first.equals(editor.createIterator(commented.indexOf("return")).getTextAttributes().getForegroundColor())) {
            throw new AssertionError("C++ keyword still highlighted inside a block comment");
        }
        expect("C++ return after closing comment", first,
            editor.createIterator(commented.lastIndexOf("return")).getTextAttributes().getForegroundColor());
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
        checkAgpSdk(project, external);
        expect("device tools", null, tools.tryToChooseSdkHandler().getLocation());
        expect("first SDK installation", managed, AndroidSdkUtils.getAndroidSdkPathOrDefault());

        ApplicationManager.getApplication().runWriteAction(() -> { ide.setAndroidSdkPath(managed); });
        sync.syncIdeAndProjectAndroidSdks(new LocalProperties(project), null);
        expect("project with a different SDK", external, new LocalProperties(project).getAndroidSdkPath());
        expect("IDE after import", managed.toPath(), tools.tryToChooseSdkHandler().getLocation());
        checkAgpSdk(project, external);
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
        checkAgpSdk(fresh, managed);

        ApplicationManager.getApplication().runWriteAction(() -> { ide.setAndroidSdkPath(external); });
        expect("explicit sharing", external.toPath(), tools.tryToChooseSdkHandler().getLocation());
        Files.createFile(home.resolve("sdk-isolation-passed"));
    }

    private static void checkAgpSdk(File project, File sdk) throws IOException {
        var args = new ArrayList<String>();
        GradleInitScripts.addSdkAgp(project, args);
        expect("Gradle SDK for " + project, true, args.contains("-Daosstudio.sdk=" + sdk.getAbsolutePath()));
        int index = args.indexOf("--init-script");
        if (index < 0) throw new AssertionError("No AGP init script for " + project);
        expect("AGP init script", Path.of(PathManager.getHomePath(), "bin", "agp.init.gradle"), Path.of(args.get(index + 1)));
    }

    private static void expect(String scenario, Object expected, Object actual) {
        if (!Objects.equals(expected, actual)) {
            throw new AssertionError(scenario + " expected " + expected + ", got " + actual);
        }
    }
}
