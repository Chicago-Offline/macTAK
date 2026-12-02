package mactak.render;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import com.atakmap.map.layer.feature.DataStoreException;
import com.atakmap.map.layer.feature.Feature;
import com.atakmap.map.layer.feature.FeatureCursor;
import com.atakmap.map.layer.feature.FeatureDataStore2;
import com.atakmap.map.layer.feature.FeatureDataStore2.FeatureQueryParameters;
import com.atakmap.map.layer.feature.FeatureDataStore2.FeatureSetQueryParameters;
import com.atakmap.map.layer.feature.style.BasicFillStyle;
import com.atakmap.map.layer.feature.style.BasicStrokeStyle;
import com.atakmap.map.layer.feature.style.CompositeStyle;
import com.atakmap.map.layer.feature.style.IconPointStyle;
import com.atakmap.map.layer.feature.style.Style;

/**
 * The feature style editor's engine half (G4.2c3), from 5.5's
 * {@code com.atakmap.android.features}: {@code FeatureEditRequest} (a store
 * and a query), what {@code FeatureEditDetailsView} does behind its views
 * ({@code setRequests}, the style modifiers and their update thread), and
 * {@code FeatureEditListUserSelect}'s merge of Multi-Select's requests. The
 * views are the app's ({@code FeatureEditorView}).
 */
final class FeatureEdits {
    /** FeatureEditDetailsView's visible-element flags. */
    static final int SHOW_IMAGE = 1;
    static final int SHOW_STROKE_WIDTH = 1 << 1;
    static final int SHOW_OPACITY = 1 << 2;
    /** {@link Session#state}'s fields. */
    static final int STATE_FIELDS = 6;
    /** "#FFFFFFFF": Color.WHITE, the default styles' colour. */
    private static final int WHITE = 0xFFFFFFFF;
    /** The update pool's size and the pause after each request. */
    private static final int UPDATE_THREADS = 8;
    private static final long UPDATE_PAUSE_MS = 15;

    private FeatureEdits() { }

    // ---------------------------------------------------------------- requests

    /** {@code FeatureEditRequest}: a store and the query for its features. */
    static final class Request {
        final FeatureDataStore2 database;
        final FeatureQueryParameters params;

        Request(FeatureDataStore2 database, FeatureQueryParameters params) {
            this.database = database;
            this.params = params;
        }

        Set<Long> getFeatureSetIds() { return params.featureSetFilter != null ? params.featureSetFilter.ids : null; }

        FeatureCursor queryFeatures() throws DataStoreException { return database.queryFeatures(params); }

        boolean equals(Request other, boolean excludeIDs, boolean excludeSetIDs) {
            return Objects.equals(database.getUri(), other.database.getUri())
                    && paramsEquals(params, other.params, excludeIDs, excludeSetIDs);
        }

        @Override
        public boolean equals(Object o) {
            if (this == o) return true;
            if (o == null || getClass() != o.getClass()) return false;
            final Request that = (Request) o;
            return Objects.equals(database.getUri(), that.database.getUri())
                    && paramsEquals(params, that.params, false, false);
        }

        @Override
        public int hashCode() { return Objects.hash(database.getUri(), paramsHash(params)); }

        private static boolean paramsEquals(FeatureQueryParameters p1, FeatureQueryParameters p2,
                                            boolean excludeIDs, boolean excludeSetIDs) {
            if (p1 == p2) return true;
            return p1.visibleOnly == p2.visibleOnly
                    && p1.minimumTimestamp == p2.minimumTimestamp
                    && p1.maximumTimestamp == p2.maximumTimestamp
                    && p1.ignoredFeatureProperties == p2.ignoredFeatureProperties
                    && p1.limit == p2.limit
                    && p1.offset == p2.offset
                    && p1.timeout == p2.timeout
                    && Objects.equals(p1.names, p2.names)
                    && Objects.equals(p1.geometryTypes, p2.geometryTypes)
                    && Objects.equals(p1.attributeFilters, p2.attributeFilters)
                    && Objects.equals(p1.spatialFilter, p2.spatialFilter)
                    && p1.altitudeMode == p2.altitudeMode
                    && Objects.equals(p1.spatialOps, p2.spatialOps)
                    && Objects.equals(p1.order, p2.order)
                    && (excludeIDs || Objects.equals(p1.ids, p2.ids))
                    && paramsEquals(p1.featureSetFilter, p2.featureSetFilter, excludeSetIDs);
        }

