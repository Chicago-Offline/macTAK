package mactak.engine;

import mactak.render.WindowApp;

/**
 * The narrow facade the Swift app calls over JNI (G3; the hybrid engine
 * decision in {@code docs/atak-feature-coverage.md} §The app-layer decision).
 * Every call is non-blocking and made on the AppKit main thread; the render
 * thread does the work.
 *
 * <p>v0 (G3.0) is the map window's life cycle, delegated to
 * {@link WindowApp}, which keeps the render thread, the gates and the frame
 * log. Later milestones add map items (engine features written in batches),
 * layers and coordinate conversions here, so that Swift never needs to
 * reach past this class.
 */
public final class EngineBridge {

    /** {@link WindowApp}'s phases, for the host's poll. */
    public static final int PHASE_RENDERING = WindowApp.PHASE_RENDERING;
    public static final int PHASE_FRAME_DONE = WindowApp.PHASE_FRAME_DONE;
    public static final int PHASE_EXITED = WindowApp.PHASE_EXITED;

    private EngineBridge() { }

    /**
     * Start the render thread on the host's {@code CAMetalLayer} and return.
     *
     * @param layerPtr the {@code CAMetalLayer*}, opaque here
     * @param w h      surface size in pixels (points x backing scale)
     * @param dpi      72 x the backing scale
     */
    public static void start(long layerPtr, int w, int h, double dpi, MapConfig config) {
        if (config == null) throw new IllegalArgumentException("EngineBridge.start: null MapConfig");
        WindowApp.start(layerPtr, w, h, dpi, config);
    }

    /** The render thread's phase: {@code PHASE_*}. */
    public static int pollStatus() { return WindowApp.pollStatus(); }

    /** The final exit code, once the phase is {@link #PHASE_EXITED}. */
    public static int exitCode() { return WindowApp.exitCode(); }

    /** Ask the render thread to tear down; poll for {@link #PHASE_EXITED}. */
    public static void stop() { WindowApp.stop(); }

    /** The layer's drawable is now {@code w x h} pixels at {@code dpi}. */
    public static void resize(int w, int h, double dpi) { WindowApp.resize(w, h, dpi); }

    /** The window's occlusion state; rendering pauses while hidden. */
    public static void setVisible(boolean visible) { WindowApp.setVisible(visible); }

    /** One input event in surface pixels from the upper left (InputBridge's kinds). */
    public static void input(int kind, float x, float y, float dx, float dy, double amount) {
        WindowApp.input(kind, x, y, dx, dy, amount);
    }

    /** Centre the map on (lat, lon), animated (G3.6b). */
    public static void panTo(double lat, double lon) { WindowApp.panTo(lat, lon); }

    /**
     * Add or move a marker (G3.7b): {@code hae} NaN draws it at 0,
     * {@code rotation} NaN leaves the icon upright, {@code label} null draws
     * none. Dropped until {@link #markersReady()}.
     */
    public static void putMarker(String uid, double lat, double lon, double hae,
                                 String iconUri, int color, int width, int height, double rotation, String label) {
        WindowApp.putMarker(uid, lat, lon, hae, iconUri, color, width, height, rotation, label);
    }

    /** The self marker's icon in these colours, as 5.5 builds it ({@code base64://}). */
    public static String selfIconUri(int fill, int stroke) { return mactak.render.SelfIcon.uri(fill, stroke); }

    /**
     * The Overlay Manager's GoTo (G3.11b): fit {@code latLons} (lat, lon
     * pairs) in the view as 5.5's MapTouchController.goTo does, a Marker
     * into 1/18th of it, and focus a point item.
     */
    public static void goTo(double[] latLons, double altitude, boolean marker, boolean point) {
        WindowApp.goTo(latLons, altitude, marker, point);
    }

    /** Remove a marker. */
    public static void removeMarker(String uid) { WindowApp.removeMarker(uid); }

