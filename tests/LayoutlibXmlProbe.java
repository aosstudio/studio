import com.android.ide.common.rendering.api.SessionParams;
import com.android.layoutlib.bridge.intensive.BridgeClient;
import com.android.layoutlib.bridge.intensive.RenderResult;
import com.android.layoutlib.bridge.intensive.setup.ConfigGenerator;
import com.android.layoutlib.bridge.intensive.setup.LayoutPullParser;
import com.android.tools.idea.validator.LayoutValidator;
import com.android.tools.idea.validator.ValidatorHierarchy;
import com.android.tools.idea.validator.ValidatorUtil;
import java.awt.image.BufferedImage;
import java.nio.file.Path;
import javax.imageio.ImageIO;

public final class LayoutlibXmlProbe extends BridgeClient {
    private static final Path APP = Path.of(System.getProperty("probe.project"));

    private LayoutlibXmlProbe() {
        super("AppTheme");
        setPackageName("org.aosstudio.preview");
    }

    @Override
    public String getAppTestDir() {
        return APP.toString();
    }

    @Override
    protected String getAppTestRes() {
        return APP.resolve("app.apk").toString();
    }

    @Override
    protected String getAppResources() {
        return "res";
    }

    @Override
    protected String getAppGoldenDir() {
        return APP.toString();
    }

    @Override
    protected String getAppTestAsset() {
        return getAppTestRes();
    }

    @Override
    protected String getAppClassesLocation() {
        return APP.resolve("classes").toString();
    }

    @Override
    protected LayoutPullParser createParserFromPath(String layoutPath) {
        return LayoutPullParser.createFromString("""
                <FrameLayout xmlns:android="http://schemas.android.com/apk/res/android"
                    android:layout_width="match_parent"
                    android:layout_height="match_parent"
                    android:clickable="true"
                    android:background="@color/preview_background"/>
                """);
    }

    public static void main(String[] args) throws Exception {
        beforeClass();
        var probe = new LayoutlibXmlProbe();
        probe.beforeTestCase();
        try {
            SessionParams params = probe.createSessionParams("preview.xml", ConfigGenerator.NEXUS_5);
            params.setForceNoDecor();
            params.setLayoutValidationChecker(() -> true);
            RenderResult render = probe.render(sBridge, params, -1L, session -> {
                if (!(session.getValidationData() instanceof ValidatorHierarchy hierarchy)) {
                    throw new AssertionError("Layoutlib returned no accessibility validation data");
                }
                if (!hierarchy.isHierarchyBuilt()) {
                    throw new AssertionError("Layoutlib could not build the accessibility hierarchy: " + hierarchy.mErrorMessage);
                }
                var issues = LayoutValidator.validate(hierarchy).getIssues();
                var errors = ValidatorUtil.filterInternalErrors(issues);
                if (!errors.isEmpty()) {
                    throw new AssertionError("Layoutlib accessibility checks failed: " + errors);
                }
                if (issues.stream().noneMatch(issue -> issue.mSourceClass.equals("SpeakableTextPresentCheck"))) {
                    throw new AssertionError("ATF did not report the unlabeled clickable view");
                }
            });
            if (!render.getResult().isSuccess()) {
                throw new AssertionError(render.getResult().getErrorMessage(), render.getResult().getException());
            }
            BufferedImage image = render.getImage();
            if (image == null || image.getRGB(image.getWidth() / 2, image.getHeight() / 2) != 0xff2468ab) {
                throw new AssertionError("The rendered Android XML did not produce its declared background");
            }
            ImageIO.write(image, "png", APP.resolve("preview.png").toFile());
            System.out.printf("Rendered Android XML at %dx%d and detected the unlabeled clickable view.%n",
                    image.getWidth(), image.getHeight());
        } finally {
            sBridge.dispose();
            tearDown();
        }
    }
}