        private static boolean paramsEquals(FeatureSetQueryParameters p1, FeatureSetQueryParameters p2,
                                            boolean excludeIDs) {
            if (p1 == p2) return true;
            if (p1 == null || p2 == null) return false;
            return Double.compare(p2.minResolution, p1.minResolution) == 0
                    && Double.compare(p2.maxResolution, p1.maxResolution) == 0
                    && p1.visibleOnly == p2.visibleOnly
                    && p1.limit == p2.limit
                    && p1.offset == p2.offset
                    && (excludeIDs || Objects.equals(p1.ids, p2.ids))
                    && Objects.equals(p1.names, p2.names)
                    && Objects.equals(p1.types, p2.types)
                    && Objects.equals(p1.providers, p2.providers);
        }

        private static int paramsHash(FeatureQueryParameters p) {
            return Objects.hash(paramsHash(p.featureSetFilter), p.ids, p.names, p.geometryTypes,
                    p.attributeFilters, p.visibleOnly, p.spatialFilter, p.minimumTimestamp,
                    p.maximumTimestamp, p.altitudeMode, p.ignoredFeatureProperties, p.spatialOps,
                    p.order, p.limit, p.offset, p.timeout);
        }

        private static int paramsHash(FeatureSetQueryParameters p) {
            if (p == null) return 0;
            return Objects.hash(p.ids, p.names, p.types, p.providers, p.minResolution, p.maxResolution,
                    p.visibleOnly, p.limit, p.offset);
        }
    }

    /** {@code setItem}: one feature. */
    static Request feature(FeatureDataStore2 db, long fid) {
        final FeatureQueryParameters params = new FeatureQueryParameters();
        params.ids = Collections.singleton(fid);
        return new Request(db, params);
    }

    /**
     * A folder row's edit button ({@code FeatureSetHierarchyListItem.onClick}
     * then {@code setItems}): the folder's own feature set, or with none of
     * its own, every feature set below it.
     */
    static Request rowEdit(FeatureDataStore2 db, FeatureSetRoots.Root entry) {
        final FeatureQueryParameters params = new FeatureQueryParameters();
        params.featureSetFilter = new FeatureSetQueryParameters();
        params.featureSetFilter.ids = new HashSet<>();
        if (entry.fsid == FeatureDataStore2.FEATURESET_ID_NONE) params.featureSetFilter.ids.addAll(entry.childFsids);
        else params.featureSetFilter.ids.add(entry.fsid);
        return new Request(db, params);
    }

    /**
     * A folder row checked in Multi-Select
     * ({@code FeatureSetHierarchyListItem.getFeatureQueryParams}): its own
     * feature set, or with none of its own, the sets named {@code path} or
     * below it and among those below it.
     */
    static Request selectedFolder(FeatureDataStore2 db, FeatureSetRoots.Root entry, String path) {
        final FeatureQueryParameters params = new FeatureQueryParameters();
        params.featureSetFilter = new FeatureSetQueryParameters();
        if (entry.fsid != FeatureDataStore2.FEATURESET_ID_NONE) {
            params.featureSetFilter.ids = Collections.singleton(entry.fsid);
        } else {
            params.featureSetFilter.names = new HashSet<>(2);
            params.featureSetFilter.names.add(path);
            params.featureSetFilter.names.add(path + "/%");
            params.featureSetFilter.ids = new HashSet<>(entry.childFsids);
        }
        return new Request(db, params);
    }

    /** A content source's list checked in Multi-Select ({@code FeatureDataStoreHierarchyListItem}): its type. */
    static Request selectedType(FeatureDataStore2 db, String type) {
        final FeatureQueryParameters params = new FeatureQueryParameters();
        if (type != null) {
            params.featureSetFilter = new FeatureSetQueryParameters();
            params.featureSetFilter.types = Collections.singleton(type);
        }
        return new Request(db, params);
    }

    /**
     * {@code FeatureEditListUserSelect.processUserSelections}: the checked
     * items' requests, one per store and query, those that differ only in
     * their feature ids or only in their feature set ids merged.
     */
    static List<Request> merged(List<Request> items) {
        final Map<String, List<Request>> map = new HashMap<>();
        final List<Request> requests = new ArrayList<>(items.size());
        for (Request req : items) {
            final List<Request> cached = map.computeIfAbsent(req.database.getUri(), k -> new ArrayList<>());
            if (!merge(cached, req)) {
                cached.add(req);
                requests.add(req);
            }
        }
        return requests;
    }

