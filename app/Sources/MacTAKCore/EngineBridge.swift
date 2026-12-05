// EngineBridge.swift — the Swift side of the engine facade (G3.0).
//
// Swift reaches the engine only through mactak.engine.EngineBridge's
// statics (dev/g2/render/src/mactak/engine): the hybrid, JVM-first engine
// decision (docs/atak-feature-coverage.md §The app-layer decision). v0 is the
// map window's life cycle; map items, layers and coordinates come later.
//
// Every call is quick and non-blocking on the Java side, and must be made on
// the main thread (JNI.swift). A Java exception from a call after start is a
// broken contract between the two halves, not a runtime condition, so it
// goes to `onFailure` rather than through `throws`.

import CJavaBoot
import Darwin
import QuartzCore

/// The map window's starting configuration: mactak.engine.MapConfig.
public struct MapConfig {
    // the engine and ANGLE
    public var libs: [String] = []
    public var egl = ""
    public var gles = ""
    // data
    public var layers: [String] = []
    public var basemaps: [String] = []
    public var elevations: [String] = []
    public var layerDb: String?
    /// The app's ATAK directory: the file overlays' store opens under it (G4.1a).
    public var atakDir: String?
    // camera: NaN frames on the content bounds
    public var res = Double.nan
    public var atLat = Double.nan
    public var atLon = Double.nan
    // the first-frame gate
    public var frames = 5
    public var settleMs: Int64 = 3000
    public var out: String?
    /// The first frame must show the attached data (the gates); the app sets false.
    public var contentGate = true
    // the G2 gates' scripted live phase (0 / off for the app)
    public var liveMs: Int64 = 0
    public var expectResizes = 0
    public var frameLog: String?
    public var scriptedPan = true
    public var gestureKinds: Int32 = 0

    public init() { }
}

/// InputBridge's gesture kinds (mactak.render.InputBridge), sent across JNI.
public enum Gesture: Int32 {
    case drag = 0, scroll, wheel, magnify, rotate, optionDrag, doubleClick
    public var bit: Int32 { 1 << rawValue }
}

public final class EngineBridge {
    public enum Phase: Int32 { case rendering = 0, frameDone = 1, exited = 2 }

    private let jni: JNI
    private let cls: jclass
    private let configCls: jclass
    private let configCtor: jmethodID
    private let midStart, midPoll, midExit, midStop, midResize, midVisible, midInput, midPanTo: jmethodID
    private let midSymbolPng, midCanRenderSymbol: jmethodID
    private let midPutMarker, midRemoveMarker, midMarkersReady, midSelfIconUri: jmethodID
    private let midPutLine, midGroundAt, midMarkerAt, midAltitudeSource: jmethodID
    private let midViewState, midAsset, midGoTo, midZipEntry, midRemoteIcon, midMetadataEntry: jmethodID
    private let midAddOverlay, midRemoveOverlay, midOverlays: jmethodID
    private let midImportOverlay, midSetOverlayVisible, midOverlayResults, midOverlayRoots: jmethodID
    private let midOgrDriverName, midMsAccessHasRows, midFeatureContentParses: jmethodID
    private let midImportGeoPackage, midDeleteGeoPackage, midSetGeoPackageVisible: jmethodID
    private let midGeoPackageResults, midGeoPackageRoots, midGeoPackageBounds: jmethodID
    private let midOverlayChildren, midFindOverlayFeatures, midSetOverlayFeatureVisible: jmethodID
    private let midDeleteOverlayFeature, midGeoPackageChildren, midFindGeoPackageFeatures: jmethodID
    private let midFeatureAt, midFeatureDetails, midSetFeatureLabelVisible: jmethodID
    private let midFeatureEditOpen, midFeatureEditChange, midFeatureEditClose, midDrawable: jmethodID
    /// Called when a call across JNI raises; defaults to printing and exit(2).
    public var onFailure: (String) -> Never = { msg in
        fputs("EngineBridge: \(msg)\n", stderr)
        exit(2)
    }

