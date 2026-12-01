package mactak.render;

import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

import com.atakmap.map.layer.feature.DataStoreException;
import com.atakmap.map.layer.feature.FeatureDataStore2;
import com.atakmap.map.layer.feature.FeatureSet;
import com.atakmap.map.layer.feature.FeatureSetCursor;
import com.atakmap.map.layer.feature.geometry.Envelope;
import com.atakmap.map.layer.feature.geometry.GeometryFactory;

/**
 * The File Overlays rows of one feature store (G4.1c, G4.2b): 5.5's
 * {@code FeatureDataStoreHierarchyListItem.rescanRoots}, which groups feature
 * sets by the first folder of their names, and what its
 * {@code FeatureSetHierarchyListItem} rows read and do: their visibility,
 * counts and whether a feature meets the field of view.
 *
 * <p>The file overlays' store ({@link OverlayStore}) asks it about one
 * file's feature sets, a GeoPackage's store ({@link GeoPackages}) about all
 * of its own. The caller holds whatever lock its store wants.
 */
final class FeatureSetRoots {

    /** The fields of one {@link #addRows} row. */
    static final int FIELDS = 8;

    private final FeatureDataStore2 store;

    FeatureSetRoots(FeatureDataStore2 store) { this.store = store; }

    /** One of 5.5's {@code PathEntry}s: a folder, its own feature set, those below it. */
    static final class Root {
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
     * The root folders of {@code sets}, by name (case ignored, as PathEntry's
     * TreeMap): {@code FeatureDataStorePathUtils.processPath} to the first
     * level. Closes the cursor.
     */
    static Map<String, Root> roots(FeatureSetCursor sets) {
        final Map<String, Root> roots = new TreeMap<>(String::compareToIgnoreCase);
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

    /** The feature sets of every root, or of the one named {@code root} (none when it isn't there). */
    static Set<Long> featureSetIds(Map<String, Root> roots, String root) {
        if (root == null) {
            final Set<Long> ids = new HashSet<>();
            for (Root r : roots.values()) ids.addAll(r.all());
            return ids;
        }
        final Root r = roots.get(root);
        return r == null ? Collections.emptySet() : r.all();
    }

    /** The field-of-view box west, south, east, north; null for a NaN box, which meets everything. */
    static Envelope box(double west, double south, double east, double north) {
        return Double.isNaN(west) ? null : new Envelope(west, south, 0d, east, north, 0d);
    }

    /**
     * Appends a row per root to {@code out}, {@link #FIELDS} fields each: the
     * file's path, the feature sets' type, the folder, "1" when any of its
     * features is shown (else "0"), its child count and its descendant count
     * (as {@code FeatureSetHierarchyListItem} counts them), {@code bounds},
     * and "1" when a feature of it meets {@code view} or there is no view
     * (the Overlay Manager's field-of-view filter,
     * {@code FeatureDataStoreHierarchyListItem.isEmpty} over
     * {@code buildQueryParams2}), else "0".
     */
    void addRows(List<String> out, String path, String type, String bounds, Map<String, Root> roots,
                 Envelope view) {
        for (Root r : roots.values()) {
            out.add(path);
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

    void setVisible(Set<Long> ids, boolean visible) {
        if (ids.isEmpty()) return;
        final FeatureDataStore2.FeatureSetQueryParameters params = new FeatureDataStore2.FeatureSetQueryParameters();
        params.ids = ids;
        try {
            store.setFeatureSetsVisible(params, visible);
        } catch (DataStoreException e) {
            System.err.println("FeatureSetRoots: could not change the visibility of " + ids + ": " + e);
        }
    }

    /** {@code FeatureDbContentHandler.isVisible}: any of the feature sets shown; true with none. */
    boolean anyVisible(Set<Long> ids) {
        if (ids.isEmpty()) return true;
        final FeatureDataStore2.FeatureSetQueryParameters params = new FeatureDataStore2.FeatureSetQueryParameters();
        params.ids = ids;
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
}
