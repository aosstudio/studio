package org.aosstudio.tests;

import com.intellij.codeInsight.hint.HintUtil;
import com.intellij.codeInsight.navigation.actions.GotoDeclarationAction;
import com.intellij.execution.configurations.GeneralCommandLine;
import com.intellij.openapi.application.PathManager;
import com.intellij.openapi.application.ReadAction;
import com.intellij.openapi.fileEditor.FileEditorManager;
import com.intellij.openapi.util.TextRange;
import com.intellij.openapi.vfs.VirtualFile;
import com.intellij.platform.lsp.api.LspClient;
import com.intellij.platform.lsp.api.LspClientDescriptor;
import com.intellij.platform.lsp.api.LspClientManager;
import com.intellij.platform.lsp.api.LspClientManagerListener;
import com.intellij.platform.lsp.api.LspIntegrationProvider;
import com.intellij.testFramework.PlatformTestUtil;
import com.intellij.testFramework.PsiTestUtil;
import com.intellij.testFramework.fixtures.BasePlatformTestCase;
import com.intellij.testFramework.fixtures.IdeaTestFixtureFactory;
import com.intellij.testFramework.fixtures.TempDirTestFixture;
import com.intellij.util.concurrency.AppExecutorUtil;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import javax.swing.text.StyledDocument;

public final class CppHover extends BasePlatformTestCase {
    @Override
    protected TempDirTestFixture createTempDirTestFixture() {
        return IdeaTestFixtureFactory.getFixtureFactory().createTempDirTestFixture();
    }

    public void testCtrlHoverOnMemberCall() throws Exception {
        var source = "struct Env { int NewObjectArray(int length); };\nint use(Env *env) { return env->NewObjectArray(1); }";
        var psi = myFixture.configureByText("sample.cpp", source);
        var file = psi.getVirtualFile();
        var editor = myFixture.getEditor();
        PsiTestUtil.addContentRoot(getModule(), file.getParent());
        FileEditorManager.getInstance(getProject()).openFile(file, true);

        // Start the bundled clangd without importing an Android project.
        var manager = LspClientManager.getInstance(getProject());
        var opened = new AtomicBoolean();
        manager.addListener(new LspClientManagerListener() {
            @Override
            public void fileOpened(LspClient client, VirtualFile openedFile) {
                if (file.equals(openedFile)) opened.set(true);
            }
        }, getTestRootDisposable(), false);
        var descriptor = new LspClientDescriptor(getProject(), "clangd", file.getParent()) {
            @Override
            public boolean isSupportedFile(VirtualFile candidate) {
                return file.equals(candidate);
            }

            @Override
            public GeneralCommandLine createCommandLine() {
                return new GeneralCommandLine(PathManager.getHomePath() + "/plugins/android-ndk/clang/bin/clangd",
                        "--enable-config=0", "--background-index=0", "--log=error");
            }
        };
        manager.ensureClientStarted(LspIntegrationProvider.class, descriptor);
        try {
            PlatformTestUtil.waitWithEventsDispatching("clangd did not open sample.cpp", opened::get, 30);
            var name = "NewObjectArray";
            var range = TextRange.from(source.lastIndexOf(name), name.length());
            var action = new GotoDeclarationAction();
            for (int offset : new int[]{range.getStartOffset() + 3, range.getEndOffset() - 1, range.getEndOffset()}) {
                var data = PlatformTestUtil.waitForFuture(ReadAction.nonBlocking(() -> action.getCtrlMouseData(editor, psi, offset))
                        .submit(AppExecutorUtil.getAppExecutorService()));
                if (offset == range.getEndOffset()) {
                    assertNull("The opening parenthesis must not be a link", data);
                } else {
                    assertNotNull(data);
                    assertTrue(data.isNavigatable());
                    assertEquals(List.of(range), data.getRanges());
                    var label = (HintUtil.HintLabel) HintUtil.createInformationLabel(data.getHintText());
                    var doc = (StyledDocument) label.getPane().getDocument();
                    var text = doc.getText(0, doc.getLength());
                    assertEquals("Declared in: sample.cpp\npublic:\nint Env::NewObjectArray(int length)",
                            text.replace("\u200b", "").trim());
                    var heading = doc.getCharacterElement(text.indexOf("Declared")).getAttributes();
                    var owner = doc.getCharacterElement(text.indexOf("Env")).getAttributes();
                    var method = doc.getCharacterElement(text.indexOf(name)).getAttributes();
                    assertTrue(doc.getFont(heading).isBold());
                    assertTrue(doc.getFont(method).isBold());
                    assertFalse("The declaring type should stand out from the method",
                            doc.getForeground(owner).equals(doc.getForeground(method)));
                }
            }
        } finally {
            manager.stopClients(LspIntegrationProvider.class);
        }
    }
}