    public init(jni: JNI) throws {
        self.jni = jni
        cls = try jni.findClass("mactak/engine/EngineBridge")
        configCls = try jni.findClass("mactak/engine/MapConfig")
        configCtor = try jni.method(configCls, "<init>", "()V")
        midStart = try jni.staticMethod(cls, "start", "(JIIDLmactak/engine/MapConfig;)V")
        midPoll = try jni.staticMethod(cls, "pollStatus", "()I")
        midExit = try jni.staticMethod(cls, "exitCode", "()I")
        midStop = try jni.staticMethod(cls, "stop", "()V")
        midResize = try jni.staticMethod(cls, "resize", "(IID)V")
        midVisible = try jni.staticMethod(cls, "setVisible", "(Z)V")
        midInput = try jni.staticMethod(cls, "input", "(IFFFFD)V")
        midPanTo = try jni.staticMethod(cls, "panTo", "(DD)V")
        midSymbolPng = try jni.staticMethod(cls, "symbolPng", "(Ljava/lang/String;)[B")
        midCanRenderSymbol = try jni.staticMethod(cls, "canRenderSymbol", "(Ljava/lang/String;)Z")
        midPutMarker = try jni.staticMethod(cls, "putMarker",
                                            "(Ljava/lang/String;DDDLjava/lang/String;IIIDLjava/lang/String;)V")
        midRemoveMarker = try jni.staticMethod(cls, "removeMarker", "(Ljava/lang/String;)V")
        midMarkersReady = try jni.staticMethod(cls, "markersReady", "()Z")
        midSelfIconUri = try jni.staticMethod(cls, "selfIconUri", "(II)Ljava/lang/String;")
        midPutLine = try jni.staticMethod(cls, "putLine", "(Ljava/lang/String;[DIFIZLjava/lang/String;)V")
        midGroundAt = try jni.staticMethod(cls, "groundAt", "(FF)[D")
        midMarkerAt = try jni.staticMethod(cls, "markerAt", "(FFF)Ljava/lang/String;")
        midAltitudeSource = try jni.staticMethod(cls, "altitudeSource", "(DD)Ljava/lang/String;")
        midViewState = try jni.staticMethod(cls, "viewState", "()[D")
        midAsset = try jni.staticMethod(cls, "asset", "(Ljava/lang/String;)[B")
        midZipEntry = try jni.staticMethod(cls, "zipEntry", "(Ljava/lang/String;)[B")
        midRemoteIcon = try jni.staticMethod(cls, "remoteIcon", "(Ljava/lang/String;)[B")
        midMetadataEntry = try jni.staticMethod(cls, "metadataEntry", "(Ljava/lang/String;Ljava/lang/String;)[B")
        midGoTo = try jni.staticMethod(cls, "goTo", "([DDZZ)V")
        midAddOverlay = try jni.staticMethod(cls, "addOverlay", "(Ljava/lang/String;Ljava/lang/String;)V")
        midRemoveOverlay = try jni.staticMethod(cls, "removeOverlay", "(Ljava/lang/String;)V")
        midOverlays = try jni.staticMethod(cls, "overlays", "()[Ljava/lang/String;")
        midImportOverlay = try jni.staticMethod(cls, "importOverlay", "(Ljava/lang/String;Ljava/lang/String;Z)V")
        midSetOverlayVisible = try jni.staticMethod(cls, "setOverlayVisible",
                                                    "(Ljava/lang/String;[Ljava/lang/String;Z)V")
        midOverlayResults = try jni.staticMethod(cls, "overlayResults", "()[Ljava/lang/String;")
        midOverlayRoots = try jni.staticMethod(cls, "overlayRoots", "(DDDD)[Ljava/lang/String;")
        midOgrDriverName = try jni.staticMethod(cls, "ogrDriverName", "(Ljava/lang/String;)Ljava/lang/String;")
        midMsAccessHasRows = try jni.staticMethod(cls, "msAccessHasRows", "(Ljava/lang/String;Ljava/lang/String;)Z")
        midFeatureContentParses = try jni.staticMethod(cls, "featureContentParses",
                                                       "(Ljava/lang/String;Ljava/lang/String;)Z")
        midImportGeoPackage = try jni.staticMethod(cls, "importGeoPackage", "(Ljava/lang/String;Z)V")
        midDeleteGeoPackage = try jni.staticMethod(cls, "deleteGeoPackage", "(Ljava/lang/String;)V")
        midSetGeoPackageVisible = try jni.staticMethod(cls, "setGeoPackageVisible",
                                                       "(Ljava/lang/String;[Ljava/lang/String;Z)V")
        midGeoPackageResults = try jni.staticMethod(cls, "geoPackageResults", "()[Ljava/lang/String;")
        midGeoPackageRoots = try jni.staticMethod(cls, "geoPackageRoots", "(DDDD)[Ljava/lang/String;")
        midGeoPackageBounds = try jni.staticMethod(cls, "geoPackageBounds", "(Ljava/lang/String;)Ljava/lang/String;")
        midOverlayChildren = try jni.staticMethod(cls, "overlayChildren",
                                                  "(Ljava/lang/String;[Ljava/lang/String;DD)[Ljava/lang/String;")
        midFindOverlayFeatures = try jni.staticMethod(cls, "findOverlayFeatures",
                                                      "(Ljava/lang/String;Ljava/lang/String;DDDD)[Ljava/lang/String;")
        midSetOverlayFeatureVisible = try jni.staticMethod(cls, "setOverlayFeatureVisible", "(JZ)V")
        midDeleteOverlayFeature = try jni.staticMethod(cls, "deleteOverlayFeature", "(J)V")
        midGeoPackageChildren = try jni.staticMethod(cls, "geoPackageChildren",
                                                     "(Ljava/lang/String;[Ljava/lang/String;DD)[Ljava/lang/String;")
        midFindGeoPackageFeatures = try jni.staticMethod(cls, "findGeoPackageFeatures",
                                                         "(Ljava/lang/String;Ljava/lang/String;DDDD)[Ljava/lang/String;")
        midFeatureAt = try jni.staticMethod(cls, "featureAt", "(FF)[Ljava/lang/String;")
        midFeatureDetails = try jni.staticMethod(cls, "featureDetails", "(Ljava/lang/String;J)[Ljava/lang/String;")
        midSetFeatureLabelVisible = try jni.staticMethod(cls, "setFeatureLabelVisible", "(Ljava/lang/String;JZ)V")
        midFeatureEditOpen = try jni.staticMethod(cls, "featureEditOpen", "([Ljava/lang/String;)[Ljava/lang/String;")
        midFeatureEditChange = try jni.staticMethod(cls, "featureEditChange",
                                                    "(ILjava/lang/String;Ljava/lang/String;)[Ljava/lang/String;")
        midFeatureEditClose = try jni.staticMethod(cls, "featureEditClose", "(I)V")
        midDrawable = try jni.staticMethod(cls, "drawable", "(Ljava/lang/String;)[B")
    }