    private static boolean merge(List<Request> existing, Request other) {
        for (Request req : existing) {
            if (req.params.ids != null && other.params.ids != null && req.equals(other, true, false)) {
                req.params.ids = mergeSet(req.params.ids, other.params.ids);
                return true;
            }
            // 5.5 checks req's set ids twice, not other's
            if (req.getFeatureSetIds() != null && req.getFeatureSetIds() != null
                    && req.equals(other, false, true)) {
                req.params.featureSetFilter.ids = mergeSet(req.params.featureSetFilter.ids,
                        other.params.featureSetFilter.ids);
                return true;
            }
        }
        return false;
    }

    private static Set<Long> mergeSet(Set<Long> set1, Set<Long> set2) {
        try {
            set1.addAll(set2);
        } catch (Exception ignore) {
            set1 = new HashSet<>(set1);
            set1.addAll(set2);
        }
        return set1;
    }

    // ---------------------------------------------------------------- the editor

    /**
     * One editor ({@code FeatureEditDetailsView}): its requests, the styles
     * it shows, and the update thread its changes go out on.
     */
    static final class Session {
        private final List<Request> requests = new ArrayList<>();
        private final Map<Integer, UpdateRequest> updatesBusy = new HashMap<>();
        private final ExecutorService updateThreads = Executors.newFixedThreadPool(UPDATE_THREADS, r -> {
            final Thread t = new Thread(r, "FeatureEditDetailsViewWorkerThread");
            t.setDaemon(true);
            return t;
        });
        private final Runnable onUpdated;
        private IconPointStyle iconStyle;
        private BasicStrokeStyle strokeStyle;
        private BasicFillStyle fillStyle;
        private int visibleFlags;
        private int buttonColor;

        private Session(Runnable onUpdated) { this.onUpdated = onUpdated; }

        /**
         * {@code setRequests}: the styles of every feature the requests
         * find (the last of each kind wins) and which controls show; null
         * when a query fails ({@code isClear}). A request finding nothing
         * still opens the editor.
         */
        static Session open(List<Request> requests, Runnable onUpdated) {
            final Session s = new Session(onUpdated);
            int flags = 0;
            for (Request req : requests) {
                FeatureCursor cursor = null;
                try {
                    cursor = req.queryFeatures();
                    while (cursor.moveToNext()) flags |= s.addStyleFromFeature(cursor.get());
                } catch (Exception e) {
                    System.err.println("FeatureEdits: Failed to query features: " + e);
                    s.close();
                    return null;
                } finally {
                    if (cursor != null) cursor.close();
                }
            }
            s.requests.addAll(requests);
            s.setDefaultStyles();
            s.visibleFlags = flags;
            s.setVisibleElements();
            return s;
        }

        private int addStyleFromFeature(Feature feature) {
            int flags = 0;
            final List<Style> styles = new ArrayList<>();
            if (feature.getStyle() instanceof CompositeStyle) {
                final CompositeStyle cs = (CompositeStyle) feature.getStyle();
                for (int i = 0; i < cs.getNumStyles(); i++) styles.add(cs.getStyle(i));
            } else {
                styles.add(feature.getStyle());
            }
            for (Style style : styles) {
                if (style instanceof IconPointStyle) {
                    flags |= SHOW_IMAGE;
                    iconStyle = (IconPointStyle) style;
                } else if (style instanceof BasicStrokeStyle) {
                    flags |= SHOW_STROKE_WIDTH;
                    strokeStyle = (BasicStrokeStyle) style;
                } else if (style instanceof BasicFillStyle) {
                    flags |= SHOW_OPACITY;
                    fillStyle = (BasicFillStyle) style;
                }
            }
            return flags;
        }

        private void setDefaultStyles() {
            if (iconStyle == null) iconStyle = new IconPointStyle(WHITE, "");
            if (strokeStyle == null) strokeStyle = new BasicStrokeStyle(WHITE, 1);
            if (fillStyle == null) fillStyle = new BasicFillStyle(WHITE);
        }

