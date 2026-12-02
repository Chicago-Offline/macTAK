package mactak.render;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;

import com.atakmap.coremap.maps.coords.GeoPoint;
import com.atakmap.map.elevation.ElevationManager;
import com.atakmap.map.layer.feature.DataStoreException;
import com.atakmap.map.layer.feature.Feature;
import com.atakmap.map.layer.feature.FeatureCursor;
import com.atakmap.map.layer.feature.FeatureDataStore2;
import com.atakmap.map.layer.feature.FeatureSet;
import com.atakmap.map.layer.feature.FeatureSetCursor;
import com.atakmap.map.layer.feature.geometry.Envelope;
import com.atakmap.map.layer.feature.geometry.Geometry;
import com.atakmap.map.layer.feature.geometry.GeometryFactory;
import com.atakmap.map.layer.feature.geometry.Point;
import com.atakmap.map.layer.feature.style.BasicFillStyle;
import com.atakmap.map.layer.feature.style.BasicPointStyle;
import com.atakmap.map.layer.feature.style.BasicStrokeStyle;
import com.atakmap.map.layer.feature.style.CompositeStyle;
import com.atakmap.map.layer.feature.style.IconPointStyle;
import com.atakmap.map.layer.feature.style.Style;

/**
 * The File Overlays rows of one feature store (G4.1c, G4.2b, G4.2c): 5.5's
 * {@code FeatureDataStoreHierarchyListItem.rescanRoots}, which builds a tree
 * of folders from the feature sets' names
 * ({@code FeatureDataStorePathUtils.processPath}), and what its
 * {@code FeatureSetHierarchyListItem} rows read and do: their visibility,
 * counts, children (the folders below, then the folder's own features as
 * {@code FeatureHierarchyListItem}s) and whether a feature meets the field
 * of view. The lists' search ({@code FeatureDataStoreHierarchyListItem.find})
 * and a feature row's eye and delete are here too.
 *
 * <p>The file overlays' store ({@link OverlayStore}) asks it about one
 * file's feature sets, a GeoPackage's store ({@link GeoPackages}) about all
 * of its own. The caller holds whatever lock its store wants.
 */
final class FeatureSetRoots {

    /** The fields of one {@link #addRows} row. */
    static final int FIELDS = 8;
    /** The fields of one {@link #addChildren} or {@link #addFound} row. */
    static final int CHILD_FIELDS = 13;
    /** {@code FeatureSetHierarchyListItem.MAX_DISTANCE_SORT}. */
    static final int MAX_DISTANCE_SORT = 2000;
    /** {@code FeatureDataStoreHierarchyListItem.find}'s limit. */
    static final int FIND_LIMIT = 250;
    /** The icons {@code FeatureHierarchyListItem.iconUriFromStyle} names, R.drawable's. */
    static final String DRAWABLE = "android.resource://com.atakmap.app.civ/";

    /** {@code FeatureHierarchyUtils.DTM_FILTER}: the terrain only. */
    private static final ElevationManager.QueryParameters DTM_FILTER = terrainOnly();

    @SuppressWarnings("deprecation")   // 5.5 sets the model with ElevationData's flag
    private static ElevationManager.QueryParameters terrainOnly() {
        final ElevationManager.QueryParameters params = new ElevationManager.QueryParameters();
        params.elevationModel = com.atakmap.map.elevation.ElevationData.MODEL_TERRAIN;
        return params;
    }

    private final FeatureDataStore2 store;

    FeatureSetRoots(FeatureDataStore2 store) { this.store = store; }

    /**
     * One of 5.5's {@code PathEntry}s: a folder, its own feature set (none
     * for a folder only), every feature set below it, and its folders by
     * name (case ignored).
     */
    static final class Root {
        final String folder;
        long fsid = FeatureDataStore2.FEATURESET_ID_NONE;
        final Set<Long> childFsids = new HashSet<>();
        final Map<String, Root> children = new TreeMap<>(String::compareToIgnoreCase);

        Root(String folder) { this.folder = folder; }

        Set<Long> all() {
            final Set<Long> ids = new HashSet<>(childFsids);
            if (fsid != FeatureDataStore2.FEATURESET_ID_NONE) ids.add(fsid);
            return ids;
        }
    }