    /// Start the render thread on `layer` (w x h pixels at dpi) and return.
    /// The layer crosses as an opaque jlong; Java never dereferences it (the
    /// engine's createWindowSurface does). The caller keeps the layer alive.
    public func start(layer: CAMetalLayer, width: Int, height: Int, dpi: Double, config c: MapConfig) throws {
        let obj = try jni.newObject(configCls, configCtor)
        for (name, value) in Self.javaFields(of: c) {
            switch value {
            case .string(let v): try jni.set(obj, configCls, name, string: v)
            case .strings(let v): try jni.set(obj, configCls, name, strings: v)
            case .double(let v): try jni.set(obj, configCls, name, double: v)
            case .int(let v): try jni.set(obj, configCls, name, int: v)
            case .long(let v): try jni.set(obj, configCls, name, long: v)
            case .bool(let v): try jni.set(obj, configCls, name, bool: v)
            }
        }

        let ptr = UInt(bitPattern: Unmanaged.passUnretained(layer).toOpaque())
        var a = [jvalue](repeating: jvalue(), count: 5)
        a[0].j = jlong(bitPattern: ptr)
        a[1].i = jint(width)
        a[2].i = jint(height)
        a[3].d = jdouble(dpi)
        a[4].l = obj
        try jni.callStaticVoid(cls, midStart, a)
    }

    /// A value for one field of mactak.engine.MapConfig.
    enum FieldValue {
        case string(String?), strings([String]), double(Double), int(Int), long(Int64), bool(Bool)
    }

    /// Every MapConfig field, by its Java name. MacTAKCoreTests checks the
    /// names against MapConfig.java, so a field added on one side only fails
    /// the build's tests instead of silently keeping its Java default.
    static func javaFields(of c: MapConfig) -> [(String, FieldValue)] {
        [("libs", .strings(c.libs)), ("egl", .string(c.egl)), ("gles", .string(c.gles)),
         ("layers", .strings(c.layers)), ("basemaps", .strings(c.basemaps)),
         ("elevations", .strings(c.elevations)), ("layerDb", .string(c.layerDb)),
         ("atakDir", .string(c.atakDir)),
         ("res", .double(c.res)), ("atLat", .double(c.atLat)), ("atLon", .double(c.atLon)),
         ("frames", .int(c.frames)), ("settleMs", .long(c.settleMs)), ("out", .string(c.out)),
         ("contentGate", .bool(c.contentGate)), ("liveMs", .long(c.liveMs)),
         ("expectResizes", .int(c.expectResizes)), ("frameLog", .string(c.frameLog)),
         ("scriptedPan", .bool(c.scriptedPan)), ("gestureKinds", .int(Int(c.gestureKinds)))]
    }

    public func pollStatus() -> Phase {
        Phase(rawValue: call { try jni.callStaticInt(cls, midPoll) }) ?? .exited
    }

    /// The final exit code (0 PASS, 1 FAIL, 2 usage, 3 EGL), once exited.
    public func exitCode() -> Int32 { call { try jni.callStaticInt(cls, midExit) } }

    public func stop() { call { try jni.callStaticVoid(cls, midStop) } }

    public func resize(width: Int, height: Int, dpi: Double) {
        var a = [jvalue](repeating: jvalue(), count: 3)
        a[0].i = jint(width); a[1].i = jint(height); a[2].d = jdouble(dpi)
        call { try jni.callStaticVoid(cls, midResize, a) }
    }

    public func setVisible(_ visible: Bool) {
        var a = [jvalue](repeating: jvalue(), count: 1)
        a[0].z = jboolean(visible ? JNI_TRUE : JNI_FALSE)
        call { try jni.callStaticVoid(cls, midVisible, a) }
    }

    public func input(_ g: Gesture, x: Float, y: Float, dx: Float, dy: Float, amount: Double) {
        var a = [jvalue](repeating: jvalue(), count: 6)
        a[0].i = jint(g.rawValue); a[1].f = jfloat(x); a[2].f = jfloat(y)
        a[3].f = jfloat(dx); a[4].f = jfloat(dy); a[5].d = jdouble(amount)
        call { try jni.callStaticVoid(cls, midInput, a) }
    }

