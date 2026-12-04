package mactak.render;

import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.LinkedBlockingDeque;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

import com.atakmap.content.CatalogCurrency;
import com.atakmap.content.CatalogCurrencyRegistry;
import com.atakmap.content.CatalogDatabase;
import com.atakmap.coremap.filesystem.FileSystemUtils;
import com.atakmap.coremap.io.DatabaseInformation;
import com.atakmap.coremap.io.IOProvider;
import com.atakmap.coremap.io.IOProviderFactory;
import com.atakmap.database.DatabaseIface;
import com.atakmap.database.StatementIface;
import com.atakmap.map.gpkg.GeoPackage;
import com.atakmap.map.layer.Layer;
import com.atakmap.map.layer.MultiLayer;
import com.atakmap.map.layer.feature.FeatureDataStore2;
import com.atakmap.map.layer.feature.FeatureLayer3;
import com.atakmap.map.layer.feature.geometry.Envelope;
import com.atakmap.map.layer.feature.gpkg.GeoPackageFeatureDataStore2;

/**
 * GeoPackage feature layers (G4.2b): the engine half of 5.5's
 * {@code GeoPackageImporter}, which {@code GeopackageMapComponent} makes at
 * start-up. Unlike the other vector formats, a GeoPackage isn't parsed into
 * the file overlays' store ({@link OverlayStore}): each file is opened as
 * its own {@code GeoPackageFeatureDataStore2} in a {@code FeatureLayer3}
 * named after the file, under one {@code MultiLayer} named "Geopackage".
 * The files imported are kept in a catalog, {@code
 * Databases/GeoPackageImports.sqlite} under the ATAK directory, with each
 * file's size and last-modified time (the importer's currency).
 *
 * <p>As 5.5:
 * <ul>
 * <li>at start-up, {@link #loadImports} reopens each catalogued file on a
 *     pool of up to five threads, and drops a file that is gone or won't
 *     open from the catalog; then {@link #loadOverlays} opens each
 *     GeoPackage in {@code overlays/}, without cataloguing it;</li>
 * <li>{@link #importData}: a file not in the catalog is opened and
 *     catalogued; one whose size or time changed is opened again; one that
 *     hasn't is ignored ({@link #IGNORE});</li>
 * <li>{@link #deleteData} drops the layer, the catalog row and the content
 *     handler. Layers are found by name, so two files with one name share
 *     a slot;</li>
 * <li>each opened file gets a content handler
 *     ({@code GeoPackageContentResolver.addHandler}): its bounds are the
 *     {@code gpkg_contents} rows' extents, in each table's own coordinates.</li>
 * </ul>
 *
 * <p>The app (Swift) reaches it through {@link mactak.engine.EngineBridge};
 * the calls are made on the overlay worker, never the render thread.
 */
public final class GeoPackages {

    private static final String TAG = "GeoPackageImporter";
    /** 5.5's {@code openImportDatabase} file. */
    static final String IMPORT_DB = "Databases/GeoPackageImports.sqlite";
    /** {@code GeopackageMapComponent}'s layer name. */
    public static final String PARENT_NAME = "Geopackage";
    /** {@code CommsMapComponent.ImportResult}s {@link #importData} gives. */
    public static final String SUCCESS = "SUCCESS", IGNORE = "IGNORE", FAILURE = "FAILURE";
    /** The type {@code GeoPackageFeatureDataStore2} gives every feature set. */
    static final String TYPE = "gpkg";

    private final CatalogCurrency currency = new Currency();
    private final ImportDatabase importDB;
    private final MultiLayer parentLayer = new MultiLayer(PARENT_NAME);
    /** GeoPackageContentResolver's handlers, by file path. */
    private final Map<String, Handler> handlers = new HashMap<>();
    private ExecutorService importPool;
    private boolean isDisposed;

    /** A content handler: the file's store, and its bounds (null without any). */
    private static final class Handler {
        final GeoPackageFeatureDataStore2 store;
        final Envelope bounds;

        Handler(GeoPackageFeatureDataStore2 store, Envelope bounds) {
            this.store = store;
            this.bounds = bounds;
        }
    }

    public GeoPackages(File atakDir) {
        importDB = new ImportDatabase(openImportDatabase(new File(atakDir, IMPORT_DB)), currency);
        // getParentLayer's listener: a layer that leaves disposes its store
        parentLayer.addOnLayersChangedListener(new MultiLayer.OnLayersChangedListener() {
            @Override
            public void onLayerAdded(MultiLayer parent, Layer layer) { }

            @Override
            public void onLayerPositionChanged(MultiLayer parent, Layer layer, int oldPosition, int newPosition) { }

            @Override
            public void onLayerRemoved(MultiLayer parent, Layer layer) {
                if (layer instanceof FeatureLayer3) ((FeatureLayer3) layer).getDataStore().dispose();
            }
        });
    }

