package mactak.render;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.SortedSet;
import java.util.TreeSet;
import java.util.concurrent.atomic.AtomicLong;

import com.atakmap.coremap.maps.coords.GeoPoint;
import com.atakmap.map.MapControl;
import com.atakmap.map.MapRenderer2;
import com.atakmap.map.RenderSurface;
import com.atakmap.map.hittest.ClassResultFilter;
import com.atakmap.map.hittest.HitTestControl;
import com.atakmap.map.hittest.HitTestQueryParameters;
import com.atakmap.map.hittest.HitTestResult;
import com.atakmap.map.layer.Layer;
import com.atakmap.map.layer.LegacyAdapters;
import com.atakmap.map.layer.feature.DataStoreException;
import com.atakmap.map.layer.feature.Feature;
import com.atakmap.map.layer.feature.FeatureCursor;
import com.atakmap.map.layer.feature.FeatureDataStore2;
import com.atakmap.map.layer.feature.FeatureLayer3;
import com.atakmap.map.layer.feature.geometry.Geometry;
import com.atakmap.map.layer.feature.geometry.GeometryCollection;
import com.atakmap.map.layer.feature.geometry.LineString;
import com.atakmap.map.layer.feature.geometry.Point;
import com.atakmap.map.layer.feature.geometry.Polygon;
import com.atakmap.map.opengl.GLMapView;

/**
 * A click on a feature (G4.2c2), as 5.5 finds one:
 * <ul>
 * <li>{@code RootMapGroup.deepHitTest} runs each overlay's query in its
 * {@code deepQueryFunctions}, an {@link IdentityHashMap}, so in an order
 * fixed for a launch but not from one to the next, and stops once one has
 * a hit (a click's limit is 1): here the file overlays' query and the
 * GeoPackages' ({@code GeoPackageMapItemQuery});</li>
 * <li>the GeoPackages' query asks every GeoPackage's layer, in import
 * order, with no limit between them;</li>
 * <li>each layer's {@code FeatureDataStoreDeepMapItemQuery} asks its
 * hit-test controls for a feature id at the pixel (the renderer's own test,
 * 32 pixels across by default), on the GL thread, and makes the feature's
 * map item, kept in an LRU cache of 100 while its version holds;</li>
 * <li>the hits are sorted by {@code MapItem.ZORDER_HITTEST_COMPARATOR}:
 * lowest z-order first (a point's Marker -99 before a line's or shape's 2),
 * then the newest map item (highest serial id); the click takes the
 * first.</li>
 * </ul>
 */
final class FeatureHits {
    /** MapItem.serialIdGenerator: every feature's map item, in the order made. */
    private static final AtomicLong SERIAL_IDS = new AtomicLong();
    /** MapItem.ZORDER_DEFAULT; a Marker sets -100; featureToMapItem adds 1. */
    private static final double ITEM_Z = 1d + 1d;
    private static final double MARKER_Z = -100d + 1d;
    /** FeatureDataStoreDeepMapItemQuery's {@code items}: LruCache of 100. */
    private static final int ITEM_CACHE = 100;
    /** MapTouchController._fetchOrthoHit: a click asks for one item. */
    private static final int CLICK_LIMIT = 1;

    /** A feature found: its GeoPackage's path (null for the file overlays' store) and its id. */
    static final class Hit {
        final String geoPackage;
        final long fid;

        Hit(String geoPackage, long fid) { this.geoPackage = geoPackage; this.fid = fid; }
    }

    /** A feature's map item as the hit sort sees it. */
    private static final class Item {
        final Hit hit;
        final long version;
        final double z;
        final long serialId;

        Item(Hit hit, long version, double z) {
            this.hit = hit;
            this.version = version;
            this.z = z;
            this.serialId = SERIAL_IDS.incrementAndGet();
        }
    }

    /** ZORDER_HITTEST_COMPARATOR: z-order ascending, then serial id descending. */
    private static final Comparator<Item> HIT_ORDER = (a, b) -> {
        if (a.z != b.z) return a.z < b.z ? -1 : 1;
        return Long.compare(b.serialId, a.serialId);
    };