    /// Centre the map on (lat, lon), animated, keeping zoom and tilt.
    public func panTo(lat: Double, lon: Double) {
        var a = [jvalue](repeating: jvalue(), count: 2)
        a[0].d = jdouble(lat); a[1].d = jdouble(lon)
        call { try jni.callStaticVoid(cls, midPanTo, a) }
    }

    /// Add or move a marker (G3.7b): `hae` nil draws it at 0, `rotation`
    /// nil leaves the icon upright (degrees clockwise from north), `label`
    /// nil draws none. Dropped until `markersReady`.
    public func putMarker(uid: String, lat: Double, lon: Double, hae: Double?, iconURI: String,
                          color: UInt32, width: Int, height: Int, rotation: Double?, label: String?) {
        call {
            let jUid = try jni.newString(uid), jIcon = try jni.newString(iconURI)
            let jLabel = try label.map { try jni.newString($0) }
            defer { jni.deleteLocalRef(jUid); jni.deleteLocalRef(jIcon); jni.deleteLocalRef(jLabel) }
            var a = [jvalue](repeating: jvalue(), count: 10)
            a[0].l = jUid; a[1].d = lat; a[2].d = lon; a[3].d = hae ?? .nan
            a[4].l = jIcon; a[5].i = jint(bitPattern: color); a[6].i = jint(width); a[7].i = jint(height)
            a[8].d = rotation ?? .nan; a[9].l = jLabel
            try jni.callStaticVoid(cls, midPutMarker, a)
        }
    }

