// G3.11b: what the Overlay Manager's rows do, as 5.5's hierarchy actions do
// it — a list's visibility from its rows (Visibility2), hiding a list hides
// its rows, a route takes its points with it when it changes
// (EditablePolyline.onVisibleChanged), Delete per kind (an R&B endpoint
// leaves the list, its line keeps the end), an item that leaves the map
// takes its visibility with it, GoTo's point (an Arrow's end, a route's
// centre) — and the gate's relaunch test: a hidden item stays hidden after
// a relaunch (StateSaverListener's `visible`, StateSaverPublisher's extra).

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

@MainActor
final class OverlayManagerTests: XCTestCase {
    private var keychain: TemporaryKeychain?
    private var url: URL!
    private let here = CotPoint(lat: 37.795, lon: -122.445)
    private let there = CotPoint(lat: 37.8044, lon: -122.4194)

    override func setUp() async throws {
        keychain = try TemporaryKeychain()
        url = FileManager.default.temporaryDirectory.appendingPathComponent("statesaver-\(UUID().uuidString).sqlite")
    }

    override func tearDown() async throws {
        keychain?.delete()
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
    }

    /// One launch of the app's connections on the store file.
    private func launch() throws -> ServerConnections {
        let settings = MemorySettings()
        return ServerConnections(settings: settings, identities: try XCTUnwrap(keychain).store,
                                 me: .testing(settings), mapItemStore: try MapItemStore(url: url))
    }

    private func marker(_ uid: String, at p: CotPoint? = nil, type: String = "a-h-G", archive: Bool = true) -> String {
        let now = Date()
        var detail = CotDetail("detail")
        if archive { detail.add(CotDetail("archive")) }
        return CotEvent(uid: uid, type: type, time: now, stale: now.addingTimeInterval(60), how: "h-g-i-g-o",
                        point: p ?? there, detail: detail).xml()
    }

    private func receive(_ c: ServerConnections, _ xml: String) {
        c.handle(.cot(xml: xml, endpoint: "test"))
    }

    /// The tree as the Overlay Manager builds it now; R&B lines where
    /// their ends are (as the map's tick places them).
    private func tree(_ c: ServerConnections) -> [OverlayTree.Node] {
        _ = c.rangeBearing.ends(markers: Dictionary(uniqueKeysWithValues: c.markers.markers.map { ($0.uid, $0.point) }))
        return OverlayTree.build(c.overlays.items())
    }

    private func node(_ uid: String, in nodes: [OverlayTree.Node]) -> OverlayTree.Node? {
        for n in nodes {
            if n.uid == uid { return n }
            if let found = node(uid, in: n.children ?? []) { return found }
        }
        return nil
    }

    // MARK: - visibility

    func testAListIsShownPartlyOrHiddenAsItsRowsAre() throws {
        let c = try launch()
        receive(c, marker("h1"))
        receive(c, marker("h2"))
        let hostile = try XCTUnwrap(node("hostile", in: tree(c)))
        XCTAssertEqual(c.overlays.visibility(of: hostile), .visible)
        c.overlays.setVisible(try XCTUnwrap(node("h1", in: [hostile])), false)
        XCTAssertEqual(c.overlays.visibility(of: hostile), .partial)
        XCTAssertFalse(c.visibility.isVisible("h1"))
        c.overlays.setVisible(try XCTUnwrap(node("h2", in: [hostile])), false)
        XCTAssertEqual(c.overlays.visibility(of: hostile), .hidden)
        var empty = hostile
        empty.children = []
        XCTAssertEqual(c.overlays.visibility(of: empty), .hidden, "no rows: getVisibility's INVISIBLE")
    }

    func testHidingAListHidesEachRowAndShowingShowsThem() throws {
        let c = try launch()
        receive(c, marker("h1"))
        receive(c, marker("h2"))
        let markers = try XCTUnwrap(node(OverlayTree.markersID, in: tree(c)))
        c.overlays.setVisible(markers, false)
        XCTAssertEqual(c.visibility.hidden, ["h1", "h2"])
        c.overlays.setVisible(markers, true)
        XCTAssertTrue(c.visibility.hidden.isEmpty)
    }