    /**
     * The root folders of {@code sets}, by name (case ignored), each with
     * the tree below it: {@code processPath} for each feature set. Closes
     * the cursor.
     */
    static Map<String, Root> roots(FeatureSetCursor sets) {
        final Root top = new Root("");
        try {
            while (sets.moveToNext()) {
                final FeatureSet fs = sets.get();
                final String path = fs.getName();
                processPath(top, fs.getId(), path, depth(path), 0);
            }
        } finally {
            sets.close();
        }
        return top.children;
    }

    /** {@code FeatureDataStorePathUtils.processPath}. */
    private static void processPath(Root root, long fsid, String path, int pathDepth, int recurseDepth) {
        final String folder = folder(path, recurseDepth++);
        Root child = root.children.get(folder);
        if (child == null) root.children.put(folder, child = new Root(folder));
        if (recurseDepth < pathDepth) {
            processPath(child, fsid, path, pathDepth, recurseDepth);
            child.childFsids.add(fsid);
        } else {
            child.fsid = fsid;
        }
    }

    /** {@code FeatureDataStorePathUtils.getPathDepth}. */
    static int depth(String path) {
        int depth = 1;
        for (int i = 0; i < path.length() - 1; i++)
            if (path.charAt(i) == '/' && (i == 0 || path.charAt(i - 1) != '\\'))
                depth++;
        return depth;
    }

    /** {@code FeatureDataStorePathUtils.getFolder}: the folder at {@code depth}, or null. */
    static String folder(String path, int depth) {
        if (depth == 0) {
            final int sep = path.indexOf('/');
            return sep > 0 ? path.substring(0, sep) : path;
        }
        int d;
        int start = -1;
        for (d = 0; d < depth; d++) {
            do {
                start = path.indexOf('/', start + 1);
                if (start < 0) break;
            } while (start > 0 && path.charAt(start - 1) == '\\');
        }
        if (d != depth || start < 0) return null;
        final int end = path.indexOf('/', start + 1);
        return end < 0 ? path.substring(start + 1) : path.substring(start + 1, end);
    }

    /** The folder {@code trail} names from the roots down (a root folder, then the folders below it), or null. */
    static Root find(Map<String, Root> roots, String[] trail) {
        if (trail == null || trail.length == 0) return null;
        Root r = roots.get(trail[0]);
        for (int i = 1; r != null && i < trail.length; i++) r = r.children.get(trail[i]);
        return r;
    }

    /** The feature sets of every root, or of the one named {@code root} (none when it isn't there). */
    static Set<Long> featureSetIds(Map<String, Root> roots, String root) {
        return featureSetIds(roots, root == null ? null : new String[] {root});
    }