    public func removeMarker(uid: String) {
        call {
            let jUid = try jni.newString(uid)
            defer { jni.deleteLocalRef(jUid) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = jUid
            try jni.callStaticVoid(cls, midRemoveMarker, a)
        }
    }

    /// 5.5's basic line styles (Shape.BASIC_LINE_STYLE_*), as the engine
    /// draws them (G3.10b): dashed and dotted stipple, outlined a black
    /// edge.
    public enum LineStyle: Int32, Sendable {
        case solid, dashed, dotted, outlined
    }

    /// Add or move a line (G3.8b) through `points` (two or more), clamped
    /// to the ground: `color` ARGB, `width` pixels, `style` 5.5's line
    /// style, `arrow` an arrow head at the last point (a solid line), `label`
    /// drawn along it (hidden where it doesn't fit) or nil.
    /// `removeMarker(uid:)` removes it. Dropped until `markersReady`.
    public func putLine(uid: String, points: [(lat: Double, lon: Double)], color: UInt32, width: Float,
                        style: LineStyle = .solid, arrow: Bool, label: String?) {
        call {
            let jUid = try jni.newString(uid)
            let jPoints = try jni.newDoubleArray(points.flatMap { [$0.lat, $0.lon] })
            let jLabel = try label.map { try jni.newString($0) }
            defer { jni.deleteLocalRef(jUid); jni.deleteLocalRef(jPoints); jni.deleteLocalRef(jLabel) }
            var a = [jvalue](repeating: jvalue(), count: 7)
            a[0].l = jUid; a[1].l = jPoints; a[2].i = jint(bitPattern: color); a[3].f = jfloat(width)
            a[4].i = jint(style.rawValue); a[5].z = jboolean(arrow ? JNI_TRUE : JNI_FALSE); a[6].l = jLabel
            try jni.callStaticVoid(cls, midPutLine, a)
        }
    }

    /// The ground under a surface pixel (upper-left origin) as the last
    /// frame drew it, with its height above the ellipsoid where elevation
    /// data covers it; nil off the world or before the first frame (G3.8b).
    public func groundAt(x: Float, y: Float) -> (lat: Double, lon: Double, hae: Double?)? {
        call {
            var a = [jvalue](repeating: jvalue(), count: 2)
            a[0].f = jfloat(x); a[1].f = jfloat(y)
            guard let v = try jni.callStaticDoubles(cls, midGroundAt, a), v.count == 3 else { return nil }
            return (v[0], v[1], v[2].isNaN ? nil : v[2])
        }
    }

    /// What 5.5's FOVFilter.MapState reads off the map view (G3.11b): the
    /// scene's inverse at the surface's corners and middle (NaN where a
    /// pixel is off the world) and whether the map scrolls continuously;
    /// nil before the first frame.
    public struct ViewState: Sendable, Equatable {
        public var upperLeft, upperRight, lowerRight, lowerLeft, center: (lat: Double, lon: Double)
        public var continuousScroll: Bool

        public static func == (a: ViewState, b: ViewState) -> Bool {
            [a.upperLeft, a.upperRight, a.lowerRight, a.lowerLeft, a.center].elementsEqual(
                [b.upperLeft, b.upperRight, b.lowerRight, b.lowerLeft, b.center]) { $0 == $1 }
                && a.continuousScroll == b.continuousScroll
        }
    }

    public func viewState() -> ViewState? {
        call {
            guard let v = try jni.callStaticDoubles(cls, midViewState), v.count == 11 else { return nil }
            return ViewState(upperLeft: (v[0], v[1]), upperRight: (v[2], v[3]), lowerRight: (v[4], v[5]),
                             lowerLeft: (v[6], v[7]), center: (v[8], v[9]), continuousScroll: v[10] != 0)
        }
    }

    /// The Overlay Manager's GoTo (G3.11b): fits `points` in the view as
    /// 5.5's MapTouchController.goTo does, a Marker into 1/18th of it, and
    /// focuses a point item. `altitude` is its point's, or the highest of a
    /// shape's; nil when none is known.
    public func goTo(_ points: [(lat: Double, lon: Double)], altitude: Double?, marker: Bool, point: Bool) {
        call {
            let arr = try jni.newDoubleArray(points.flatMap { [$0.lat, $0.lon] })
            defer { jni.deleteLocalRef(arr) }
            var a = [jvalue](repeating: jvalue(), count: 4)
            a[0].l = arr; a[1].d = altitude ?? .nan
            a[2].z = jboolean(marker ? JNI_TRUE : JNI_FALSE); a[3].z = jboolean(point ? JNI_TRUE : JNI_FALSE)
            try jni.callStaticVoid(cls, midGoTo, a)
        }
    }

    /// An asset's bytes, as the engine reads `asset://<path>`; nil when
    /// there is none (G3.11b: the Overlay Manager's icons).
    public func asset(_ path: String) -> [UInt8]? {
        call {
            let js = try jni.newString(path)
            defer { jni.deleteLocalRef(js) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = js
            return try jni.callStaticBytes(cls, midAsset, a)
        }
    }

    /// A `zip://ARCHIVE!/ENTRY` icon's bytes, as 5.5's bitmap loader reads
    /// one (G4.2c1: a KMZ's own icons); nil when it can't be read.
    public func zipEntry(_ uri: String) -> [UInt8]? {
        call {
            let js = try jni.newString(uri)
            defer { jni.deleteLocalRef(js) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = js
            return try jni.callStaticBytes(cls, midZipEntry, a)
        }
    }

    /// The Metadata tab's base URL, 5.5's `file:///android_asset/`.
    public static let metadataBase = "file:///android_asset/"

    /// A Metadata tab request's answer from the feature's file (G4.2c2), as
    /// 5.5's `shouldInterceptRequest` gives it: the entry at the URL's path
    /// under `metadataBase` in the file read as a zip; nil when there is
    /// none, for the web view to load the app's own asset.
    public func metadataEntry(file: String, url: String) -> [UInt8]? {
        call {
            let jf = try jni.newString(file)
            defer { jni.deleteLocalRef(jf) }
            let ju = try jni.newString(url)
            defer { jni.deleteLocalRef(ju) }
            var a = [jvalue](repeating: jvalue(), count: 2)
            a[0].l = jf
            a[1].l = ju
            return try jni.callStaticBytes(cls, midMetadataEntry, a)
        }
    }

    /// An http(s) icon's PNG bytes, as 5.5's `ATAKUtilities.setIcon` loads
    /// one for a list row (G4.2c1): the first ask starts loading it and
    /// gives empty; once loaded, each ask loads it again through the bitmap
    /// loader (blocking, from its cache) and gives its bytes; nil while it
    /// loads, after it failed (tried once a session), or when that reload
    /// fails.
    public func remoteIcon(_ uri: String) -> [UInt8]? {
        call {
            let js = try jni.newString(uri)
            defer { jni.deleteLocalRef(js) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = js
            return try jni.callStaticBytes(cls, midRemoteIcon, a)
        }
    }

    /// Where the altitude at (lat, lon) comes from: the elevation data's
    /// type ("DTED1", say), "???" where none covers it (G3.9d).
    public func altitudeSource(lat: Double, lon: Double) -> String? {
        call {
            var a = [jvalue](repeating: jvalue(), count: 2)
            a[0].d = lat; a[1].d = lon
            return try jni.callStaticString(cls, midAltitudeSource, a)
        }
    }

    /// The uid of the marker nearest a surface pixel (upper-left origin)
    /// within `radius` pixels, or nil (G3.8b). Lines are not picked.
    public func markerAt(x: Float, y: Float, radius: Float) -> String? {
        call {
            var a = [jvalue](repeating: jvalue(), count: 3)
            a[0].f = jfloat(x); a[1].f = jfloat(y); a[2].f = jfloat(radius)
            return try jni.callStaticString(cls, midMarkerAt, a)
        }
    }

    /// ogr.Open(path)'s driver name, or nil when OGR can't open it: the KMZ
    /// resolver's last check (G4.2a).
    public func ogrDriverName(path: String) -> String? {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = jp
            return try jni.callStaticString(cls, midOgrDriverName, a)
        }
    }

    /// Whether the Access database at `path` opens and `select * from
    /// <table>` gives a row: the FalconView resolvers' check (G4.3); false
    /// when the engine can't open it.
    public func msAccessHasRows(path: String, table: String) -> Bool {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            let jt = try jni.newString(table)
            defer { jni.deleteLocalRef(jt) }
            var a = [jvalue](repeating: jvalue(), count: 2)
            a[0].l = jp; a[1].l = jt
            return try jni.callStaticBool(cls, midMsAccessHasRows, a)
        }
    }

    /// Whether the engine parses the file at `path` as feature content with
    /// the provider hint `hint`: the MVT resolvers' check (G4.4b); false
    /// when it can't.
    public func featureContentParses(path: String, hint: String) -> Bool {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            let jh = try jni.newString(hint)
            defer { jni.deleteLocalRef(jh) }
            var a = [jvalue](repeating: jvalue(), count: 2)
            a[0].l = jp; a[1].l = jh
            return try jni.callStaticBool(cls, midFeatureContentParses, a)
        }
    }

    /// Parse a file into the file overlays' store, or refresh it, with the
    /// content source's provider hint (G4.1a). The engine does it off the
    /// render thread; `overlays()` lists the file once it is in.
    public func addOverlay(path: String, hint: String) {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            let jh = try jni.newString(hint)
            defer { jni.deleteLocalRef(jh) }
            var a = [jvalue](repeating: jvalue(), count: 2)
            a[0].l = jp; a[1].l = jh
            try jni.callStaticVoid(cls, midAddOverlay, a)
        }
    }