    /**
     * Add or move a line (G3.8b): {@code latLons} is lat, lon pairs, two or
     * more points; {@code color} ARGB; {@code width} pixels; {@code style}
     * 5.5's basic line style (G3.10b, MapMarkers.STYLE_*); {@code arrow}
     * puts an arrow head at the last point; {@code label} null draws none.
     * {@link #removeMarker} removes it. Dropped until {@link #markersReady()}.
     */
    public static void putLine(String uid, double[] latLons, int color, float width, int style, boolean arrow,
                               String label) {
        WindowApp.putLine(uid, latLons, color, width, style, arrow, label);
    }

    /** The ground under a pixel (upper-left origin): {lat, lon, hae (NaN if unknown)}, or null. */
    public static double[] groundAt(float x, float y) { return WindowApp.groundAt(x, y); }

    /** Where the altitude at (lat, lon) comes from: "DTED1", say, or "???" without elevation data. */
    public static String altitudeSource(double lat, double lon) { return WindowApp.altitudeSource(lat, lon); }

    /**
     * The view as 5.5's FOVFilter.MapState reads it (G3.11b): the corners
     * UL, UR, LR, LL and the centre as lat, lon pairs (NaN off the world),
     * then 1 when the map scrolls continuously; null before the first frame.
     */
    public static double[] viewState() { return WindowApp.viewState(); }

    /** An asset's bytes ("icons/x.png" for asset://icons/x.png), or null (G3.11b: the Overlay Manager's icons). */
    public static byte[] asset(String path) { return WindowApp.asset(path); }

    /**
     * An http(s) icon's PNG bytes, as 5.5's {@code ATAKUtilities.setIcon}
     * loads one for a list row (G4.2c1), {@link
     * mactak.render.RemoteIcons#icon}: empty on the first ask, which starts
     * the load; the bytes, loaded again, on each ask once loaded; null
     * otherwise.
     */
    public static byte[] remoteIcon(String uri) { return WindowApp.remoteIcon(uri); }

    /**
     * A zip entry's bytes, for a {@code zip://ARCHIVE!/ENTRY} icon URI (G4.2c1:
     * a KMZ's own icons in the Overlay Manager's feature rows), as 5.5's
     * {@code GLBitmapLoader.ZipBitmapLoaderSpi.openStream} reads one: the
     * URI's path split at its '!', the entry after "!/", read whole. Null
     * when it isn't such a URI, or the archive or entry isn't there. Local
     * files only: nothing is fetched.
     */
    public static byte[] zipEntry(String uri) {
        if (uri == null || !uri.startsWith("zip:")) return null;
        String path;
        try {
            path = new java.net.URI(uri).getPath();
        } catch (java.net.URISyntaxException e) {
            path = uri.substring(uri.startsWith("zip://") ? "zip://".length() : "zip:".length());
        }
        if (path == null) return null;
        final int bang = path.indexOf('!');
        if (bang < 0 || path.length() < bang + 2) return null;
        try (java.util.zip.ZipFile zip = new java.util.zip.ZipFile(path.substring(0, bang))) {
            final java.util.zip.ZipEntry entry = zip.getEntry(path.substring(bang + 2));
            if (entry == null) return null;
            try (java.io.InputStream in = zip.getInputStream(entry)) {
                return in.readAllBytes();
            }
        } catch (java.io.IOException | RuntimeException e) {
            return null;
        }
    }

    /** The Metadata tab's base URL (5.5's {@code loadDataWithBaseURL}). */
    public static final String METADATA_BASE = "file:///android_asset/";