    /** One layer's FeatureDataStoreDeepMapItemQuery. */
    private static final class LayerQuery {
        final String geoPackage;
        final Layer layer;
        final FeatureDataStore2 store;
        final Map<Long, Item> items = new LinkedHashMap<Long, Item>(16, 0.75f, true) {
            @Override
            protected boolean removeEldestEntry(Map.Entry<Long, Item> eldest) { return size() > ITEM_CACHE; }
        };

        LayerQuery(String geoPackage, Layer layer) {
            this.geoPackage = geoPackage;
            this.layer = layer;
            this.store = layer instanceof FeatureLayer3 ? ((FeatureLayer3) layer).getDataStore() : null;
        }

        /** deepHitTest: the feature at the pixel, as its map item, added to {@code out}. */
        void hitTest(GLMapView view, RenderSurface surface, float x, float y, GeoPoint geo, SortedSet<Item> out) {
            final Set<Long> fids = at(view, surface, layer, x, y, geo, CLICK_LIMIT);
            if (fids.isEmpty() || store == null) return;
            final FeatureDataStore2.FeatureQueryParameters params = new FeatureDataStore2.FeatureQueryParameters();
            params.featureSetFilter = new FeatureDataStore2.FeatureSetQueryParameters();
            params.ignoredFeatureProperties = FeatureDataStore2.PROPERTY_FEATURE_ATTRIBUTES;
            params.ids = new java.util.HashSet<>(fids);
            FeatureCursor c = null;
            try {
                c = store.queryFeatures(params);
                while (c.moveToNext()) {
                    final long id = c.getId();
                    Item item = items.get(id);
                    if (item == null || item.version != c.getVersion()) {
                        final double z = zOrder(c.get());
                        if (Double.isNaN(z)) continue;
                        item = new Item(new Hit(geoPackage, id), c.getVersion(), z);
                        items.put(id, item);
                    }
                    out.add(item);
                }
            } catch (DataStoreException e) {
                System.err.println("FeatureHits: " + e);
            } finally {
                if (c != null) c.close();
            }
        }
    }

    /**
     * The z-order of the map item featureToMapItem makes of a feature: a
     * point's Marker, a line's or polygon's Polyline, a collection's
     * MetaShape; NaN when it makes none (no geometry, an empty line, a
     * polygon without its ring, another type).
     */
    private static double zOrder(Feature f) {
        final Geometry g = f == null ? null : f.getGeometry();
        if (g instanceof Point) return MARKER_Z;
        if (g instanceof LineString) return ((LineString) g).getNumPoints() < 1 ? Double.NaN : ITEM_Z;
        if (g instanceof Polygon) {
            final LineString ring = ((Polygon) g).getExteriorRing();
            return ring == null || ring.getNumPoints() < 1 ? Double.NaN : ITEM_Z;
        }
        if (g instanceof GeometryCollection) return ITEM_Z;
        return Double.NaN;
    }

    private final OverlayStore overlays;
    private final GeoPackages geoPackages;
    private final LayerQuery overlaysQuery;
    /** GeoPackageMapItemQuery's childQueries, by layer, kept while the layer is. */
    private final Map<Layer, LayerQuery> geoPackageQueries = new IdentityHashMap<>();
    /** Stands for GeoPackageMapItemQuery in {@link #queries}. */
    private final Object geoPackagesQuery = new Object();
    /** RootMapGroup.deepQueryFunctions: its order is its identity hashing's. */
    private final Map<Object, Boolean> queries = new IdentityHashMap<>();

    FeatureHits(OverlayStore overlays, GeoPackages geoPackages) {
        this.overlays = overlays;
        this.geoPackages = geoPackages;
        this.overlaysQuery = overlays == null ? null : new LayerQuery(null, overlays.layer());
        if (overlaysQuery != null) queries.put(overlaysQuery, Boolean.TRUE);
        if (geoPackages != null) queries.put(geoPackagesQuery, Boolean.TRUE);
    }

    /** The feature a click at (x, y) picks; null for none. GL thread only. */
    Hit top(GLMapView view, RenderSurface surface, float x, float y, GeoPoint geo) {
        final SortedSet<Item> results = new TreeSet<>(HIT_ORDER);
        for (Object query : queries.keySet()) {
            if (results.size() >= CLICK_LIMIT) break;   // params.hitLimit
            if (query == overlaysQuery) overlaysQuery.hitTest(view, surface, x, y, geo, results);
            else for (LayerQuery q : geoPackageChildren()) q.hitTest(view, surface, x, y, geo, results);
        }
        return results.isEmpty() ? null : results.first().hit;
    }