    /// Drop a file from the file overlays' store (G4.1a).
    public func removeOverlay(path: String) {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = jp
            try jni.callStaticVoid(cls, midRemoveOverlay, a)
        }
    }

    /// Import a file into the file overlays' store (G4.1c): 5.5's
    /// SpatialDbContentSource.importData. A file the store has is dropped
    /// first and keeps its visibility; `hide` hides the new features too.
    /// `overlayResults()` says how it went.
    public func importOverlay(path: String, hint: String, hide: Bool) {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            let jh = try jni.newString(hint)
            defer { jni.deleteLocalRef(jh) }
            var a = [jvalue](repeating: jvalue(), count: 3)
            a[0].l = jp; a[1].l = jh; a[2].z = jboolean(hide ? JNI_TRUE : JNI_FALSE)
            try jni.callStaticVoid(cls, midImportOverlay, a)
        }
    }

    /// Show or hide a file's folder, `trail` its folders from the root
    /// down, or the whole file with no trail (G4.1c, G4.2c: the File
    /// Overlays eye).
    public func setOverlayVisible(path: String, trail: [String]?, visible: Bool) {
        setVisible(midSetOverlayVisible, path: path, trail: trail, visible: visible)
    }

    private func setVisible(_ mid: jmethodID, path: String, trail: [String]?, visible: Bool) {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            let jt = try trail.map { try jni.newStringArray($0) }
            defer { if let jt { jni.deleteLocalRef(jt) } }
            var a = [jvalue](repeating: jvalue(), count: 3)
            a[0].l = jp; a[1].l = jt; a[2].z = jboolean(visible ? JNI_TRUE : JNI_FALSE)
            try jni.callStaticVoid(cls, mid, a)
        }
    }

    /// A folder's rows (G4.2c), 13 fields each (EngineBridge.overlayChildren):
    /// its folders, then its features, by distance from `from`, or by name
    /// with none. Nil until the store opens.
    public func overlayChildren(path: String, trail: [String], from: (lat: Double, lon: Double)?) -> [String]? {
        children(midOverlayChildren, path: path, trail: trail, from: from)
    }

    /// A GeoPackage folder's rows (G4.2c), as overlayChildren's.
    public func geoPackageChildren(path: String, trail: [String], from: (lat: Double, lon: Double)?) -> [String]? {
        children(midGeoPackageChildren, path: path, trail: trail, from: from)
    }

    private func children(_ mid: jmethodID, path: String, trail: [String],
                          from: (lat: Double, lon: Double)?) -> [String]? {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            let jt = try jni.newStringArray(trail)
            defer { jni.deleteLocalRef(jt) }
            var a = [jvalue](repeating: jvalue(), count: 4)
            a[0].l = jp; a[1].l = jt; a[2].d = from?.lat ?? .nan; a[3].d = from?.lon ?? .nan
            return try jni.callStaticStrings(cls, mid, a)
        }
    }

    /// A content source's search (G4.2c): its features named like `terms`,
    /// in the field of view `box` (nil: none), as overlayChildren's feature
    /// rows. Nil until the store opens.
    public func findOverlayFeatures(type: String, terms: String,
                                    box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? {
        find(midFindOverlayFeatures, key: type, terms: terms, box: box)
    }

    /// A GeoPackage list's search (G4.2c), as findOverlayFeatures'.
    public func findGeoPackageFeatures(path: String, terms: String,
                                       box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? {
        find(midFindGeoPackageFeatures, key: path, terms: terms, box: box)
    }

    private func find(_ mid: jmethodID, key: String, terms: String,
                      box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? {
        call {
            let jk = try jni.newString(key)
            defer { jni.deleteLocalRef(jk) }
            let jt = try jni.newString(terms)
            defer { jni.deleteLocalRef(jt) }
            var a = [jvalue](repeating: jvalue(), count: 6)
            a[0].l = jk; a[1].l = jt
            a[2].d = box?.west ?? .nan; a[3].d = box?.south ?? .nan
            a[4].d = box?.east ?? .nan; a[5].d = box?.north ?? .nan
            return try jni.callStaticStrings(cls, mid, a)
        }
    }

    /// A feature row's eye in the file overlays' store (G4.2c).
    public func setOverlayFeatureVisible(fid: Int64, visible: Bool) {
        var a = [jvalue](repeating: jvalue(), count: 2)
        a[0].j = jlong(fid); a[1].z = jboolean(visible ? JNI_TRUE : JNI_FALSE)
        call { try jni.callStaticVoid(cls, midSetOverlayFeatureVisible, a) }
    }

    /// The feature under a surface pixel (G4.2c2, as 5.5's
    /// FeatureDataStoreDeepMapItemQuery hit-tests a click) and its details,
    /// as `FileOverlays.details` reads them; nil for none.
    public func featureAt(x: Float, y: Float) -> [String]? {
        var a = [jvalue](repeating: jvalue(), count: 2)
        a[0].f = x; a[1].f = y
        return call { try jni.callStaticStrings(cls, midFeatureAt, a) }
    }

    /// A feature's details by its GeoPackage (nil: the file overlays'
    /// store) and id (G4.2c2); nil when gone.
    public func featureDetails(geoPackage: String?, fid: Int64) -> [String]? {
        call {
            let js = try jni.newString(geoPackage ?? "")
            defer { jni.deleteLocalRef(js) }
            var a = [jvalue](repeating: jvalue(), count: 2)
            a[0].l = js; a[1].j = jlong(fid)
            return try jni.callStaticStrings(cls, midFeatureDetails, a)
        }
    }

    /// A feature's label on the map (G4.2c2).
    public func setFeatureLabelVisible(geoPackage: String?, fid: Int64, visible: Bool) {
        call {
            let js = try jni.newString(geoPackage ?? "")
            defer { jni.deleteLocalRef(js) }
            var a = [jvalue](repeating: jvalue(), count: 3)
            a[0].l = js; a[1].j = jlong(fid); a[2].z = jboolean(visible ? JNI_TRUE : JNI_FALSE)
            try jni.callStaticVoid(cls, midSetFeatureLabelVisible, a)
        }
    }

    /// Opens a style editor on the file overlays' store (G4.2c3): its id
    /// and state (EngineBridge.featureEditOpen); empty when it can't open.
    public func featureEditOpen(spec: [String]) -> [String] {
        call {
            let js = try jni.newStringArray(spec)
            defer { jni.deleteLocalRef(js) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = js
            return try jni.callStaticStrings(cls, midFeatureEditOpen, a) ?? []
        }
    }

    /// A change in an open style editor (G4.2c3): its state after, empty
    /// once it is closed.
    public func featureEditChange(id: Int, what: String, value: String) -> [String] {
        call {
            let jw = try jni.newString(what)
            defer { jni.deleteLocalRef(jw) }
            let jv = try jni.newString(value)
            defer { jni.deleteLocalRef(jv) }
            var a = [jvalue](repeating: jvalue(), count: 3)
            a[0].i = jint(id); a[1].l = jw; a[2].l = jv
            return try jni.callStaticStrings(cls, midFeatureEditChange, a) ?? []
        }
    }

    /// A style editor closed (G4.2c3); its changes still going finish.
    public func featureEditClose(id: Int) {
        var a = [jvalue](repeating: jvalue(), count: 1)
        a[0].i = jint(id)
        call { try jni.callStaticVoid(cls, midFeatureEditClose, a) }
    }

    /// One of 5.5's drawables by name as PNG bytes (G4.2c3,
    /// EngineBridge.drawable), a nine-patch without its guides; nil for
    /// one macTAK doesn't ship as a bitmap.
    public func drawable(_ name: String) -> [UInt8]? {
        call {
            let jn = try jni.newString(name)
            defer { jni.deleteLocalRef(jn) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = jn
            return try jni.callStaticBytes(cls, midDrawable, a)
        }
    }

    /// A feature row's delete in the file overlays' store (G4.2c).
    public func deleteOverlayFeature(fid: Int64) {
        var a = [jvalue](repeating: jvalue(), count: 1)
        a[0].j = jlong(fid)
        call { try jni.callStaticVoid(cls, midDeleteOverlayFeature, a) }
    }

    /// What the overlay worker has done since the last call (G4.1c):
    /// "add" (a scan's parse), "import", "remove" or "visible", the file,
    /// and whether it worked.
    public func overlayResults() -> [(kind: String, path: String, ok: Bool)] {
        call {
            let flat = try jni.callStaticStrings(cls, midOverlayResults) ?? []
            return stride(from: 0, to: flat.count - flat.count % 3, by: 3).map { (flat[$0], flat[$0 + 1], flat[$0 + 2] == "1") }
        }
    }

    /// The File Overlays rows (G4.1c), eight fields each (OverlayStore.roots);
    /// `box` is the field of view (west, south, east, north), or nil. Nil
    /// until the store opens.
    public func overlayRoots(box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? {
        call {
            var a = [jvalue](repeating: jvalue(), count: 4)
            a[0].d = box?.west ?? .nan; a[1].d = box?.south ?? .nan
            a[2].d = box?.east ?? .nan; a[3].d = box?.north ?? .nan
            return try jni.callStaticStrings(cls, midOverlayRoots, a)
        }
    }

    /// The files in the file overlays' store and their feature-set types;
    /// nil until the store opens (G4.1a).
    public func overlays() -> [(path: String, type: String)]? {
        call {
            guard let flat = try jni.callStaticStrings(cls, midOverlays) else { return nil }
            return stride(from: 0, to: flat.count - 1, by: 2).map { (flat[$0], flat[$0 + 1]) }
        }
    }

    /// Import a GeoPackage into its own layer (G4.2b): 5.5's
    /// GeoPackageImporter.importData; `hide` hides it afterwards.
    /// `geoPackageResults()` says how it went.
    public func importGeoPackage(path: String, hide: Bool) {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            var a = [jvalue](repeating: jvalue(), count: 2)
            a[0].l = jp; a[1].z = jboolean(hide ? JNI_TRUE : JNI_FALSE)
            try jni.callStaticVoid(cls, midImportGeoPackage, a)
        }
    }

    /// Drop a GeoPackage's layer and catalog row (G4.2b).
    public func deleteGeoPackage(path: String) {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = jp
            try jni.callStaticVoid(cls, midDeleteGeoPackage, a)
        }
    }

    /// Show or hide a GeoPackage's folder, `trail` its folders from the
    /// root down, or the whole file with no trail (G4.2b, G4.2c).
    public func setGeoPackageVisible(path: String, trail: [String]?, visible: Bool) {
        setVisible(midSetGeoPackageVisible, path: path, trail: trail, visible: visible)
    }

    /// The GeoPackage imports done since the last call (G4.2b): the file,
    /// and "SUCCESS", "IGNORE" or "FAILURE".
    public func geoPackageResults() -> [(path: String, result: String)] {
        call {
            let flat = try jni.callStaticStrings(cls, midGeoPackageResults) ?? []
            return stride(from: 0, to: flat.count - flat.count % 2, by: 2).map { (flat[$0], flat[$0 + 1]) }
        }
    }

    /// The "Geopackage" rows (G4.2b), eight fields each, as overlayRoots';
    /// nil until the layers open.
    public func geoPackageRoots(box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? {
        call {
            var a = [jvalue](repeating: jvalue(), count: 4)
            a[0].d = box?.west ?? .nan; a[1].d = box?.south ?? .nan
            a[2].d = box?.east ?? .nan; a[3].d = box?.north ?? .nan
            return try jni.callStaticStrings(cls, midGeoPackageRoots, a)
        }
    }

    /// A GeoPackage's content handler bounds, "minX,minY,maxX,maxY"; nil
    /// with none (G4.2b).
    public func geoPackageBounds(path: String) -> String? {
        call {
            let jp = try jni.newString(path)
            defer { jni.deleteLocalRef(jp) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = jp
            return try jni.callStaticString(cls, midGeoPackageBounds, a)
        }
    }

    /// Whether the map takes markers yet; resend them all once it does.
    public var markersReady: Bool { call { try jni.callStaticBool(cls, midMarkersReady) } }

    /// The self marker's icon in these colours, as 5.5 builds it (a base64:// URI).
    public func selfIconURI(fill: UInt32, stroke: UInt32) -> String {
        call {
            var a = [jvalue](repeating: jvalue(), count: 2)
            a[0].i = jint(bitPattern: fill); a[1].i = jint(bitPattern: stroke)
            guard let uri = try jni.callStaticString(cls, midSelfIconUri, a) else { throw JNIError("no self icon") }
            return uri
        }
    }

    /// A MIL-STD-2525 point symbol as PNG (a 15-character code is 2525C,
    /// anything else 2525D/E), or nil when it isn't one the renderers draw.
    public func symbolPNG(_ code: String) -> [UInt8]? {
        call {
            let js = try jni.newString(code)
            defer { jni.deleteLocalRef(js) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = js
            return try jni.callStaticBytes(cls, midSymbolPng, a)
        }
    }

    /// Whether `symbolPNG` draws `code`: what 5.5 asks when it maps a CoT type.
    public func canRenderSymbol(_ code: String) -> Bool {
        call {
            let js = try jni.newString(code)
            defer { jni.deleteLocalRef(js) }
            var a = [jvalue](repeating: jvalue(), count: 1)
            a[0].l = js
            return try jni.callStaticBool(cls, midCanRenderSymbol, a)
        }
    }

    private func call<T>(_ body: () throws -> T) -> T {
        do { return try body() } catch { onFailure("\(error)") }
    }
}