    /** The layer for the globe's vector overlays. */
    public Layer layer() { return parentLayer; }

    /** loadImports: reopen the catalogued files, on a pool of up to five threads. */
    public void loadImports() {
        final Collection<String> importPaths = importDB.queryFiles();
        final ThreadPoolExecutor pool = new ThreadPoolExecutor(0, 5, 0, TimeUnit.MILLISECONDS,
                new LinkedBlockingDeque<>());
        synchronized (this) {
            importPool = pool;
        }
        for (String importPath : importPaths) {
            if (isDisposed) break;
            final File importFile = new File(FileSystemUtils.sanitizeWithSpacesAndSlashes(importPath));
            pool.execute(() -> {
                synchronized (GeoPackages.this) {
                    if (isDisposed) return;
                    if (IOProviderFactory.exists(importFile) && importFile(importFile)) {
                        importDB.updateCurrency(importFile);
                    } else {
                        System.err.println(TAG + ": Failed to import " + importFile.getName());
                        importDB.deleteCatalog(importFile);
                    }
                }
            });
        }
        pool.shutdown();
    }

    /** Waits for {@link #loadImports}' pool to finish; false on a timeout. */
    public boolean awaitImports(long millis) throws InterruptedException {
        final ExecutorService pool;
        synchronized (this) {
            pool = importPool;
        }
        return pool == null || pool.awaitTermination(millis, TimeUnit.MILLISECONDS);
    }

    /** loadOverlays: open each GeoPackage in {@code overlayDir}, uncatalogued. */
    public void loadOverlays(File overlayDir) {
        if (!IOProviderFactory.exists(overlayDir)) {
            System.out.println(TAG + ": The " + overlayDir.getName() + " directory is not present");
            return;
        }
        final File[] overlayFiles = IOProviderFactory.listFiles(overlayDir);
        if (overlayFiles == null) return;
        for (File file : overlayFiles) {
            if (matches(file)) importFile(file);
        }
    }

    /**
     * The kernel GeoPackageImportResolver's match: the name ends in "gpkg"
     * (no dot, in any case) and it is a GeoPackage.
     */
    static boolean matches(File file) {
        return file.getName().toLowerCase(java.util.Locale.ROOT).endsWith("gpkg") && GeoPackage.isGeoPackage(file);
    }

    /**
     * importData for a file: one {@link #SUCCESS}, {@link #IGNORE} or
     * {@link #FAILURE}. With {@code hide}, the file's handler hides it
     * afterwards (HIDE_FILE), whatever the result.
     */
    public synchronized String importData(File file, boolean hide) {
        if (isDisposed) return FAILURE;
        String result = FAILURE;
        CatalogDatabase.CatalogCursor cursor = null;
        try {
            cursor = importDB.queryCatalog(file);
            if (!cursor.moveToNext()) {
                if (importFile(file)) {
                    importDB.addCatalogEntry(file, currency);
                    result = SUCCESS;
                }
            } else if (!currency.isValidApp(file, cursor.getAppVersion(), cursor.getAppData())) {
                // File has been updated since import, reimport it.
                removeLayer(file.getName());
                if (importFile(file)) {
                    importDB.updateCurrency(file);
                    result = SUCCESS;
                } else {
                    importDB.deleteCatalog(file);
                    removeLayer(file.getName());
                    handlers.remove(file.getAbsolutePath());
                }
            } else { // File is already imported.
                result = IGNORE;
            }
        } finally {
            if (cursor != null) cursor.close();
        }
        if (hide) {
            final Handler h = handlers.get(file.getAbsolutePath());
            if (h != null) setVisible(h.store, null, false);
        }
        return result;
    }

    /** deleteData: the file's layer, catalog row and handler go. */
    public synchronized boolean deleteData(File file) {
        if (isDisposed) return false;
        removeLayer(file.getName());
        importDB.deleteCatalog(file);
        handlers.remove(file.getAbsolutePath());
        return true;
    }

    /**
     * Shows or hides one folder of a file's layer, the folders
     * {@code trail} names from its root down, or the whole file when
     * {@code trail} is null (the File Overlays eye;
     * {@code FeatureDbContentHandler.setVisible} for the whole file).
     */
    public synchronized void setVisible(File file, String[] trail, boolean visible) {
        final GeoPackageFeatureDataStore2 store = storeOf(file);
        if (store != null) setVisible(store, trail, visible);
    }

    private static void setVisible(FeatureDataStore2 store, String[] trail, boolean visible) {
        final FeatureSetRoots rows = new FeatureSetRoots(store);
        rows.setVisible(FeatureSetRoots.featureSetIds(roots(store), trail), visible);
    }