    func testARouteHidesAndShowsItsPointsWithItOnlyWhenItChanges() throws {
        let c = try launch()
        receive(c, marker("cp-1"))
        let route = c.routes.add(points: [RoutePoint.waypoint(here, uid: "wp-1", callsign: "SP"),
                                          RoutePoint.controlPoint(there, uid: "cp-1"),
                                          RoutePoint.waypoint(here, uid: "wp-2", callsign: "VDO")])
        let row = try XCTUnwrap(node(route.id, in: tree(c)))
        c.overlays.setVisible(row, false)
        XCTAssertEqual(c.visibility.hidden, [route.id, "wp-1", "cp-1", "wp-2"],
                       "its points, the marker it runs through with them")
        c.overlays.setVisible(try XCTUnwrap(node("cp-1", in: tree(c))), true)
        c.overlays.setVisible(row, false)
        XCTAssertTrue(c.visibility.isVisible("cp-1"), "the route was already hidden: nothing changed, nothing followed")
        c.overlays.setVisible(row, true)
        XCTAssertTrue(c.visibility.hidden.isEmpty)
    }

    func testAnItemThatLeavesTakesItsVisibilityWithIt() throws {
        let c = try launch()
        receive(c, marker("h1"))
        c.overlays.setVisible(try XCTUnwrap(node("h1", in: tree(c))), false)
        receive(c, marker("h1", at: here))
        c.overlays.prune()
        XCTAssertFalse(c.visibility.isVisible("h1"), "an update leaves it hidden")
        c.overlays.delete([try XCTUnwrap(node("h1", in: tree(c)))])
        c.overlays.prune()
        receive(c, marker("h1"))
        XCTAssertTrue(c.visibility.isVisible("h1"), "back after leaving: a new item, shown")
    }

    // MARK: - delete and go to

    func testDeleteTakesEachKindAndEveryRowOfAList() throws {
        let c = try launch()
        receive(c, marker("h1"))
        receive(c, marker("h2"))
        let line = c.rangeBearing.add(start: .point(here), end: .item("h1"))
        let route = c.routes.add(points: [RoutePoint.waypoint(here, uid: "wp-1", callsign: "SP"),
                                          RoutePoint.waypoint(there, uid: "wp-2", callsign: "VDO")])
        var nodes = tree(c)
        let endpoint = try XCTUnwrap(node(line.id + ".start", in: nodes))
        c.overlays.delete([endpoint])
        XCTAssertNil(node(line.id + ".start", in: tree(c)), "the endpoint leaves the list")
        XCTAssertNotNil(c.rangeBearing.lines.first, "its line keeps the end")
        nodes = tree(c)
        c.overlays.delete([try XCTUnwrap(node(line.id, in: nodes)), try XCTUnwrap(node(route.id, in: nodes)),
                           try XCTUnwrap(node("hostile", in: nodes))])
        XCTAssertTrue(c.rangeBearing.lines.isEmpty)
        XCTAssertNil(c.routes[route.id])
        XCTAssertTrue(c.markers.markers.isEmpty, "a list deletes every row")
    }

    func testGoToGoesToALinesEndARoutesCentreAndAPoint() throws {
        let c = try launch()
        receive(c, marker("h1"))
        c.rangeBearing.add(start: .point(here), end: .item("h1"))
        let route = c.routes.add(points: [RoutePoint.waypoint(here, uid: "wp-1", callsign: "SP"),
                                          RoutePoint.waypoint(there, uid: "wp-2", callsign: "VDO")])
        _ = tree(c)
        let items = Dictionary(uniqueKeysWithValues: c.overlays.items().map { ($0.id, $0) })
        let line = try XCTUnwrap(c.rangeBearing.lines.first)
        XCTAssertEqual(c.overlays.location(of: try XCTUnwrap(items[line.id])), there, "an Arrow's point 2")
        XCTAssertEqual(c.overlays.location(of: try XCTUnwrap(items[route.id])), route.center)
        XCTAssertEqual(c.overlays.location(of: try XCTUnwrap(items["h1"])), there)
    }

    // MARK: - the gate: kept across a relaunch

    func testAHiddenPointStaysHiddenAfterARelaunch() throws {
        do {
            let c = try launch()
            receive(c, marker("h1"))
            receive(c, marker("h2"))
            c.overlays.setVisible(try XCTUnwrap(node("h1", in: tree(c))), false)
            c.syncArchive()
            let rows = try MapItemStore(url: url).items()
            XCTAssertEqual(rows.first { $0.uid == "h1" }?.visible, false, "written hidden")
            XCTAssertEqual(rows.first { $0.uid == "h2" }?.visible, true)
        }
        let c = try launch()
        XCTAssertNotNil(c.markers["h1"])
        XCTAssertFalse(c.visibility.isVisible("h1"), "hidden after the relaunch")
        XCTAssertTrue(c.visibility.isVisible("h2"))
        c.overlays.setVisible(try XCTUnwrap(node("h1", in: tree(c))), true)
        c.syncArchive()
        XCTAssertEqual(try MapItemStore(url: url).items().first { $0.uid == "h1" }?.visible, true, "shown again is written")
    }

