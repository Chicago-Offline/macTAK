package mactak.render;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

import com.atakmap.map.layer.feature.Adapters;
import com.atakmap.map.layer.feature.DataStoreException;
import com.atakmap.map.layer.feature.Feature;
import com.atakmap.map.layer.feature.FeatureCursor;
import com.atakmap.map.layer.feature.FeatureDataStore2;
import com.atakmap.map.layer.feature.FeatureLayer3;
import com.atakmap.map.layer.feature.FeatureSet;
import com.atakmap.map.layer.feature.FeatureSetCursor;
import com.atakmap.map.layer.feature.PersistentDataSourceFeatureDataStore3;
import com.atakmap.map.layer.feature.control.DataSourceDataStoreControl;
import com.atakmap.map.layer.feature.geometry.Envelope;
import com.atakmap.map.layer.feature.geometry.GeometryFactory;
import com.atakmap.map.layer.feature.ogr.OgrFeatureDataSource;

import mactak.headless.LayerStore;
import mactak.headless.ZippedFeatureDataSource;

/**
 * The file overlays' store (G4.1a): the engine half of 5.5's
 * {@code WktMapComponent}. One {@code PersistentDataSourceFeatureDataStore3}
 * at {@code Databases/spatial2.sqlite} under the app's ATAK directory, with
 * OGR metadata on, wrapped in one {@code FeatureLayer3} named "Spatial
 * Database", as {@code refreshPersistedComponents} opens them.
 *
 * <p>The app half (the content sources, the {@code overlays/} scan, the
 * importers and the Overlay Manager's File Overlays) is Swift
 * ({@code app/Sources/MacTAKComms/Spatial}); it reaches this class through
 * {@link mactak.engine.EngineBridge}. Adds, imports and removes hold the
 * store's modify lock, as 5.5's {@code WktImporter} does, and run on a
 * worker thread, never the render thread: parsing a file can take seconds.
 *
 * <p>G4.1c adds what the File Overlays rows read and do: each file's root
 * folders as 5.5's {@code FeatureDataStoreHierarchyListItem} builds them
 * from the feature sets' names, their visibility and counts, and the
 * file's bounds ({@code SpatialDbContentResolver.addHandler}).
 */
public final class OverlayStore {

    private static final String TAG = "OverlayStore";
    /** 5.5's {@code SPATIAL_DB_DIR}. */
    static final String SPATIAL_DB = "Databases/spatial2.sqlite";
    /** 5.5's {@code SPATIAL_DB_FILE}, the pre-3.x store: deleted on open. */
    static final String OLD_SPATIAL_DB = "Databases/spatial.sqlite";
    /** 5.5's {@code FileSystemUtils.OVERLAYS_DIRECTORY}. */
    static final String OVERLAYS = "overlays";
    /** The fields of one {@link #roots} row. */
    public static final int ROOT_FIELDS = 8;

    private final PersistentDataSourceFeatureDataStore3 store;
    private final FeatureLayer3 layer;