    /**
     * A request of a feature's Metadata tab (G4.2c2), as 5.5's
     * {@code FeaturesDetailsDropdownReceiver.shouldInterceptRequest}
     * answers one: under {@link #METADATA_BASE}, the entry of that path in
     * the feature's file read as a zip ({@code ZipVirtualFile}), its file
     * name sanitized first. Null, as 5.5 returns, when the request isn't
     * under the base, the feature has no file, or the file or entry can't be
     * read: the web view then loads the URL itself, the app's own asset.
     */
    public static byte[] metadataEntry(String file, String url) {
        if (url == null || !url.startsWith(METADATA_BASE) || file == null) return null;
        final String fName = com.atakmap.coremap.filesystem.FileSystemUtils.sanitizeWithSpacesAndSlashes(file);
        final String entry = url.replaceAll(METADATA_BASE, "");
        try (java.io.InputStream in = new com.atakmap.io.ZipVirtualFile(fName, entry).openStream()) {
            return in.readAllBytes();
        } catch (Exception e) {   // 5.5: "general exception occurred"
            return null;
        }
    }

    /** The marker within {@code radius} pixels of a pixel (upper-left origin), or null. */
    public static String markerAt(float x, float y, float radius) { return WindowApp.markerAt(x, y, radius); }

    /**
     * The feature under a surface pixel (G4.2c2: a click on the map, as
     * 5.5's FeatureDataStoreDeepMapItemQuery hit-tests it): "geopackage" and
     * its file's path, or "overlays" and "", then the feature's row and its
     * details (title, HTML, remarks, feature set, source file, editable);
     * null for none.
     */
    public static String[] featureAt(float x, float y) { return WindowApp.featureAt(x, y); }

    /** A feature's label on the map, by its store and id (G4.2c2, 5.5's label toggle). */
    public static void setFeatureLabelVisible(String geoPackage, long fid, boolean visible) {
        WindowApp.setFeatureLabelVisible(geoPackage, fid, visible);
    }

    /** A feature's details by its store ("" for the file overlays', else the GeoPackage's path) and id. */
    public static String[] featureDetails(String geoPackage, long fid) {
        return WindowApp.featureDetails(geoPackage, fid);
    }

    /**
     * Parse a file into the file overlays' store, or refresh it (G4.1a): 5.5's
     * {@code SpatialDbContentSource.processFile}. {@code hint} names the
     * provider ("ogr", "falconview", "MVT"). The work runs off the render
     * thread; {@link #overlays} shows it once done.
     */
    public static void addOverlay(String path, String hint) { WindowApp.addOverlay(path, hint); }

    /**
     * Import a file into the file overlays' store (G4.1c): 5.5's
     * {@code SpatialDbContentSource.importData}. A file the store has is
     * dropped first and keeps its visibility; {@code hide} hides the new
     * features too. {@link #overlayResults} says how it went.
     */
    public static void importOverlay(String path, String hint, boolean hide) {
        WindowApp.importOverlay(path, hint, hide);
    }

    /** Drop a file from the file overlays' store (G4.1a). */
    public static void removeOverlay(String path) { WindowApp.removeOverlay(path); }

    /**
     * Show or hide a file's folder, {@code trail} its folders from the root
     * down, or the whole file when {@code trail} is null (G4.1c, G4.2c).
     */
    public static void setOverlayVisible(String path, String[] trail, boolean visible) {
        WindowApp.setOverlayVisible(path, trail, visible);
    }

    /**
     * A folder's rows (G4.2c), 13 fields each: its folders, then its own
     * features, by distance from (lat, lon) or by name when lat is NaN
     * ({@code FeatureSetHierarchyListItem.getChildAt}); null until the store
     * opens. A folder: "folder", name, uid, shown "1"/"0", child count,
     * descendant count, then empty fields. A feature: "feature", name, id,
     * shown "1"/"0" (or "" with no eye), icon URI, ARGB colour, "1" for a
     * point, minX, minY, maxX, maxY, a point's altitude HAE ("NaN"), "1"
     * when it can be deleted.
     */
    public static String[] overlayChildren(String path, String[] trail, double lat, double lon) {
        return WindowApp.overlayChildren(path, trail, lat, lon);
    }

