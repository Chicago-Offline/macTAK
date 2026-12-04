package mactak.render;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;

import com.atakmap.map.layer.feature.Adapters;
import com.atakmap.map.layer.feature.DataStoreException;
import com.atakmap.map.layer.feature.Feature;
import com.atakmap.map.layer.feature.FeatureCursor;
import com.atakmap.map.layer.feature.FeatureDataStore2;
import com.atakmap.map.layer.feature.FeatureLayer3;
import com.atakmap.map.layer.feature.FeatureSetCursor;
import com.atakmap.map.layer.feature.PersistentDataSourceFeatureDataStore3;
import com.atakmap.map.layer.feature.control.DataSourceDataStoreControl;
import com.atakmap.map.layer.feature.geometry.Envelope;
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
 *
 * <p>G4.2c opens the rows: a folder's folders and features, the content
 * sources' search, and a feature's eye and delete.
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
    public static final int ROOT_FIELDS = FeatureSetRoots.FIELDS;

    private final PersistentDataSourceFeatureDataStore3 store;
    private final FeatureSetRoots rows;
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
        rows = new FeatureSetRoots(store);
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
                    hide = !rows.anyVisible(featureSetIds(file));
                    store.remove(file);
                }
                final boolean ok = processFile(file, hint);
                if (ok && hide) rows.setVisible(featureSetIds(file), false);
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
     * Shows or hides one folder of a file, the folders {@code trail} names
     * from its root down, or the whole file when {@code trail} is null:
     * 5.5's {@code FeatureSetHierarchyListItem} and
     * {@code FeatureDbContentHandler.setVisible}.
     */
    public void setVisible(File file, String[] trail, boolean visible) {
        rows.setVisible(FeatureSetRoots.featureSetIds(roots(file), trail), visible);
    }

    /**
     * A folder's rows (G4.2c), {@link FeatureSetRoots#addChildren}: the
     * folders below the one {@code trail} names, then its features, by
     * distance from (lat, lon), or by name when lat is NaN. Empty when the
     * folder is gone.
     */
    public String[] children(File file, String[] trail, double lat, double lon) {
        final List<String> out = new ArrayList<>();
        final FeatureSetRoots.Root entry = FeatureSetRoots.find(roots(file), trail);
        if (entry != null) rows.addChildren(out, entry, lat, lon);
        return out.toArray(new String[0]);
    }

    /**
     * A content source's search (G4.2c): the features of its {@code type}
     * named like {@code terms}, in the box west, south, east, north (NaN: no
     * box); {@link FeatureSetRoots#addFound}.
     */
    public String[] find(String type, String terms, double west, double south, double east, double north) {
        final List<String> out = new ArrayList<>();
        rows.addFound(out, type, terms, FeatureSetRoots.box(west, south, east, north));
        return out.toArray(new String[0]);
    }

    /** A feature row's eye (G4.2c): {@code FeatureHierarchyListItem.setVisible}. */
    public void setFeatureVisible(long fid, boolean visible) { rows.setFeatureVisible(fid, visible); }

    /** A feature's details (G4.2c2, {@link FeatureSetRoots#addDetails}); empty when it is gone. */
    public String[] details(long fid) {
        final List<String> out = new ArrayList<>();
        rows.addDetails(out, fid);
        return out.toArray(new String[0]);
    }

    /** A feature row's delete (G4.2c): {@code FeatureHierarchyListItem.delete}. */
    public void deleteFeature(long fid) { rows.deleteFeature(fid); }

    /**
     * The style editor's requests (G4.2c3) from the app's description of
     * what it edits, merged as Multi-Select's are; null when a row is gone.
     * Each item is a kind and its fields:
     * <ul>
     * <li>"feature", fid: a feature ({@code setItem});</li>
     * <li>"row", file, n, n folders: a row's edit button ({@code setItems}
     * with the folder's feature set ids); null when the folder is gone;</li>
     * <li>"folder", file, n, n folders: a row checked in Multi-Select
     * ({@code getFeatureQueryParams}); skipped when the folder is gone;</li>
     * <li>"type", type: a content source's list checked in Multi-Select.</li>
     * </ul>
     */
    public List<FeatureEdits.Request> editRequests(String[] spec) {
        final List<FeatureEdits.Request> out = new ArrayList<>();
        int i = 0;
        while (i < spec.length) {
            final String kind = spec[i++];
            switch (kind) {
                case "feature":
                    out.add(FeatureEdits.feature(store, Long.parseLong(spec[i++])));
                    break;
                case "type":
                    out.add(FeatureEdits.selectedType(store, spec[i++]));
                    break;
                case "row":
                case "folder": {
                    final File file = new File(spec[i++]);
                    final int n = Integer.parseInt(spec[i++]);
                    final String[] trail = java.util.Arrays.copyOfRange(spec, i, i + n);
                    i += n;
                    final FeatureSetRoots.Root entry = FeatureSetRoots.find(roots(file), trail);
                    if (entry == null) {
                        if (kind.equals("row")) return null;
                        break;
                    }
                    out.add(kind.equals("row") ? FeatureEdits.rowEdit(store, entry)
                            : FeatureEdits.selectedFolder(store, entry, String.join("/", trail)));
                    break;
                }
                default:
                    throw new IllegalArgumentException("unknown edit request: " + kind);
            }
        }
        return FeatureEdits.merged(out);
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
     * of their names ({@link FeatureSetRoots#addRows}, {@link #ROOT_FIELDS}
     * fields a row), with the file's bounds "minX,minY,maxX,maxY" ("" with
     * no geometry). A NaN box meets everything.
     */
    public String[] roots() { return roots(Double.NaN, Double.NaN, Double.NaN, Double.NaN); }

    /** {@link #roots()}, its last field tested against the box west, south, east, north. */
    public String[] roots(double west, double south, double east, double north) {
        final Envelope view = FeatureSetRoots.box(west, south, east, north);
        final List<String> out = new ArrayList<>();
        final List<File> files = new ArrayList<>();
        try (DataSourceDataStoreControl.FileCursor c = store.queryFiles()) {
            while (c.moveToNext()) files.add(c.getFile());
        }
        for (File f : files)
            rows.addRows(out, f.getAbsolutePath(), typeOf(f), bounds(f), roots(f), view);
        return out.toArray(new String[0]);
    }

    private Map<String, FeatureSetRoots.Root> roots(File file) {
        return FeatureSetRoots.roots(store.queryFeatureSets(file));
    }

    /** Every feature set of a file. */
    private Set<Long> featureSetIds(File file) {
        return FeatureSetRoots.featureSetIds(roots(file), (String[]) null);
    }

    /**
     * The file's bounds, as {@code SpatialDbContentResolver.addHandler}
     * builds them ({@code FeatureDataStoreUtils.addToEnvelope} over each
     * feature set): "minX,minY,maxX,maxY", or "" with no geometry.
     */
    private String bounds(File file) {
        final Envelope.Builder b = new Envelope.Builder();
        final Set<Long> ids = featureSetIds(file);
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