    /** Opens (or makes) the store under {@code atakDir}, as 5.5's refreshPersistedComponents does. */
    public OverlayStore(File atakDir) {
        LayerStore.registerProviders();
        // initComponents registers the zipped providers before the store opens
        ZippedFeatureDataSource.register();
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
                return processFile(file, hint);
            } finally {
                store.releaseModifyLock();
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return false;
        }
    }

    /**
     * An imported file: 5.5's {@code SpatialDbContentSource.importData}, under
     * the modify lock. A file the store has is dropped first, and keeps its
     * visibility: hidden before, hidden after. The new features are hidden
     * when {@code hide} is set (the import's HIDE_FILE) too.
     *
     * @return whether a provider took the file
     */
    public boolean importFile(File file, String hint, boolean hide) {
        try {
            store.acquireModifyLock(true);
            try {
                if (store.contains(file)) {
                    hide = !anyVisible(file);
                    store.remove(file);
                }
                final boolean ok = processFile(file, hint);
                if (ok && hide) setFeatureSetsVisible(featureSetIds(file, null), false);
                return ok;
            } finally {
                store.releaseModifyLock();
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return false;
        }
    }

    private boolean processFile(File file, String hint) {
        try {
            return store.contains(file) ? store.update(file) : store.add(file, hint);
        } catch (IOException | RuntimeException e) {
            System.err.println(TAG + ": Failed to parse " + file.getName() + ": " + e);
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
     * Shows or hides one root folder of a file, or the whole file when
     * {@code root} is null: 5.5's {@code FeatureSetHierarchyListItem} and
     * {@code FeatureDbContentHandler.setVisible}.
     */
    public void setVisible(File file, String root, boolean visible) {
        setFeatureSetsVisible(featureSetIds(file, root), visible);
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

    /**
     * The File Overlays rows: one per root folder of each file, as 5.5's
     * {@code rescanRoots} groups a file's feature sets by the first folder
     * of their names. {@link #ROOT_FIELDS} fields a row: the file's path,
     * the feature sets' type, the folder, "1" when any of its features is
     * shown (else "0"), its child count and its descendant count (as
     * {@code FeatureSetHierarchyListItem} counts them), the file's bounds
     * "minX,minY,maxX,maxY" ("" with no geometry), and "1" when a feature of
     * it meets the box west, south, east, north (the Overlay Manager's
     * field-of-view filter, {@code FeatureDataStoreHierarchyListItem.isEmpty}
     * over {@code buildQueryParams2}), else "0". A NaN box meets everything.
     */
    public String[] roots() { return roots(Double.NaN, Double.NaN, Double.NaN, Double.NaN); }

    /** {@link #roots()}, its last field tested against the box west, south, east, north. */
    public String[] roots(double west, double south, double east, double north) {
        final Envelope view = Double.isNaN(west) ? null : new Envelope(west, south, 0d, east, north, 0d);
        final List<String> out = new ArrayList<>();
        final List<File> files = new ArrayList<>();
        try (DataSourceDataStoreControl.FileCursor c = store.queryFiles()) {
            while (c.moveToNext()) files.add(c.getFile());
        }
        for (File f : files) {
            final String type = typeOf(f);
            final String bounds = bounds(f);
            for (Root r : roots(f).values()) {
                out.add(f.getAbsolutePath());
                out.add(type);
                out.add(r.folder);
                out.add(isVisible(r) ? "1" : "0");
                final int direct = r.fsid == FeatureDataStore2.FEATURESET_ID_NONE
                        ? 0 : countFeatures(Collections.singleton(r.fsid));
                final int below = countFeatures(r.childFsids);
                out.add(Integer.toString(r.children.size() + direct));
                out.add(Integer.toString(direct + below));
                out.add(bounds);
                out.add(view == null || meets(r.all(), view) ? "1" : "0");
            }
        }
        return out.toArray(new String[0]);
    }

    /** One of 5.5's {@code PathEntry}s: a folder, its own feature set, those below it. */
    private static final class Root {
        final String folder;
        long fsid = FeatureDataStore2.FEATURESET_ID_NONE;
        final Set<Long> childFsids = new HashSet<>();
        final Set<String> children = new HashSet<>();

        Root(String folder) { this.folder = folder; }

        Set<Long> all() {
            final Set<Long> ids = new HashSet<>(childFsids);
            if (fsid != FeatureDataStore2.FEATURESET_ID_NONE) ids.add(fsid);
            return ids;
        }
    }

    /**
     * A file's root folders, by name (case ignored, as PathEntry's TreeMap):
     * {@code FeatureDataStorePathUtils.processPath} to the first level.
     */
    private Map<String, Root> roots(File file) {
        final Map<String, Root> roots = new TreeMap<>(String::compareToIgnoreCase);
        final FeatureSetCursor sets = store.queryFeatureSets(file);
        try {
            while (sets.moveToNext()) {
                final FeatureSet fs = sets.get();
                final String path = fs.getName();
                final String folder = folder(path, 0);
                final Root root = roots.computeIfAbsent(folder, Root::new);
                if (depth(path) > 1) {
                    root.childFsids.add(fs.getId());
                    root.children.add(folder(path, 1));
                } else {
                    root.fsid = fs.getId();
                }
            }
        } finally {
            sets.close();
        }
        return roots;
    }

    /** {@code FeatureDataStorePathUtils.getPathDepth}. */
    static int depth(String path) {
        int depth = 1;
        for (int i = 0; i < path.length() - 1; i++)
            if (path.charAt(i) == '/' && (i == 0 || path.charAt(i - 1) != '\\'))
                depth++;
        return depth;
    }

    /** {@code FeatureDataStorePathUtils.getFolder}, for depths 0 and 1. */
    static String folder(String path, int depth) {
        if (depth == 0) {
            final int sep = path.indexOf('/');
            return sep > 0 ? path.substring(0, sep) : path;
        }
        int start = -1;
        do {
            start = path.indexOf('/', start + 1);
        } while (start > 0 && path.charAt(start - 1) == '\\');
        if (start < 0) return null;
        final int end = path.indexOf('/', start + 1);
        return end < 0 ? path.substring(start + 1) : path.substring(start + 1, end);
    }

    /** The feature sets of a file, or of one root folder of it. */
    private Set<Long> featureSetIds(File file, String root) {
        if (root == null) {
            final Set<Long> ids = new HashSet<>();
            for (Root r : roots(file).values()) ids.addAll(r.all());
            return ids;
        }
        final Root r = roots(file).get(root);
        return r == null ? Collections.emptySet() : r.all();
    }

    private void setFeatureSetsVisible(Set<Long> ids, boolean visible) {
        if (ids.isEmpty()) return;
        final FeatureDataStore2.FeatureSetQueryParameters params = new FeatureDataStore2.FeatureSetQueryParameters();
        params.ids = ids;
        try {
            store.setFeatureSetsVisible(params, visible);
        } catch (DataStoreException e) {
            System.err.println(TAG + ": could not change the visibility of " + ids + ": " + e);
        }
    }

    /** {@code FeatureDbContentHandler.isVisible}: any of the file's feature sets shown. */
    private boolean anyVisible(File file) {
        final FeatureDataStore2.FeatureSetQueryParameters params = new FeatureDataStore2.FeatureSetQueryParameters();
        params.ids = featureSetIds(file, null);
        if (params.ids.isEmpty()) return true;
        params.visibleOnly = true;
        params.limit = 1;
        try {
            return store.queryFeatureSetsCount(params) > 0;
        } catch (DataStoreException e) {
            return true;
        }
    }

    /**
     * {@code FeatureSetHierarchyListItem.isVisible}: a folder that is one
     * feature set, that set's flag; else any of its features shown.
     */
    private boolean isVisible(Root r) {
        try {
            if (r.fsid != FeatureDataStore2.FEATURESET_ID_NONE && r.childFsids.isEmpty()) {
                final FeatureDataStore2.FeatureSetQueryParameters params = new FeatureDataStore2.FeatureSetQueryParameters();
                params.ids = Collections.singleton(r.fsid);
                params.visibleOnly = true;
                return store.queryFeatureSetsCount(params) > 0;
            }
            final FeatureDataStore2.FeatureQueryParameters params = new FeatureDataStore2.FeatureQueryParameters();
            params.featureSetFilter = new FeatureDataStore2.FeatureSetQueryParameters();
            params.featureSetFilter.ids = r.all();
            params.visibleOnly = true;
            params.limit = 1;
            return !params.featureSetFilter.ids.isEmpty() && store.queryFeaturesCount(params) > 0;
        } catch (DataStoreException e) {
            return false;
        }
    }

    /** Whether a feature of the feature sets meets the box. */
    private boolean meets(Set<Long> fsids, Envelope view) {
        if (fsids.isEmpty()) return false;
        final FeatureDataStore2.FeatureQueryParameters params = new FeatureDataStore2.FeatureQueryParameters();
        params.featureSetFilter = new FeatureDataStore2.FeatureSetQueryParameters();
        params.featureSetFilter.ids = fsids;
        params.spatialFilter = GeometryFactory.fromEnvelope(view);
        params.ignoredFeatureProperties = FeatureDataStore2.PROPERTY_FEATURE_ATTRIBUTES;
        params.limit = 1;
        try {
            return store.queryFeaturesCount(params) > 0;
        } catch (DataStoreException e) {
            return false;
        }
    }

    private int countFeatures(Set<Long> fsids) {
        if (fsids.isEmpty()) return 0;
        final FeatureDataStore2.FeatureQueryParameters params = new FeatureDataStore2.FeatureQueryParameters();
        params.featureSetFilter = new FeatureDataStore2.FeatureSetQueryParameters();
        params.featureSetFilter.ids = fsids;
        try {
            return store.queryFeaturesCount(params);
        } catch (DataStoreException e) {
            return 0;
        }
    }

    /**
     * The file's bounds, as {@code SpatialDbContentResolver.addHandler}
     * builds them ({@code FeatureDataStoreUtils.addToEnvelope} over each
     * feature set): "minX,minY,maxX,maxY", or "" with no geometry.
     */
    private String bounds(File file) {
        final Envelope.Builder b = new Envelope.Builder();
        final Set<Long> ids = featureSetIds(file, null);
        if (ids.isEmpty()) return "";
        final FeatureDataStore2.FeatureQueryParameters params = new FeatureDataStore2.FeatureQueryParameters();
        params.featureSetFilter = new FeatureDataStore2.FeatureSetQueryParameters();
        params.featureSetFilter.ids = ids;
        boolean any = false;
        FeatureCursor c = null;
        try {
            c = store.queryFeatures(params);
            while (c.moveToNext()) {
                final Feature f = c.get();
                if (f == null || f.getGeometry() == null) continue;
                b.add(f.getGeometry().getEnvelope());
                any = true;
            }
        } catch (DataStoreException e) {
            System.err.println(TAG + ": no bounds for " + file.getName() + ": " + e);
        } finally {
            if (c != null) c.close();
        }
        if (!any) return "";
        final Envelope e = b.build();
        return e.minX + "," + e.minY + "," + e.maxX + "," + e.maxY;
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