    /**
     * A content source's search (G4.2c, {@code FeatureDataStoreHierarchyListItem.find}):
     * the features of {@code type} named like {@code terms}, in the box (NaN:
     * none), as {@link #overlayChildren}'s feature rows; null until the store opens.
     */
    public static String[] findOverlayFeatures(String type, String terms, double west, double south, double east,
                                               double north) {
        return WindowApp.findOverlayFeatures(type, terms, west, south, east, north);
    }

    /** A feature row's eye in the file overlays' store (G4.2c). */
    public static void setOverlayFeatureVisible(long fid, boolean visible) {
        WindowApp.setOverlayFeatureVisible(fid, visible);
    }

    /** A feature row's delete in the file overlays' store (G4.2c). */
    public static void deleteOverlayFeature(long fid) { WindowApp.deleteOverlayFeature(fid); }

    /**
     * Opens a style editor on the file overlays' store (G4.2c3): the
     * {@code spec} items as {@code OverlayStore.editRequests} reads them;
     * its id and state, or empty when it can't open. Main thread.
     */
    public static String[] featureEditOpen(String[] spec) { return WindowApp.featureEditOpen(spec); }

    /** A change in style editor {@code id} (G4.2c3); its state after, empty once closed. */
    public static String[] featureEditChange(int id, String what, String value) {
        return WindowApp.featureEditChange(id, what, value);
    }

    /** Style editor {@code id} closed (G4.2c3). */
    public static void featureEditClose(int id) { WindowApp.featureEditClose(id); }

    /** One of 5.5's drawables by name as PNG bytes (G4.2c3), or null. */
    public static byte[] drawable(String name) { return WindowApp.drawable(name); }

    /** What the overlay worker has done since the last call: kind, path, "1" or "0", ... (G4.1c). */
    public static String[] overlayResults() { return WindowApp.overlayResults(); }

    /** The file overlays' store: path, type, path, type ...; null until it opens (G4.1a). */
    public static String[] overlays() { return WindowApp.overlays(); }

    /**
     * Import a GeoPackage (G4.2b): 5.5's {@code GeoPackageImporter.importData},
     * its own layer and catalog rather than the overlays' store; {@code hide}
     * hides it afterwards (HIDE_FILE). {@link #geoPackageResults} gives the
     * result.
     */
    public static void importGeoPackage(String path, boolean hide) { WindowApp.importGeoPackage(path, hide); }

    /** Drop a GeoPackage's layer and catalog row: {@code GeoPackageImporter.deleteData} (G4.2b). */
    public static void deleteGeoPackage(String path) { WindowApp.deleteGeoPackage(path); }

    /**
     * Show or hide a GeoPackage's folder, {@code trail} its folders from the
     * root down, or the whole file when {@code trail} is null (G4.2b, G4.2c).
     */
    public static void setGeoPackageVisible(String path, String[] trail, boolean visible) {
        WindowApp.setGeoPackageVisible(path, trail, visible);
    }

    /** A GeoPackage folder's rows, as {@link #overlayChildren}'s (G4.2c). */
    public static String[] geoPackageChildren(String path, String[] trail, double lat, double lon) {
        return WindowApp.geoPackageChildren(path, trail, lat, lon);
    }

    /** A GeoPackage list's search, as {@link #findOverlayFeatures} with no type (G4.2c). */
    public static String[] findGeoPackageFeatures(String path, String terms, double west, double south, double east,
                                                  double north) {
        return WindowApp.findGeoPackageFeatures(path, terms, west, south, east, north);
    }

    /** The GeoPackage imports done since the last call: path, "SUCCESS"/"IGNORE"/"FAILURE", ... (G4.2b). */
    public static String[] geoPackageResults() { return WindowApp.geoPackageResults(); }

    /**
     * The "Geopackage" overlay's rows (G4.2b), as {@link #overlayRoots}'s:
     * one per root folder of each file's layer, the type "gpkg", no bounds;
     * null until the layers open.
     */
    public static String[] geoPackageRoots(double west, double south, double east, double north) {
        return WindowApp.geoPackageRoots(west, south, east, north);
    }

