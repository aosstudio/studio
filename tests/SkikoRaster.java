import org.jetbrains.skia.Bitmap;
import org.jetbrains.skia.Surface;

class SkikoRaster {
    public static void main(String[] args) {
        int color = 0xff2468aa;
        try (Surface surface = Surface.Companion.makeRasterN32Premul(32, 32);
                Bitmap bitmap = new Bitmap()) {
            surface.getCanvas().clear(color);
            if (!bitmap.allocN32Pixels(32, 32, false)
                    || !surface.readPixels(bitmap, 0, 0)
                    || bitmap.getColor(16, 16) != color) {
                throw new AssertionError("Skiko raster pixel comparison failed");
            }
        }
        System.out.println("Skiko native raster pixel matched");
    }
}