        /** {@code _setVisibleElements}: the colour button takes the last shown control's colour. */
        private void setVisibleElements() {
            if ((visibleFlags & SHOW_IMAGE) != 0) buttonColor = iconStyle.getColor();
            if ((visibleFlags & SHOW_STROKE_WIDTH) != 0) buttonColor = strokeStyle.getColor();
            if ((visibleFlags & SHOW_OPACITY) != 0) buttonColor = fillStyle.getColor();
        }

        /** {@code _getColor}: the colour the palette opens on. */
        private int paletteColor() {
            if ((visibleFlags & SHOW_IMAGE) != 0) return iconStyle.getColor();
            if ((visibleFlags & SHOW_OPACITY) != 0) return fillStyle.getColor();
            if ((visibleFlags & SHOW_STROKE_WIDTH) != 0) return strokeStyle.getColor();
            return 0;
        }

        /**
         * What the views show, {@link #STATE_FIELDS} fields: the visible
         * flags, the colour button's colour (ARGB), the image button's icon
         * URI, the thickness bar (0-100), the opacity bar (0-255), and the
         * palette's colour.
         */
        String[] state() {
            final int thickness = Math.max(0, Math.min(100, (int) ((strokeStyle.getStrokeWidth() - 1.0) * 10.0)));
            return new String[] {
                Integer.toString(visibleFlags),
                Integer.toUnsignedString(buttonColor),
                iconStyle.getIconUri() == null ? "" : iconStyle.getIconUri(),
                Integer.toString(thickness),
                Integer.toString((fillStyle.getColor() >>> 24) & 0xFF),
                Integer.toUnsignedString(paletteColor()),
            };
        }

        /** {@code _updateThickness}: the thickness bar at {@code percent} (0-100). */
        void thickness(int percent) {
            final StrokeWeightModifier mod = new StrokeWeightModifier((percent / 10f) + 1);
            strokeStyle = (BasicStrokeStyle) mod.modifyStyle(strokeStyle);
            requestUpdate(mod);
        }

        /** {@code _updateOpacity}: the opacity bar at {@code alpha} (0-255). */
        void opacity(int alpha) {
            final OpacityModifier mod = new OpacityModifier(alpha);
            fillStyle = (BasicFillStyle) mod.modifyStyle(fillStyle);
            requestUpdate(mod);
        }

        /** {@code _updateColor}: the palette's colour (ARGB). */
        void color(int color) {
            buttonColor = color;
            final ColorModifier mod = new ColorModifier(color);
            iconStyle = (IconPointStyle) mod.modifyStyle(iconStyle);
            strokeStyle = (BasicStrokeStyle) mod.modifyStyle(strokeStyle);
            fillStyle = (BasicFillStyle) mod.modifyStyle(fillStyle);
            requestUpdate(mod);
        }

        /** {@code _updateIcon}: the icon picked. */
        void icon(String iconUri) {
            final IconModifier mod = new IconModifier(iconUri);
            iconStyle = (IconPointStyle) mod.modifyStyle(iconStyle);
            requestUpdate(mod);
        }

        /**
         * {@code requestUpdate}: the change goes out to every feature on the
         * update pool, cancelling the one still going for the same requests
         * (every earlier change of this editor, whatever it changed).
         */
        private void requestUpdate(StyleModifier styleMod) {
            final UpdateRequest req = new UpdateRequest(new ArrayList<>(requests), styleMod);
            synchronized (updatesBusy) {
                final UpdateRequest existing = updatesBusy.get(req.hashCode());
                if (existing != null) existing.cancel();
                updatesBusy.put(req.hashCode(), req);
            }
            updateThreads.execute(() -> {
                req.run();
                synchronized (updatesBusy) {
                    if (updatesBusy.get(req.hashCode()) == req) updatesBusy.remove(req.hashCode());
                }
                onUpdated.run();
            });
        }

        /**
         * The editor closed: its updates still finish. 5.5 never stops the
         * pool; macTAK lets its threads end once they have.
         */
        void close() { updateThreads.shutdown(); }
    }

    /** {@code UpdateRequest}: one change, applied to every feature the requests find. */
    private static final class UpdateRequest implements Runnable {
        private final List<Request> requests;
        private final StyleModifier styleMod;
        private volatile boolean canceled;

        UpdateRequest(List<Request> requests, StyleModifier styleMod) {
            this.requests = requests;
            this.styleMod = styleMod;
        }

