package mactak.render;

import com.atakmap.map.elevation.ElevationManager;
import com.atakmap.map.elevation.ElevationSource;
import com.atakmap.map.elevation.ElevationSourceBuilder;
import com.atakmap.map.elevation.ElevationSourceManager;
import com.atakmap.map.layer.control.Controls;
import com.atakmap.map.layer.control.ElevationSourceControl;
import com.atakmap.map.layer.raster.mosaic.MosaicDatabase2;
import com.atakmap.map.layer.raster.osm.OSMUtils;
import com.atakmap.map.layer.raster.tilematrix.TileClient;
import com.atakmap.map.layer.raster.tilematrix.TileMatrix;
import com.atakmap.map.opengl.ElMgrTerrainRenderService;

import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.LinkedList;
import java.util.List;
import java.util.Map;

/**
 * The terrain renderer's elevation (#334), as 5.5's
 * {@code com.atakmap.android.elev.ElevationSourcesHandler.refresh} sets it:
 * every attached source, in z-order, grouped by name, each group wrapped for
 * level of detail ({@link RenderSource}), the groups joined in one
 * {@link ElevationSourceBuilder#cascade cascade} that
 * {@link ElevationSourceControl#setElevationSource} hands the renderer.
 * In a cascade the first source with data wins and the rest only fill its
 * holes, so a terrain tile takes its heights from the same source at every
 * level of detail.
 *
 * <p>Without it the engine's default source mixes them by level of detail:
 * with the bundle's 3DEP and DTED both attached, near tiles took the 3DEP
 * and far tiles the DTED, and the height steps between them were drawn as
 * walls of imagery.
 *
 * <p>The z-order is 5.5's with no Elevation Manager order saved
 * ({@code ElevationSourceDataStore}'s, by {@link SourceTraits}: DSM, tiles,
 * DTED, SRTM, then the rest, each by finest resolution, then name). So DTED
 * comes before a GeoTIFF, which is "the rest": where DTED has data, the
 * terrain is DTED's. macTAK has no Elevation Manager yet, so there is no
 * saved order, no hidden source and no terrain cache
 * ({@code elmgr.terrain-cache.dir} unset), and the sources are refreshed on
 * every attach and detach, as the data store's content-changed event does in
 * 5.5.
 */
final class ElevationSourcesHandler implements ElevationSourceManager.OnSourcesChangedListener {

    private final ElevationSourceControl control;
    /**
     * Not 5.5's: removes the listener when the JVM exits without {@link #stop}.
     * The engine keeps the listener's native forwarder in a static list, whose
     * destructor runs at process exit and calls into a JVM already gone
     * (SIGABRT in CallbackForwarder::~CallbackForwarder). Android never runs
     * those destructors; a macOS process does, on every System.exit.
     */
    private final Thread exitHook = new Thread(this::removeListener, "elevation-sources-exit");

    private ElevationSourcesHandler(ElevationSourceControl control) {
        this.control = control;
    }

    /** Sets the renderer's elevation now and on every attach and detach; null when it has no control. */
    static ElevationSourcesHandler start(ElevationSourceControl control) {
        if (control == null) return null;
        final ElevationSourcesHandler handler = new ElevationSourcesHandler(control);
        ElevationSourceManager.addOnSourcesChangedListener(handler);
        Runtime.getRuntime().addShutdownHook(handler.exitHook);
        handler.refresh();
        return handler;
    }

    /** 5.5's onDestroyImpl: the renderer back on its default, before the sources are detached. */
    void stop() {
        try {
            Runtime.getRuntime().removeShutdownHook(exitHook);
        } catch (IllegalStateException shuttingDown) {
            // the hook is running or has run: it removes the listener
        }
        removeListener();
        control.setElevationSource(null);
    }

    private void removeListener() {
        ElevationSourceManager.removeOnSourcesChangedListener(this);
    }

    @Override
    public void onSourceAttached(ElevationSource source) {
        refresh();
    }

    @Override
    public void onSourceDetached(ElevationSource source) {
        refresh();
    }

    private synchronized void refresh() {
        final List<ElevationSource> sources = new LinkedList<>();
        ElevationSourceManager.getSources(sources);

        final Map<String, Integer> zOrder = zOrder(sources);
        sources.sort((a, b) -> {
            final Integer az = zOrder.get(a.getName());
            final Integer bz = zOrder.get(b.getName());
            if (az != null && bz == null)
                return -1;
            else if (az == null && bz != null)
                return 1;
            else if (az != null && az.intValue() != bz.intValue())
                return az - bz;
            final int namecmp = a.getName().compareToIgnoreCase(b.getName());
            if (namecmp != 0)
                return namecmp;
            return a.hashCode() - b.hashCode();
        });

        final Map<String, RenderSource> renderSources = new LinkedHashMap<>();
        for (ElevationSource source : sources)
            renderSources.computeIfAbsent(source.getName(), n -> new RenderSource()).append(source);

        final ArrayList<ElevationSource> cascade = new ArrayList<>(renderSources.size());
        for (RenderSource renderSource : renderSources.values())
            cascade.add(renderSource.get());
        control.setElevationSource(ElevationSourceBuilder.cascade("Elevation", cascade.toArray(new ElevationSource[0])));
    }