    /**
     * A folder's rows (G4.2c), as {@link OverlayStore#children}: the folders
     * below the one {@code trail} names in the file's layer, then its
     * features. Empty when the file or the folder is gone.
     */
    public synchronized String[] children(File file, String[] trail, double lat, double lon) {
        final List<String> out = new ArrayList<>();
        final GeoPackageFeatureDataStore2 store = storeOf(file);
        if (store == null) return new String[0];
        final FeatureSetRoots.Root entry = FeatureSetRoots.find(roots(store), trail);
        if (entry != null) new FeatureSetRoots(store).addChildren(out, entry, lat, lon);
        return out.toArray(new String[0]);
    }

    /**
     * A feature's details (G4.2c2, {@link FeatureSetRoots#addDetails}); empty
     * when the file or the feature is gone.
     */
    public synchronized String[] details(File file, long fid) {
        final List<String> out = new ArrayList<>();
        final GeoPackageFeatureDataStore2 store = storeOf(file);
        if (store != null) new FeatureSetRoots(store).addDetails(out, fid);
        return out.toArray(new String[0]);
    }

    /** Each GeoPackage's layer, by its file's path, in the layer's order (G4.2c2: the hit test). */
    public List<Map.Entry<String, Layer>> featureLayers() {   // unlocked: the GL thread asks
        final List<Map.Entry<String, Layer>> out = new ArrayList<>();
        for (Layer layer : parentLayer.getLayers()) {
            if (!(layer instanceof FeatureLayer3)) continue;
            final FeatureDataStore2 store = ((FeatureLayer3) layer).getDataStore();
            if (!(store instanceof GeoPackageFeatureDataStore2)) continue;
            out.add(new java.util.AbstractMap.SimpleImmutableEntry<>(
                    ((GeoPackageFeatureDataStore2) store).getGeoPackage().getFile().getAbsolutePath(), layer));
        }
        return out;
    }

    /**
     * A GeoPackage list's search (G4.2c): its features named like
     * {@code terms}, with no type filter (GeoPackageMapOverlay's list has
     * none), in the box (NaN: no box).
     */
    public synchronized String[] find(File file, String terms, double west, double south, double east, double north) {
        final List<String> out = new ArrayList<>();
        final GeoPackageFeatureDataStore2 store = storeOf(file);
        if (store != null)
            new FeatureSetRoots(store).addFound(out, null, terms, FeatureSetRoots.box(west, south, east, north));
        return out.toArray(new String[0]);
    }

    /**
     * The "Geopackage" overlay's rows, one per root folder of each file's
     * layer in the layer's order, {@link FeatureSetRoots#FIELDS} fields each
     * ({@link FeatureSetRoots#addRows}), the type "gpkg", and no bounds: a
     * GeoPackage's {@code FeatureSetHierarchyListItem} can't find its file
     * (the store isn't a {@code DataSourceDataStoreControl}), so it has no
     * GoTo. The last field is tested against the box west, south, east,
     * north (NaN: no box).
     */
    public synchronized String[] roots(double west, double south, double east, double north) {
        final Envelope view = FeatureSetRoots.box(west, south, east, north);
        final List<String> out = new ArrayList<>();
        for (Layer layer : parentLayer.getLayers()) {
            if (!(layer instanceof FeatureLayer3)) continue;
            final FeatureDataStore2 store = ((FeatureLayer3) layer).getDataStore();
            if (!(store instanceof GeoPackageFeatureDataStore2)) continue;
            final File file = ((GeoPackageFeatureDataStore2) store).getGeoPackage().getFile();
            new FeatureSetRoots(store).addRows(out, file.getAbsolutePath(), TYPE, "", roots(store), view);
        }
        return out.toArray(new String[0]);
    }

    /**
     * The file's content handler's bounds, "minX,minY,maxX,maxY"; null when
     * the file has no handler or no bounds (no GoTo).
     */
    public synchronized String bounds(File file) {
        final Handler h = handlers.get(file.getAbsolutePath());
        if (h == null || h.bounds == null) return null;
        final Envelope e = h.bounds;
        return e.minX + "," + e.minY + "," + e.maxX + "," + e.maxY;
    }

    /** dispose: every layer and the catalog. */
    public synchronized void dispose() {
        isDisposed = true;
        for (Layer l : parentLayer.getLayers()) parentLayer.removeLayer(l);
        importDB.close();
        handlers.clear();
    }

    private static java.util.Map<String, FeatureSetRoots.Root> roots(FeatureDataStore2 store) {
        try {
            return FeatureSetRoots.roots(store.queryFeatureSets(new FeatureDataStore2.FeatureSetQueryParameters()));
        } catch (com.atakmap.map.layer.feature.DataStoreException e) {
            return new java.util.TreeMap<>();
        }
    }

    private GeoPackageFeatureDataStore2 storeOf(File file) {
        final Handler h = handlers.get(file.getAbsolutePath());
        return h == null ? null : h.store;
    }