    /** The feature sets of every root, or of the folder {@code trail} names (none when it isn't there). */
    static Set<Long> featureSetIds(Map<String, Root> roots, String[] trail) {
        if (trail == null) {
            final Set<Long> ids = new HashSet<>();
            for (Root r : roots.values()) ids.addAll(r.all());
            return ids;
        }
        final Root r = find(roots, trail);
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
            out.add(Integer.toString(childCount(r)));
            out.add(Integer.toString(descendantCount(r)));
            out.add(bounds);
            out.add(view == null || meets(r.all(), view) ? "1" : "0");
        }
    }

    /**
     * A folder's children, {@link #CHILD_FIELDS} fields each, in 5.5's
     * order ({@code FeatureSetHierarchyListItem.getChildAt}): its folders
     * (by name, case ignored; {@code createChildSet}), then the features of
     * its own feature set ({@code fillWindow}), by distance from
     * ({@code lat}, {@code lon}) when it is given and the folder holds
     * fewer than {@link #MAX_DISTANCE_SORT} of them, else by name.
     *
     * <p>A folder row: "folder", its name, its uid ({@code getUID}), "1"
     * when any of its features is shown, its child count, its descendant
     * count, then empty fields. A feature row: see {@link #addFeature}.
     */
    void addChildren(List<String> out, Root entry, double lat, double lon) {
        for (Root child : entry.children.values()) {
            out.add("folder");
            out.add(child.folder);
            out.add(uid(child));
            out.add(isVisible(child) ? "1" : "0");
            out.add(Integer.toString(childCount(child)));
            out.add(Integer.toString(descendantCount(child)));
            for (int i = 6; i < CHILD_FIELDS; i++) out.add("");
        }
        final int features = entry.fsid == FeatureDataStore2.FEATURESET_ID_NONE
                ? 0 : countFeatures(Collections.singleton(entry.fsid));
        if (features == 0) return;
        final FeatureDataStore2.FeatureQueryParameters params = new FeatureDataStore2.FeatureQueryParameters();
        params.order = Collections.singleton(!Double.isNaN(lat) && features < MAX_DISTANCE_SORT
                ? new FeatureDataStore2.FeatureQueryParameters.Order.Distance(new GeoPoint(lat, lon))
                : new FeatureDataStore2.FeatureQueryParameters.Order.Name());
        params.featureSetFilter = new FeatureDataStore2.FeatureSetQueryParameters();
        params.featureSetFilter.ids = Collections.singleton(entry.fsid);
        params.ignoredFeatureProperties = FeatureDataStore2.PROPERTY_FEATURE_ATTRIBUTES;
        addFeatures(out, params);
    }

    /**
     * {@code FeatureDataStoreHierarchyListItem.find}: up to
     * {@link #FIND_LIMIT} features of the feature sets of {@code type} (all
     * with null) whose names hold {@code terms} ("%terms%", or "terms%" for
     * one letter), by name, those meeting {@code view} when there is one
     * ({@code buildQueryParams2}); {@link #addFeature}'s rows.
     */
    void addFound(List<String> out, String type, String terms, Envelope view) {
        final FeatureDataStore2.FeatureQueryParameters params = new FeatureDataStore2.FeatureQueryParameters();
        if (view != null) {
            params.visibleOnly = false;
            params.spatialFilter = GeometryFactory.fromEnvelope(view);
        }
        params.names = Collections.singleton(terms.length() >= 2 ? "%" + terms + "%" : terms + "%");
        if (type != null) {
            params.featureSetFilter = new FeatureDataStore2.FeatureSetQueryParameters();
            params.featureSetFilter.types = Collections.singleton(type);
        }
        params.ignoredFeatureProperties = FeatureDataStore2.PROPERTY_FEATURE_ATTRIBUTES;
        params.order = new LinkedList<>();
        params.order.add(new FeatureDataStore2.FeatureQueryParameters.Order.Name());
        params.limit = FIND_LIMIT;
        addFeatures(out, params);
    }

    private void addFeatures(List<String> out, FeatureDataStore2.FeatureQueryParameters params) {
        FeatureCursor c = null;
        try {
            c = store.queryFeatures(params);
            while (c.moveToNext()) {
                final Feature f = c.get();
                if (f.getGeometry() != null) addFeature(out, f);
            }
        } catch (DataStoreException e) {
            System.err.println("FeatureSetRoots: bad database access: " + e);
        } finally {
            if (c != null) c.close();
        }
    }

    /**
     * A feature row ({@code FeatureHierarchyListItem}): "feature", its name
     * ("" with none), its id, "1"/"0" for shown, or "" when the store has
     * no per-feature visibility (no Visibility action), its icon and its
     * colour ({@code iconUriFromStyle}, {@code colorFromStyle}; "" for no
     * icon), "1" for a point, its envelope minX, minY, maxX, maxY, a
     * point's altitude HAE ({@code FeatureHierarchyUtils.getAltitude},
     * relative resolved over the terrain; "NaN" for none), and "1" when the
     * store deletes features (the Delete action).
     */
    @SuppressWarnings("deprecation")   // 5.5 reads Feature.getAltitudeMode
    private void addFeature(List<String> out, Feature f) {
        final Geometry geom = f.getGeometry();
        final Envelope mbb = geom.getEnvelope();
        Style style = f.getStyle();
        if (style == null)
            style = geom instanceof Point ? new BasicPointStyle(-1, 0) : new BasicStrokeStyle(-1, 0);
        final String icon = iconUriFromStyle(style);
        out.add("feature");
        out.add(f.getName() == null ? "" : f.getName());
        out.add(Long.toString(f.getId()));
        out.add(hasFeatureVisibility() ? (isFeatureVisible(f.getId()) ? "1" : "0") : "");
        out.add(icon == null ? "" : icon);
        out.add(Integer.toString(colorFromStyle(style)));
        out.add(geom instanceof Point ? "1" : "0");
        out.add(Double.toString(mbb.minX));
        out.add(Double.toString(mbb.minY));
        out.add(Double.toString(mbb.maxX));
        out.add(Double.toString(mbb.maxY));
        out.add(Double.toString(geom instanceof Point ? altitude((Point) geom, f.getAltitudeMode()) : Double.NaN));
        out.add((store.getModificationFlags() & FeatureDataStore2.MODIFY_FEATURESET_FEATURE_DELETE) != 0 ? "1" : "0");
    }

    /** The fields of a row {@link #addDetails} appends. */
    static final int DETAIL_FIELDS = CHILD_FIELDS + FeatureMetadata.FIELDS;

    /**
     * A feature's details (G4.2c2), as 5.5's
     * {@code FeatureDataStoreDeepMapItemQuery.featureToMapItem} makes its map
     * item: {@link #addFeature}'s row, then {@link FeatureMetadata#add}'s
     * fields. Nothing when the store has no such feature, or it has no
     * geometry.
     */
    void addDetails(List<String> out, long fid) {
        final FeatureDataStore2.FeatureQueryParameters params = new FeatureDataStore2.FeatureQueryParameters();
        params.ids = Collections.singleton(fid);
        params.limit = 1;
        FeatureCursor c = null;
        try {
            c = store.queryFeatures(params);
            if (!c.moveToNext()) return;
            final Feature f = c.get();
            if (f == null || f.getGeometry() == null) return;
            final FeatureSet set = featureSet(f.getFeatureSetId());
            addFeature(out, f);
            FeatureMetadata.add(out, f, set, set == null ? null : sourceFile(set));
        } catch (DataStoreException e) {
            System.err.println("FeatureSetRoots: bad database access: " + e);
        } finally {
            if (c != null) c.close();
        }
    }

    /** {@code FeatureDataStoreDeepMapItemQuery.getFeatureSet}: null when it can't be read. */
    private FeatureSet featureSet(long fsid) {
        final FeatureDataStore2.FeatureSetQueryParameters params = new FeatureDataStore2.FeatureSetQueryParameters();
        params.ids = Collections.singleton(fsid);
        params.limit = 1;
        FeatureSetCursor c = null;
        try {
            c = store.queryFeatureSets(params);
            return c.moveToNext() ? c.get() : null;
        } catch (DataStoreException e) {
            System.err.println("FeatureSetRoots: unexpected error querying for FeatureSet fsid=" + fsid + ": " + e);
            return null;
        } finally {
            if (c != null) c.close();
        }
    }

    /** {@code Utils.getSourceFile}: the file a feature set came from, null when the store doesn't say. */
    @SuppressWarnings("deprecation")   // 5.5 calls it
    private File sourceFile(FeatureSet set) {
        return com.atakmap.map.layer.feature.Utils.getSourceFile(store, set);
    }

    /** {@code FeatureHierarchyUtils.getAltitude(p, mode, true)}: HAE, a relative one over the terrain. */
    private static double altitude(Point p, Feature.AltitudeMode mode) {
        double alt = p.getZ();
        if (mode == Feature.AltitudeMode.Relative) {
            if (Double.isNaN(alt)) alt = 0d;
            alt += ElevationManager.getElevation(p.getY(), p.getX(), DTM_FILTER);
        }
        return alt;
    }

    /** {@code FeatureHierarchyListItem.iconUriFromStyle}. */
    static String iconUriFromStyle(Style style) {
        if (style == null) return null;
        if (style instanceof CompositeStyle) {
            style = findBestIconStyle((CompositeStyle) style);
            if (style == null) return null;
        }
        if (style instanceof IconPointStyle) {
            final String uri = ((IconPointStyle) style).getIconUri();
            return uri != null ? uri : DRAWABLE + "generic";
        } else if (style instanceof BasicPointStyle) {
            return DRAWABLE + "generic";
        } else if (style instanceof BasicStrokeStyle) {
            return DRAWABLE + "polyline";
        } else if (style instanceof BasicFillStyle) {
            return DRAWABLE + "shape";
        }
        return null;
    }

    /** {@code FeatureHierarchyListItem.colorFromStyle}: ARGB, alpha dropped (opaque). */
    static int colorFromStyle(Style style) {
        if (style instanceof CompositeStyle) style = findBestIconStyle((CompositeStyle) style);
        int color = 0xFFFFFFFF;
        if (style instanceof IconPointStyle) color = ((IconPointStyle) style).getColor();
        else if (style instanceof BasicPointStyle) color = ((BasicPointStyle) style).getColor();
        else if (style instanceof BasicStrokeStyle) color = ((BasicStrokeStyle) style).getColor();
        else if (style instanceof BasicFillStyle) color = ((BasicFillStyle) style).getColor();
        return (color & 0xFFFFFF) | 0xFF000000;
    }

    /** {@code findBestIconStyle}: fill, else stroke, else the first. */
    private static Style findBestIconStyle(CompositeStyle style) {
        Style dominant = null;
        for (int i = 0; i < style.getNumStyles(); i++) {
            Style s = style.getStyle(i);
            if (s instanceof CompositeStyle) s = findBestIconStyle((CompositeStyle) s);
            if (s instanceof BasicFillStyle) return s;
            else if (s instanceof BasicStrokeStyle || dominant == null) dominant = s;
        }
        return dominant;
    }

    /**
     * {@code FeatureSetHierarchyListItem.getUID}: the feature set's id, or
     * for a folder with none of its own, its name, ':' and a UUID made from
     * the ids below it (two folders can share a name).
     */
    static String uid(Root entry) {
        if (entry.fsid != FeatureDataStore2.FEATURESET_ID_NONE) return String.valueOf(entry.fsid);
        final StringBuilder uid = new StringBuilder(entry.folder);
        if (!entry.childFsids.isEmpty()) {
            uid.append(':');
            final StringBuilder sb = new StringBuilder();
            for (long fsid : entry.childFsids) sb.append(fsid).append(",");
            uid.append(UUID.nameUUIDFromBytes(sb.toString().getBytes(StandardCharsets.UTF_8)));
        }
        return uid.toString();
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

    /** {@code FeatureHierarchyListItem.setVisible}; nothing when the store has no per-feature visibility. */
    void setFeatureVisible(long fid, boolean visible) {
        if (!hasFeatureVisibility()) return;
        try {
            store.setFeatureVisible(fid, visible);
        } catch (DataStoreException ignored) {
        }
    }

    /** {@code FeatureHierarchyListItem.delete}; nothing when the store deletes no features. */
    void deleteFeature(long fid) {
        if ((store.getModificationFlags() & FeatureDataStore2.MODIFY_FEATURESET_FEATURE_DELETE) == 0) return;
        try {
            store.deleteFeature(fid);
        } catch (DataStoreException ignored) {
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

    /** Whether the store keeps a visibility per feature (VISIBILITY_SETTINGS_FEATURE). */
    private boolean hasFeatureVisibility() {
        return (store.getVisibilityFlags() & FeatureDataStore2.VISIBILITY_SETTINGS_FEATURE) != 0;
    }

    /** {@code Utils.isFeatureVisible}. */
    private boolean isFeatureVisible(long fid) {
        final FeatureDataStore2.FeatureQueryParameters params = new FeatureDataStore2.FeatureQueryParameters();
        params.ids = Collections.singleton(fid);
        params.visibleOnly = true;
        params.limit = 1;
        try {
            return store.queryFeaturesCount(params) > 0;
        } catch (DataStoreException e) {
            return false;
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

    /** {@code getChildCount}: its folders and its own feature set's features. */
    private int childCount(Root r) {
        final int direct = r.fsid == FeatureDataStore2.FEATURESET_ID_NONE
                ? 0 : countFeatures(Collections.singleton(r.fsid));
        return r.children.size() + direct;
    }

    /** {@code getDescendantCount}: its own features and every feature below it. */
    private int descendantCount(Root r) {
        final int direct = r.fsid == FeatureDataStore2.FEATURESET_ID_NONE
                ? 0 : countFeatures(Collections.singleton(r.fsid));
        return direct + countFeatures(r.childFsids);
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
