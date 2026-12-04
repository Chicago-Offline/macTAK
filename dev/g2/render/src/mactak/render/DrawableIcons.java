package mactak.render;

import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;

import javax.imageio.ImageIO;

import com.atakmap.android.maps.graphics.GLBitmapLoader;
import com.atakmap.map.RenderContext;
import com.atakmap.map.opengl.GLRenderGlobals;

/**
 * 5.5's drawables as icons (G4.2c3): the style editor writes an icon as
 * {@code ATAKUtilities.getResourceUri}, "android.resource://" + the
 * package + "/" + an R.drawable id, and the engine reads it back through
 * {@code GLBitmapLoader.ResourceBitmapLoaderSpi} and the app's resources.
 *
 * <p>macTAK has no Android resources, so no R ids: it names a drawable by
 * its resource name instead, as {@link FeatureSetRoots#DRAWABLE} and the
 * Overlay Manager already do ("android.resource://com.atakmap.app.civ/sensor"),
 * and serves the bitmap drawables the editor offers from
 * {@code res/drawable/} on the classpath, copied from 5.5's res. This
 * loader stands in for the engine's for that scheme, whose
 * {@code Integer.parseInt} of the name would always fail.
 *
 * <p>A name with no PNG fails, as in 5.5: the Spot Map drawables are
 * selectors (XML), which {@code openRawResource} gives back as XML and the
 * decode refuses, so a Spot Map icon draws no bitmap. Their nine-patch
 * default images ({@code enter_location_spot_*_default.9.png}) are here for
 * the editor's picker only ({@link #bytes}).
 */
final class DrawableIcons {
    /** {@code getResourceUri}'s prefix, with 5.5's package. */
    static final String PREFIX = FeatureSetRoots.DRAWABLE;
    private static final String SCHEME = "android.resource";
    private static final String ROOT = "res/drawable/";
    private static final String NINE_PATCH = ".9.png";

    private DrawableIcons() { }

    /**
     * Registers the loader for "android.resource" once the surface's
     * bitmap loader exists (its constructor registers the engine's own only
     * while none is registered).
     */
    static void register(RenderContext surface) {
        GLRenderGlobals.get(surface).getBitmapLoader();
        GLBitmapLoader.registerBitmapLoader(SCHEME, new Loader(), GLBitmapLoader.QueueType.ICON);
    }

    /** The drawable's name in a {@link #PREFIX} URI, or null for another URI. */
    static String name(String uri) {
        if (uri == null || !uri.startsWith(PREFIX)) return null;
        final String name = uri.substring(PREFIX.length());
        return name.isEmpty() || name.contains("/") ? null : name;
    }

    /**
     * A drawable's PNG bytes for the app: {@code name}.png, or a nine-patch
     * {@code name}.9.png without its one-pixel guide border; null with
     * neither.
     */
    static byte[] bytes(String name) {
        if (name == null || name.contains("/")) return null;
        final byte[] png = read(ROOT + name + ".png");
        if (png != null) return png;
        final byte[] nine = read(ROOT + name + NINE_PATCH);
        return nine == null ? null : withoutGuides(nine);
    }

    private static byte[] read(String path) {
        try (InputStream in = DrawableIcons.class.getClassLoader().getResourceAsStream(path)) {
            return in == null ? null : in.readAllBytes();
        } catch (IOException e) {
            return null;
        }
    }

    private static byte[] withoutGuides(byte[] nine) {
        try {
            final BufferedImage img = ImageIO.read(new ByteArrayInputStream(nine));
            if (img == null || img.getWidth() < 3 || img.getHeight() < 3) return null;
            final ByteArrayOutputStream out = new ByteArrayOutputStream();
            ImageIO.write(img.getSubimage(1, 1, img.getWidth() - 2, img.getHeight() - 2), "png", out);
            return out.toByteArray();
        } catch (IOException e) {
            return null;
        }
    }

    /** The map's loader: a bitmap drawable's PNG, as the engine decodes a resource. */
    private static final class Loader extends GLBitmapLoader.AbstractInputStreamLoaderSpi {
        Loader() { super(-1); }

        @Override
        protected InputStream openStream(String uri) throws Exception {
            final String name = name(uri);
            final byte[] png = name == null ? null : read(ROOT + name + ".png");
            if (png == null) throw new FileNotFoundException("no drawable bitmap: " + uri);
            return new ByteArrayInputStream(png);
        }
    }
}
