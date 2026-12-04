package mactak.render;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;

import com.atakmap.android.maps.graphics.GLBitmapLoader;
import com.atakmap.database.CursorIface;
import com.atakmap.database.DatabaseIface;
import com.atakmap.database.Databases;
import com.atakmap.database.StatementIface;
import com.atakmap.map.RenderContext;
import com.atakmap.map.opengl.GLRenderGlobals;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Future;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/**
 * Icons 5.5 loads over the web, for the Overlay Manager's rows (G4.2c1), as
 * {@code ATAKUtilities.setIcon}'s http/https case loads them: through the
 * map's bitmap loader ({@code bitmapLoaderLoadIcon}, whose
 * {@code UrlBitmapLoaderSpi} looks in the URL icon cache first, resolves the
 * host, and fetches with "User-Agent: TAK", a 500 ms connect and 5 s read
 * timeout), on three threads, each URI tried once a session: loading, then
 * loaded or failed for good ({@code _remoteIconLoadStatus}).
 *
 * <p>The URL icon cache is 5.5's too ({@code GLMapComponent.initializeIconCacheDB}):
 * {@code Databases/iconcache.sqlite} under the ATAK directory, seeded from
 * the APK's {@code dbs/iconcache.sqlite} (Google Earth's 100 KML icons,
 * there offline). The map's own icons go through the same loader.
 *
 * <p>As 5.5, only the status is kept: a loaded icon is loaded again through
 * the loader each time a row asks (its cache answers, for an icon under 128
 * pixels).
 */
public final class RemoteIcons {
    /** {@code GLMapComponent.initializeIconCacheDB}'s file, under the ATAK directory. */
    public static final String CACHE_DB = "Databases/iconcache.sqlite";
    /** {@code IconCacheSeeder}'s asset. */
    static final String SEED = "dbs/iconcache.sqlite";
    private static final String TAG = "RemoteIcons";
    private static final byte[] LOADING = new byte[0];

    /** {@code _remoteIconExecutor}. */
    private static final ExecutorService executor = executor();
    /** {@code ICON_LOADED}, {@code ICON_LOADING}, and the status a failed load leaves. */
    private static final int LOADED = 1, LOADING_STATUS = 0, FAILED = -1;
    /** {@code _remoteIconLoadStatus}: each URI asked for, by its status. */
    private static final Map<String, Integer> status = new ConcurrentHashMap<>();

    private RemoteIcons() { }

    private static ExecutorService executor() {
        final ThreadPoolExecutor e = new ThreadPoolExecutor(3, 3, 1000, TimeUnit.MILLISECONDS,
                new LinkedBlockingQueue<>(), r -> {
                    final Thread t = new Thread(r, "mactak-remote-icons");
                    t.setDaemon(true);
                    return t;
                });
        e.allowCoreThreadTimeOut(true);
        return e;
    }

    /** Whether 5.5 loads {@code uri} over the web: an http or https URI. */
    public static boolean isRemote(String uri) {
        return uri != null && (uri.startsWith("http://") || uri.startsWith("https://"));
    }

    /** GLMapComponent.initializeIconCacheDB: the URL icon cache under {@code atakDir}, seeded once. */
    public static void useCache(File atakDir) {
        final File db = new File(atakDir, CACHE_DB);
        if (!db.getParentFile().isDirectory() && !db.getParentFile().mkdirs())
            System.err.println(TAG + ": can't make " + db.getParentFile());
        GLBitmapLoader.setIconCacheDb(db, RemoteIcons::seed);
    }

    /**
     * The icon at {@code uri} as PNG bytes, as setIcon's http case sets it on
     * a row: the first ask starts loading it in the background and gives an
     * empty array; once loaded, each ask loads it again through the loader
     * (blocking) and gives its bytes, or null when that fails; null while it
     * loads, after it failed, or when it isn't an http/https URI.
     */
    public static byte[] icon(RenderContext ctx, String uri) {
        if (!isRemote(uri) || ctx == null) return null;
        final Integer known = status.putIfAbsent(uri, LOADING_STATUS);
        if (known == null) {
            executor.execute(() -> status.put(uri, load(ctx, uri) != null ? LOADED : FAILED));
            return LOADING;
        }
        return known == LOADED ? load(ctx, uri) : null;
    }

    /** bitmapLoaderLoadIcon: the map's bitmap loader's bitmap for {@code uri}, as PNG; null for none. Blocks. */
    public static byte[] load(RenderContext ctx, String uri) {
        final Future<Bitmap> future = GLRenderGlobals.get(ctx).getBitmapLoader()
                .loadBitmap(uri, new BitmapFactory.Options());
        if (future == null) return null;
        final Bitmap bitmap;
        try {
            bitmap = future.get();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return null;
        } catch (java.util.concurrent.ExecutionException e) {
            return null;
        }
        if (bitmap == null) return null;
        final ByteArrayOutputStream png = new ByteArrayOutputStream();
        return bitmap.compress(Bitmap.CompressFormat.PNG, 100, png) ? png.toByteArray() : null;
    }

    /** IconCacheSeeder.seed: the asset's rows into the new cache. */
    private static void seed(DatabaseIface db) {
        File dir = null;
        try {
            dir = Files.createTempDirectory("iconcache").toFile();
            final File seed = new File(dir, "iconcache.sqlite");
            try (InputStream in = ClasspathAssets.CONTEXT.getAssets().open(SEED)) {
                Files.copy(in, seed.toPath(), StandardCopyOption.REPLACE_EXISTING);
            }
            final DatabaseIface assets = Databases.openDatabase(seed.getAbsolutePath(), true);
            try {
                copyRows(assets, db);
            } finally {
                assets.close();
            }
        } catch (IOException | RuntimeException e) {
            System.err.println(TAG + ": failed to seed the iconcache DB: " + e);
        } finally {
            if (dir != null) {
                new File(dir, "iconcache.sqlite").delete();
                dir.delete();
            }
        }
    }

    private static void copyRows(DatabaseIface from, DatabaseIface to) {
        to.beginTransaction();
        try (CursorIface cursor = from.query("SELECT url, bitmap FROM cache;", null)) {
            while (cursor.moveToNext()) {
                final StatementIface insert = to.compileStatement("INSERT INTO cache (url, bitmap) VALUES (?,?);");
                try {
                    insert.bind(1, cursor.getString(0));
                    insert.bind(2, cursor.getBlob(1));
                    insert.execute();
                } finally {
                    insert.close();
                }
            }
            to.setTransactionSuccessful();
        } catch (RuntimeException e) {
            System.err.println(TAG + ": error during initial population: " + e.getMessage());
        } finally {
            to.endTransaction();
        }
    }
}