        void cancel() { canceled = true; }

        @Override
        public void run() {
            for (Request req : requests) {
                FeatureCursor cursor = null;
                try {
                    cursor = req.queryFeatures();
                    while (cursor.moveToNext()) {
                        if (canceled) return;
                        updateStyle(req.database, cursor);
                    }
                    // 5.5: leave the database lock open for a bit
                    Thread.sleep(UPDATE_PAUSE_MS);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                    return;
                } catch (Exception e) {
                    System.err.println("FeatureEdits: Failed to update style: " + e);
                } finally {
                    if (cursor != null) cursor.close();
                }
            }
        }

        private void updateStyle(FeatureDataStore2 db, FeatureCursor cursor) throws DataStoreException {
            final Feature feature = cursor.get();
            final Style style = feature.getStyle();
            final Style newStyle = styleMod.modifyStyle(style);
            if (newStyle != null && newStyle != style)
                db.updateFeature(feature.getId(), FeatureDataStore2.PROPERTY_FEATURE_STYLE, null, null, newStyle,
                        null, 0);
        }

        @Override
        public boolean equals(Object o) {
            if (this == o) return true;
            if (o == null || getClass() != o.getClass()) return false;
            return Objects.equals(requests, ((UpdateRequest) o).requests);
        }

        @Override
        public int hashCode() { return Objects.hash(requests); }
    }

    // ---------------------------------------------------------------- modifiers

    /** {@code StyleModifier}: a composite's parts are modified one by one. */
    abstract static class StyleModifier {
        Style modifyStyle(Style style) {
            if (style instanceof CompositeStyle) return modifyCompositeStyle((CompositeStyle) style, this);
            return style;
        }
    }

    static final class StrokeWeightModifier extends StyleModifier {
        private final float strokeWeight;

        StrokeWeightModifier(float strokeWeight) { this.strokeWeight = strokeWeight; }

        @Override
        Style modifyStyle(Style style) {
            if (style instanceof BasicStrokeStyle)
                return new BasicStrokeStyle(((BasicStrokeStyle) style).getColor(), strokeWeight);
            return super.modifyStyle(style);
        }
    }

    static final class OpacityModifier extends StyleModifier {
        private final int opacity;

        OpacityModifier(int opacity) { this.opacity = opacity; }

        @Override
        Style modifyStyle(Style style) {
            if (style instanceof BasicFillStyle)
                return new BasicFillStyle((((BasicFillStyle) style).getColor() & 0xFFFFFF) | (opacity << 24));
            return super.modifyStyle(style);
        }
    }

    static final class ColorModifier extends StyleModifier {
        private final int color;

        ColorModifier(int color) { this.color = color; }

        @Override
        Style modifyStyle(Style style) {
            if (style instanceof IconPointStyle)
                return new IconPointStyle(color, ((IconPointStyle) style).getIconUri());
            if (style instanceof BasicStrokeStyle)
                return new BasicStrokeStyle(color, ((BasicStrokeStyle) style).getStrokeWidth());
            if (style instanceof BasicFillStyle)
                return new BasicFillStyle((color & 0xFFFFFF) | (((BasicFillStyle) style).getColor() & 0xFF000000));
            return super.modifyStyle(style);
        }
    }

    static final class IconModifier extends StyleModifier {
        private final String iconUri;

        IconModifier(String iconUri) { this.iconUri = iconUri; }

        @Override
        Style modifyStyle(Style style) {
            if (style instanceof IconPointStyle)
                return new IconPointStyle(((IconPointStyle) style).getColor(), iconUri);
            return super.modifyStyle(style);
        }
    }

    /** {@code modifyCompositeStyle}: a new composite when a part changed, else the same one. */
    private static CompositeStyle modifyCompositeStyle(CompositeStyle cs, StyleModifier modifier) {
        final List<Style> styleList = new ArrayList<>();
        boolean modified = false;
        for (int i = 0; i < cs.getNumStyles(); i++) {
            Style s = cs.getStyle(i);
            final Style mod = modifier.modifyStyle(s);
            if (mod != null && mod != s) {
                s = mod;
                modified = true;
            }
            styleList.add(s);
        }
        return modified ? new CompositeStyle(styleList.toArray(new Style[0])) : cs;
    }
}