    /** importFile: open the file's store and add its layer and handler; false when it won't open. */
    private boolean importFile(File packageFile) {
        try {
            final long s = System.nanoTime();
            final GeoPackageFeatureDataStore2 dataStore = new GeoPackageFeatureDataStore2(packageFile);
            System.out.println(TAG + ": Loaded Geopackage " + packageFile.getName() + " in "
                    + (System.nanoTime() - s) / 1_000_000 + "ms");
            parentLayer.addLayer(new FeatureLayer3(packageFile.getName(), dataStore));
            addHandler(dataStore);
            return true;
        } catch (Throwable t) {
            System.err.println(TAG + ": Failed to load GeoPackage file: " + packageFile + ": " + t);
            return false;
        }
    }

    /**
     * GeoPackageContentResolver.addHandler: bounds from the content rows
     * ("much faster than feature queries"), those with all four extents.
     */
    private void addHandler(GeoPackageFeatureDataStore2 ds) {
        final GeoPackage pkg = ds.getGeoPackage();
        if (pkg == null) return;
        final Envelope.Builder bounds = new Envelope.Builder();
        boolean any = false;
        for (GeoPackage.ContentsRow row : pkg.getPackageContents()) {
            if (row.min_x != null && row.min_y != null && row.max_x != null && row.max_y != null) {
                bounds.add(row.min_x, row.min_y);
                bounds.add(row.max_x, row.max_y);
                any = true;
            }
        }
        handlers.put(pkg.getFile().getAbsolutePath(), new Handler(ds, any ? bounds.build() : null));
    }

    /** removeLayer: the first layer of that name. */
    private void removeLayer(String packageName) {
        for (Layer layer : parentLayer.getLayers()) {
            if (layer.getName().equals(packageName)) {
                parentLayer.removeLayer(layer);
                break;
            }
        }
    }

    /** openImportDatabase: a file that won't open is deleted and made again. */
    private static DatabaseIface openImportDatabase(File f) {
        DatabaseIface db = IOProviderFactory.createDatabase(f, DatabaseInformation.OPTION_ENSURE_PARENT_DIRS);
        if (db == null && IOProviderFactory.exists(f)) {
            IOProviderFactory.delete(f, IOProvider.SECURE_DELETE);
            db = IOProviderFactory.createDatabase(f);
        }
        return db;
    }

    /** GeoPackageImporter.Currency: a file is current while its size and time are unchanged. */
    private static final class Currency implements CatalogCurrency {
        @Override
        public byte[] getAppData(File file) {
            return ByteBuffer.wrap(new byte[2 * Long.SIZE / 8])
                    .order(ByteOrder.BIG_ENDIAN)
                    .putLong(FileSystemUtils.getFileSize(file))
                    .putLong(FileSystemUtils.getLastModified(file))
                    .array();
        }

        @Override
        public int getAppVersion() { return 0; }

        @Override
        public String getName() { return "GeoPackageImporter.Currency"; }

        @Override
        public boolean isValidApp(File f, int appVersion, byte[] appData) {
            boolean valid = false;
            if (appVersion == getAppVersion()) {
                final ByteBuffer buffer = ByteBuffer.wrap(appData).order(ByteOrder.BIG_ENDIAN);
                valid = buffer.getLong() == FileSystemUtils.getFileSize(f)
                        && buffer.getLong() == FileSystemUtils.getLastModified(f);
            }
            return valid;
        }
    }

    /** GeoPackageImporter.GeoPackageImportDatabase. */
    private static final class ImportDatabase extends CatalogDatabase {
        private static final String UPDATE_CURRENCY_QUERY = "UPDATE " + TABLE_CATALOG
                + " SET " + COLUMN_CATALOG_APP_VERSION + " = ?, " + COLUMN_CATALOG_APP_DATA + " = ?"
                + " WHERE " + COLUMN_CATALOG_PATH + " = ?";

        private final CatalogCurrency currency;
        private final StatementIface updateCurrencyStmt;

        ImportDatabase(DatabaseIface database, CatalogCurrency currency) {
            super(database, new CatalogCurrencyRegistry());
            currencyRegistry.register(this.currency = currency);
            updateCurrencyStmt = this.database.compileStatement(UPDATE_CURRENCY_QUERY);
        }

        synchronized void updateCurrency(File file) {
            updateCurrencyStmt.bind(1, currency.getAppVersion());
            updateCurrencyStmt.bind(2, currency.getAppData(file));
            updateCurrencyStmt.bind(3, file.getAbsolutePath());
            updateCurrencyStmt.execute();
            updateCurrencyStmt.clearBindings();
        }

        @Override
        public synchronized void close() {
            updateCurrencyStmt.close();
            super.close();
        }
    }
}
