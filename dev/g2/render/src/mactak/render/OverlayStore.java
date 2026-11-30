package mactak.render;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

import com.atakmap.map.layer.feature.Adapters;
import com.atakmap.map.layer.feature.FeatureLayer3;
import com.atakmap.map.layer.feature.FeatureSetCursor;
import com.atakmap.map.layer.feature.PersistentDataSourceFeatureDataStore3;
import com.atakmap.map.layer.feature.control.DataSourceDataStoreControl;
import com.atakmap.map.layer.feature.ogr.OgrFeatureDataSource;

import mactak.headless.LayerStore;

/**
 * The file overlays' store (G4.1a): the engine half of 5.5's
 * {@code WktMapComponent}. One {@code PersistentDataSourceFeatureDataStore3}
 * at {@code Databases/spatial2.sqlite} under the app's ATAK directory, with
 * OGR metadata on, wrapped in one {@code FeatureLayer3} named "Spatial
 * Database", as {@code refreshPersistedComponents} opens them.
 *
 * <p>The app half (the content sources, the {@code overlays/} scan and the
 * refresh that drops missing files) is Swift
 * ({@code app/Sources/MacTAKComms/Spatial}); it reaches this class through
 * {@link mactak.engine.EngineBridge}. Adds and removes hold the store's
 * modify lock, as 5.5's {@code WktImporter} does, and run on a worker
 * thread, never the render thread: parsing a file can take seconds.
 */
public final class OverlayStore {

    private static final String TAG = "OverlayStore";
    /** 5.5's {@code SPATIAL_DB_DIR}. */
    static final String SPATIAL_DB = "Databases/spatial2.sqlite";
    /** 5.5's {@code SPATIAL_DB_FILE}, the pre-3.x store: deleted on open. */
    static final String OLD_SPATIAL_DB = "Databases/spatial.sqlite";
    /** 5.5's {@code FileSystemUtils.OVERLAYS_DIRECTORY}. */
    static final String OVERLAYS = "overlays";

    private final PersistentDataSourceFeatureDataStore3 store;
    private final FeatureLayer3 layer;

    /** Opens (or makes) the store under {@code atakDir}, as 5.5's refreshPersistedComponents does. */
    public OverlayStore(File atakDir) {
        LayerStore.registerProviders();
        final File overlays = new File(atakDir, OVERLAYS);
        if (!overlays.isDirectory() && !overlays.mkdirs())
            System.err.println(TAG + ": Failure to make directory " + overlays.getAbsolutePath());
        final File old = new File(atakDir, OLD_SPATIAL_DB);
        if (old.exists() && !old.delete())
            System.err.println(TAG + ": could not delete " + old);
        OgrFeatureDataSource.metadataEnabled = true;
        store = new PersistentDataSourceFeatureDataStore3(new File(atakDir, SPATIAL_DB));
        // 5.5 passes the store to the FeatureDataStore2 constructor, deprecated
        // since; the FeatureDataStore4 one takes it adapted, as LayerStore does
        layer = new FeatureLayer3("Spatial Database", Adapters.adapt(store));
    }

    /** The layer for the globe's vector overlays. */
    public FeatureLayer3 layer() { return layer; }

    /**
     * Parses a file into the store, or refreshes it when the store has it:
     * 5.5's {@code SpatialDbContentSource.processFile}, under the modify lock.
     *
     * @param hint the content source's provider ("ogr", "falconview", "MVT")
     * @return whether a provider took the file
     */
    public boolean add(File file, String hint) {
        try {
            store.acquireModifyLock(true);
            try {
                return store.contains(file) ? store.update(file) : store.add(file, hint);
            } finally {
                store.releaseModifyLock();
            }
        } catch (IOException | RuntimeException e) {
            System.err.println(TAG + ": Failed to parse " + file.getName() + ": " + e);
            return false;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return false;
        }
    }

    /** Drops a file's features: 5.5's {@code SpatialDbContentSource.deleteData}, under the modify lock. */
    public void remove(File file) {
        try {
            store.acquireModifyLock(true);
            try {
                store.remove(file);
            } finally {
                store.releaseModifyLock();
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    /**
     * Every file in the store and its first feature set's type ("kml",
     * "shp", "GPX" ... as the provider names it): path, type, path, type.
     */
    public String[] files() {
        final List<String> out = new ArrayList<>();
        try (DataSourceDataStoreControl.FileCursor c = store.queryFiles()) {
            while (c.moveToNext()) {
                final File f = c.getFile();
                out.add(f.getAbsolutePath());
                out.add(typeOf(f));
            }
        }
        return out.toArray(new String[0]);
    }

    private String typeOf(File file) {
        final FeatureSetCursor sets = store.queryFeatureSets(file);
        try {
            return sets.moveToNext() ? sets.get().getType() : "";
        } finally {
            sets.close();
        }
    }

    public void dispose() { store.dispose(); }
}