    /** A GeoPackage's content handler bounds "minX,minY,maxX,maxY", or null with none (G4.2b). */
    public static String geoPackageBounds(String path) { return WindowApp.geoPackageBounds(path); }

    /**
     * The KMZ resolver's last check (G4.2a): 5.5's {@code ogr.Open(path,
     * false)} and its driver's name, or null when OGR can't open the path.
     * GDAL is kept offline here as everywhere (keepOffline).
     */
    public static String ogrDriverName(String path) {
        org.gdal.ogr.DataSource dataSource = null;
        try {
            dataSource = org.gdal.ogr.ogr.Open(path, false);
            if (dataSource == null) return null;
            final org.gdal.ogr.Driver driver = dataSource.GetDriver();
            return driver == null ? null : driver.GetName();
        } catch (Throwable t) {
            System.err.println("EngineBridge: Error occurred testing KMZ file: " + t);
            return null;
        } finally {
            if (dataSource != null) dataSource.delete();
        }
    }

    /**
     * The FalconView resolvers' check (G4.3): 5.5's {@code
     * MsAccessDatabaseFactory.createDatabase(file)} and a first row from
     * {@code select * from TABLE} ("Main" for a DRW, "Points" for an LPT).
     * False when the file is missing or isn't an Access database. 5.5
     * catches nothing there, so a failed open or query throws out of
     * {@code match}; here it is logged and answers no match, since a throw
     * can't cross the JNI call.
     */
    public static boolean msAccessHasRows(String path, String table) {
        final java.io.File file = new java.io.File(path);
        if (!file.exists()) {
            System.err.println("EngineBridge: Access database does not exist: " + path);
            return false;
        }
        com.atakmap.database.DatabaseIface database = null;
        com.atakmap.database.CursorIface cursor = null;
        try {
            database = com.atakmap.map.formats.msaccess.MsAccessDatabaseFactory.createDatabase(file);
            if (database == null) return false;
            cursor = database.query("select * from " + table, null);
            return cursor != null && cursor.moveToNext();
        } catch (Throwable t) {
            System.err.println("EngineBridge: Error occurred reading " + table + " from " + path + ": " + t);
            return false;
        } finally {
            if (cursor != null) cursor.close();
            if (database != null) database.close();
        }
    }

    /**
     * The MVT resolvers' check (G4.4b): whether 5.5's {@code
     * FeatureDataSourceContentFactory.parse(file, hint)} gives content.
     * 5.5 catches any throw there and answers no match; so does this. With
     * the hint "MVT" it is false in 5.5 and here alike: neither registers a
     * provider by that name (dev/g4/NOTES.md §G4.4b as built).
     */
    public static boolean featureContentParses(String path, String hint) {
        com.atakmap.map.layer.feature.FeatureDataSource.Content content = null;
        try {
            content = com.atakmap.map.layer.feature.FeatureDataSourceContentFactory
                    .parse(new java.io.File(path), hint);
            return content != null;
        } catch (Throwable t) {
            return false;
        } finally {
            if (content != null) content.close();
        }
    }

    /**
     * The File Overlays rows, eight fields each: path, type, root folder,
     * shown ("1"/"0"), child count, descendant count, the file's bounds
     * "minX,minY,maxX,maxY" or "", and whether a feature meets the box west,
     * south, east, north ("1"/"0"; a NaN box meets everything); null until
     * the store opens (G4.1c).
     */
    public static String[] overlayRoots(double west, double south, double east, double north) {
        return WindowApp.overlayRoots(west, south, east, north);
    }

    /** Whether the map takes markers yet; the host resends them all once it does. */
    public static boolean markersReady() { return WindowApp.markersReady(); }

    /** A MIL-STD-2525 point symbol as PNG, or null (G3.7, {@link Symbols}). */
    public static byte[] symbolPng(String code) { return Symbols.renderPng(code); }

    /** Whether {@link #symbolPng} draws {@code code}. */
    public static boolean canRenderSymbol(String code) { return Symbols.canRender(code); }
}