    func testAHiddenRouteAndLineStayHiddenAfterARelaunch() throws {
        let routeID: String, lineID: String
        do {
            let c = try launch()
            let route = c.routes.add(points: [RoutePoint.waypoint(here, uid: "wp-1", callsign: "SP"),
                                              RoutePoint.waypoint(there, uid: "wp-2", callsign: "VDO")])
            let line = c.rangeBearing.add(start: .point(here), end: .point(there))
            routeID = route.id
            lineID = line.id
            let nodes = tree(c)
            c.overlays.setVisible(try XCTUnwrap(node(route.id, in: nodes)), false)
            c.overlays.setVisible(try XCTUnwrap(node(line.id, in: nodes)), false)
            c.syncArchive()
        }
        let c = try launch()
        XCTAssertNotNil(c.routes[routeID])
        XCTAssertEqual(c.visibility.hidden, [routeID, "wp-1", "wp-2", lineID], "a route takes its points with it")
    }

    /// G4.1c: a source list is shown when any row is, never partly; its eye
    /// and a delete reach the store.
    func testFileOverlaysVisibilityAndDeleteReachTheStore() async throws {
        let c = try launch()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("om-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("overlays"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("overlays/a.kml")
        try Data("<kml/>".utf8).write(to: a)
        let engine = FakeOverlayEngine()
        engine.stored = []
        let files = FileOverlays(atakDir: dir, importers: ImporterManager())
        files.scanWhenReady(engine)
        c.overlays.files = files
        engine.roots = FakeOverlayEngine.row(a.path, "kml", "a", shown: false)
            + FakeOverlayEngine.row(a.path, "kml", "a2", shown: true)

        let top = OverlayTree.build([], files: files.lists())
        let source = try XCTUnwrap(node("spatial2::kml", in: top))
        let hidden = try XCTUnwrap(node(a.path + "#a", in: top))
        XCTAssertEqual(c.overlays.visibility(of: hidden), .hidden)
        XCTAssertEqual(c.overlays.visibility(of: source), .visible, "any row shown: shown, not partly")

        c.overlays.setVisible(source, false)
        XCTAssertEqual(engine.visibility.map(\.path), [a.path])
        XCTAssertNil(engine.visibility.first?.trail, "the whole file")
        c.overlays.setVisible(hidden, true)
        XCTAssertEqual(engine.visibility.last?.trail, ["a"])

        c.overlays.delete([hidden])
        XCTAssertEqual(engine.removed, [a.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path), "the file goes from the disk")
    }

    /// G4.2b: a GeoPackage's list is shown when any row is; its eye sets the
    /// whole file, a row's its folder; a delete of the list takes the file,
    /// of a row nothing.
    func testGeoPackageVisibilityAndDeleteReachItsLayer() throws {
        let c = try launch()
        let engine = FakeGeoPackageEngine()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("om-gpkg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.gpkg")
        try Data("x".utf8).write(to: a)
        let geoPackages = GeoPackageImporter(atakDir: dir)
        geoPackages.attach(engine)
        c.overlays.geoPackages = geoPackages
        engine.roots = FakeOverlayEngine.row(a.path, "gpkg", "line", shown: false)
            + FakeOverlayEngine.row(a.path, "gpkg", "zone", shown: true)

        let top = OverlayTree.build([], geoPackages: geoPackages.lists())
        let list = try XCTUnwrap(node(a.absoluteString + "::null", in: top))
        let line = try XCTUnwrap(node(a.path + "#line", in: top))
        XCTAssertEqual(c.overlays.visibility(of: line), .hidden)
        XCTAssertEqual(c.overlays.visibility(of: list), .visible, "any row shown: shown, not partly")

        c.overlays.setVisible(list, false)
        XCTAssertEqual(engine.visibility.map(\.path), [a.path])
        XCTAssertNil(engine.visibility.first?.trail, "the whole file")
        c.overlays.setVisible(line, true)
        XCTAssertEqual(engine.visibility.last?.trail, ["line"])

        c.overlays.delete([line])
        XCTAssertEqual(engine.deleted, [], "a row can't find its file")
        c.overlays.delete([list])
        XCTAssertEqual(engine.deleted, [a.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path), "the file goes from the disk")
    }

    /// G4.2c: an open row's folder sets its trail; a feature's eye and a
    /// delete reach the store, the file staying on the disk.
    func testAFeatureRowsEyeAndDeleteReachTheStore() throws {
        let c = try launch()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("om-features-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("overlays"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("overlays/a.kml")
        try Data("<kml/>".utf8).write(to: a)
        let engine = FakeOverlayEngine()
        engine.stored = []
        let files = FileOverlays(atakDir: dir, importers: ImporterManager())
        files.scanWhenReady(engine)
        c.overlays.files = files
        engine.roots = FakeOverlayEngine.row(a.path, "kml", "doc")
        engine.children[a.path + "#doc"] = FakeOverlayEngine.folder("inner")
            + FakeOverlayEngine.feature("Red road", fid: 42, shown: "0")
        let top = OverlayTree.build([], files: files.lists(open: [a.path + "#doc"]))
        let road = try XCTUnwrap(node("42", in: top))
        let inner = try XCTUnwrap(node(a.path + "#doc/inner", in: top))

        XCTAssertTrue(c.overlays.hasVisibility(road))
        XCTAssertEqual(c.overlays.visibility(of: road), .hidden)
        c.overlays.setVisible(road, true)
        XCTAssertEqual(engine.featureVisibility.map(\.fid), [42])
        XCTAssertEqual(engine.featureVisibility.map(\.visible), [true])
        c.overlays.setVisible(inner, false)
        XCTAssertEqual(engine.visibility.last?.trail, ["doc", "inner"])

        c.overlays.delete([road])
        XCTAssertEqual(engine.deletedFeatures, [42])
        XCTAssertEqual(engine.removed, [], "the feature, not its file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
    }

    /// G4.2c: a GeoPackage's features have no eye (the store keeps visibility
    /// per feature set) and no delete (MODIFY_PROHIBITED).
    func testAGeoPackageFeatureHasNoEyeAndNoDelete() throws {
        let c = try launch()
        let engine = FakeGeoPackageEngine()
        let geoPackages = GeoPackageImporter(atakDir: FileManager.default.temporaryDirectory)
        geoPackages.attach(engine)
        c.overlays.geoPackages = geoPackages
        engine.roots = FakeOverlayEngine.row("/atak/a.gpkg", "gpkg", "line")
        engine.children["/atak/a.gpkg#line"] = FakeOverlayEngine.feature("L1", fid: 5, shown: "", deletable: false)
        let top = OverlayTree.build([], geoPackages: geoPackages.lists(open: ["/atak/a.gpkg#line"]))
        let feature = try XCTUnwrap(node("5", in: top))
        XCTAssertEqual(feature.feature?.store, .geoPackage)
        XCTAssertEqual(feature.feature?.geoPackage, "/atak/a.gpkg")
        XCTAssertFalse(c.overlays.hasVisibility(feature))
        c.overlays.setVisible(feature, false)
        c.overlays.delete([feature])
        XCTAssertEqual(engine.visibility.count, 0)
        XCTAssertEqual(engine.deleted, [])
    }

    // G4.5c2: HierarchyListUserMissionPackage, MissionPackageExportMarshal's filterItem
    func testADataPackageSelectTakesOnlyWhatCanGoIntoAPackage() throws {
        let c = try launch()
        receive(c, marker("dp-hostile", at: here))
        receive(c, marker("dp-machine", at: here).replacingOccurrences(of: "h-g-i-g-o", with: "m-g"))
        let nodes = tree(c)
        let hostile = try XCTUnwrap(node("dp-hostile", in: nodes))
        let machine = try XCTUnwrap(node("dp-machine", in: nodes))
        XCTAssertTrue(c.overlays.isPackageExportable(hostile))
        XCTAssertFalse(c.overlays.isPackageExportable(machine), "how m-… is machine generated")
        XCTAssertEqual(c.overlays.packageExport([hostile, machine, hostile]),
                       DataPackageExport(uids: ["dp-hostile"]), "each once, the filtered ones left out")
        let shown = c.overlays.packageExportTree(nodes)
        XCTAssertNotNil(node("dp-hostile", in: shown))
        XCTAssertNil(node("dp-machine", in: shown))
    }
}