    /**
     * ElevationSourceDataStore's order with nothing saved: the sources sorted
     * by their names' {@link SourceTraits}, each name's position its first
     * place in that order.
     */
    private static Map<String, Integer> zOrder(Collection<ElevationSource> sources) {
        final Map<String, SourceTraits> traits = new HashMap<>();
        for (ElevationSource source : sources) {
            final SourceTraits st = traits.get(source.getName());
            if (st == null)
                traits.put(source.getName(), new SourceTraits(source));
            else
                st.append(source);
        }
        final List<ElevationSource> sorted = new ArrayList<>(sources);
        sorted.sort((a, b) -> traits.get(a.getName()).compareTo(traits.get(b.getName())));
        final Map<String, Integer> zOrder = new HashMap<>();
        int z = 0;
        for (ElevationSource source : sorted)
            if (!zOrder.containsKey(source.getName()))
                zOrder.put(source.getName(), z++);
        return zOrder;
    }

    /** 5.5's ElevationSourcesHandler.RenderSource: one name's sources, as the renderer reads them. */
    private static final class RenderSource {
        private final Collection<ElevationSource> sources = new LinkedList<>();
        private SourceTraits traits;

        void append(ElevationSource source) {
            sources.add(source);
            if (traits == null)
                traits = new SourceTraits(source);
            else
                traits.append(source);
        }

        ElevationSource get() {
            ElevationSource source = ElevationSourceBuilder.multiplex(traits.name, sources.toArray(new ElevationSource[0]));
            if (traits.category != SourceTraits.Category.Tiles) {
                // no terrain cache: macTAK sets no elmgr.terrain-cache.dir
                final ArrayList<ElevationSource> lods = new ArrayList<>();
                if (traits.category == SourceTraits.Category.DTED) {
                    // elmgr.lores-dted-enabled: on, as 5.5 leaves it
                    final ElevationSource loresel = ElMgrTerrainRenderService.createDefaultLoResElevationSource();
                    if (loresel != null) {
                        lods.add(ElevationSourceBuilder.constrainResolution(loresel,
                                Double.NaN,
                                OSMUtils.mapnikTileResolution(5)));
                    }
                    lods.add(ElevationSourceBuilder.constrainResolution(
                            new ElevationSourceBuilder.CLOD(source)
                                    .setStrategy(ElevationManager.HeightmapStrategy.LowFillHoles)
                                    .setPointSampler(true)
                                    .enableCaching(null, 0, true)
                                    .build(),
                            OSMUtils.mapnikTileResolution(6),
                            OSMUtils.mapnikTileResolution(7)));
                }
                final ElevationSource resConstrained = ElevationSourceBuilder.constrainResolution(
                        new ElevationSourceBuilder.CLOD(source)
                                .setStrategy(ElevationManager.HeightmapStrategy.HighestResolution)
                                .setPointSampler(false)
                                .enableCaching(null, 0, false)
                                .build(),
                        OSMUtils.mapnikTileResolution(8),
                        Double.NaN);
                if (lods.isEmpty()) {
                    source = resConstrained;
                } else {
                    lods.add(resConstrained);
                    source = ElevationSourceBuilder.multiplex(source.getName(), lods.toArray(new ElevationSource[0]));
                }
            }
            return source;
        }
    }

    /** 5.5's ElevationSourceDataStore.SourceTraits: a name's category and finest resolution. */
    static final class SourceTraits implements Comparable<SourceTraits> {
        enum Category {
            DSM,
            Tiles,
            DTED,
            SRTM,
            Unknown,
        }

        boolean streaming;
        double maxResolution;
        Category category;
        final String name;

        SourceTraits(ElevationSource source) {
            name = source.getName();
            category = Category.Unknown;
            if (source.getName().equals("DTED")) {
                category = Category.DTED;
                maxResolution = 30d;
            } else if (source.getName().equals("SRTM")) {
                category = Category.SRTM;
                maxResolution = 30d;
            } else if (source.getName().equals("Surface Models")) {
                category = Category.DSM;
            } else if (source instanceof Controls controls) {
                final TileMatrix tiles = controls.getControl(TileMatrix.class);
                final MosaicDatabase2 mosaicdb = controls.getControl(MosaicDatabase2.class);
                if (tiles != null) {
                    streaming = (tiles instanceof TileClient);
                    category = Category.Tiles;
                    final TileMatrix.ZoomLevel[] zoomLevels = tiles.getZoomLevel();
                    maxResolution = zoomLevels[zoomLevels.length - 1].resolution;
                } else if (mosaicdb != null) {
                    if (mosaicdb.getType().equals("dsm"))
                        category = Category.DSM;
                }
            }
        }

        boolean append(ElevationSource source) {
            if (!source.getName().equals(name))
                return false;
            final SourceTraits other = new SourceTraits(source);
            streaming |= other.streaming;
            if (Double.isNaN(maxResolution)
                    || (!Double.isNaN(other.maxResolution) && other.maxResolution < maxResolution))
                maxResolution = other.maxResolution;
            return true;
        }

        @Override
        public int compareTo(SourceTraits other) {
            if ((category.ordinal() - other.category.ordinal()) != 0)
                return (category.ordinal() - other.category.ordinal());
            if (category == Category.Tiles && streaming != other.streaming)
                return streaming ? 1 : -1;
            else if (!Double.isNaN(maxResolution) && !Double.isNaN(other.maxResolution))
                return Double.compare(maxResolution, other.maxResolution);
            else if (Double.isNaN(maxResolution) && !Double.isNaN(other.maxResolution))
                return 1;
            else if (!Double.isNaN(maxResolution) && Double.isNaN(other.maxResolution))
                return -1;
            return name.compareToIgnoreCase(other.name);
        }
    }
}