    /** The GeoPackages' layer queries, in import order; a new layer's query is new (its cache empty). */
    private List<LayerQuery> geoPackageChildren() {
        final List<LayerQuery> out = new ArrayList<>();
        final Map<Layer, LayerQuery> kept = new IdentityHashMap<>();
        for (Map.Entry<String, Layer> e : geoPackages.featureLayers()) {
            LayerQuery q = geoPackageQueries.get(e.getValue());
            if (q == null) q = new LayerQuery(e.getKey(), e.getValue());
            kept.put(e.getValue(), q);
            out.add(q);
        }
        geoPackageQueries.clear();
        geoPackageQueries.putAll(kept);
        return out;
    }

    /**
     * What every store's renderer reports at each point, raw (no map items
     * made, so 5.5's newest-item order is untouched): the render smoke
     * clicks only once this stops changing. A feature renderer hit-tests
     * the batch of its last query, which on a slow machine can still be one
     * made before the camera settled, or none yet. GL thread only.
     */
    String rawHits(GLMapView view, RenderSurface surface, List<float[]> pixels, List<GeoPoint> geos) {
        final StringBuilder out = new StringBuilder();
        for (int i = 0; i < pixels.size(); i++) {
            final float[] p = pixels.get(i);
            if (overlaysQuery != null)
                out.append(at(view, surface, overlaysQuery.layer, p[0], p[1], geos.get(i), CLICK_LIMIT));
            if (geoPackages != null)
                for (Map.Entry<String, Layer> e : geoPackages.featureLayers())
                    out.append(e.getKey()).append(at(view, surface, e.getValue(), p[0], p[1], geos.get(i), CLICK_LIMIT));
            out.append(';');
        }
        return out.toString();
    }

    /** {@link #details(Hit, OverlayStore, GeoPackages)} with this click's stores. */
    String[] details(Hit hit) { return details(hit, overlays, geoPackages); }

    /**
     * The feature's details after a hit: "geopackage" and its file's path,
     * or "overlays" and "", then {@link FeatureSetRoots#addDetails}'s
     * fields; null when it is gone. Any thread.
     */
    static String[] details(Hit hit, OverlayStore overlays, GeoPackages geoPackages) {
        final String[] d = hit.geoPackage != null
                ? (geoPackages == null ? null : geoPackages.details(new java.io.File(hit.geoPackage), hit.fid))
                : (overlays == null ? null : overlays.details(hit.fid));
        if (d == null || d.length < FeatureSetRoots.DETAIL_FIELDS) return null;
        final String[] out = new String[d.length + 2];
        out[0] = hit.geoPackage != null ? "geopackage" : "overlays";
        out[1] = hit.geoPackage != null ? hit.geoPackage : "";
        System.arraycopy(d, 0, out, 2, d.length);
        return out;
    }

    /**
     * The ids of {@code layer}'s features at (x, y), surface pixels from the
     * upper left, whose ground is {@code geo}; at most {@code limit} (5.5
     * asks for 1 for a click). GL thread only (HitTestControl's contract).
     */
    static Set<Long> at(GLMapView view, RenderSurface surface, Layer layer, float x, float y, GeoPoint geo,
                        int limit) {
        final HitTestQueryParameters params = new HitTestQueryParameters(surface, x, y,
                MapRenderer2.DisplayOrigin.UpperLeft);
        params.geo.set(geo);
        params.limit = limit;
        params.resultFilter = new ClassResultFilter(Long.class);
        final List<HitTestControl> controls = new ArrayList<>();
        view.visitControls(LegacyAdapters.adapt(layer), (Iterator<MapControl> iter) -> {
            while (iter.hasNext()) {
                final MapControl c = iter.next();
                if (c instanceof HitTestControl) controls.add((HitTestControl) c);
            }
        });
        final Set<Long> fids = new LinkedHashSet<>();
        for (HitTestControl c : controls) {
            final List<HitTestResult> results = new ArrayList<>();
            c.hitTest(view, params, results);
            for (HitTestResult r : results)
                if (r.subject instanceof Long) fids.add((Long) r.subject);
        }
        return fids;
    }
}
