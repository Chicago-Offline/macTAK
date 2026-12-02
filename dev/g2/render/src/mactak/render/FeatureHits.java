package mactak.render;

import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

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
import com.atakmap.map.opengl.GLMapView;

/**
 * A click on a feature (G4.2c2), as 5.5's
 * {@code FeatureDataStoreDeepMapItemQuery.deepHitTestItemsImpl} finds it:
 * the layer's hit-test controls asked for feature ids at a surface pixel
 * (the renderer's own test, 32 pixels across by default), on the GL thread.
 */
final class FeatureHits {
    private FeatureHits() { }

    /** A feature found: its GeoPackage's path (null for the file overlays' store) and its id. */
    static final class Hit {
        final String geoPackage;
        final long fid;

        Hit(String geoPackage, long fid) { this.geoPackage = geoPackage; this.fid = fid; }
    }

    /**
     * The feature a click at (x, y) picks: the GeoPackages' layers first,
     * the last drawn (on top) first, then the file overlays' layer; null
     * for none. GL thread only.
     */
    static Hit top(GLMapView view, RenderSurface surface, OverlayStore overlays, GeoPackages geoPackages, float x,
                   float y, GeoPoint geo) {
        if (geoPackages != null) {
            final List<java.util.Map.Entry<String, Layer>> layers = geoPackages.featureLayers();
            for (int i = layers.size() - 1; i >= 0; i--) {
                final Set<Long> fids = at(view, surface, layers.get(i).getValue(), x, y, geo, 1);
                if (!fids.isEmpty()) return new Hit(layers.get(i).getKey(), fids.iterator().next());
            }
        }
        if (overlays != null) {
            final Set<Long> fids = at(view, surface, overlays.layer(), x, y, geo, 1);
            if (!fids.isEmpty()) return new Hit(null, fids.iterator().next());
        }
        return null;
    }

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
