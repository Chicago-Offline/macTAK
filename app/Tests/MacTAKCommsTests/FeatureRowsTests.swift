// G4.2c: File Overlays rows open onto their folders and features as the
// engine gives them (FeatureChildren): only an open row is read, an open
// folder below it too, by distance from a point or by name; the rows'
// fields; and a content source's search.

import MacTAKCot
@testable import MacTAKComms
import XCTest

@MainActor
final class FeatureRowsTests: XCTestCase {
    private var dir: URL!
    private var engine: FakeOverlayEngine!
    private var files: FileOverlays!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("feature-rows-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("overlays"), withIntermediateDirectories: true)
        engine = FakeOverlayEngine()
        engine.stored = []
        files = FileOverlays(atakDir: dir, importers: ImporterManager())
        files.scanWhenReady(engine)
        engine.roots = FakeOverlayEngine.row("/o/a.kml", "kml", "doc", child: 2, descendant: 3)
        engine.children["/o/a.kml#doc"] = FakeOverlayEngine.folder("inner", uid: "doc:x", shown: false, child: 1,
                                                                    descendant: 1)
            + FakeOverlayEngine.feature("Red road", fid: 42, shown: "0", icon: "asset://icons/x.png", color: -16_776_961,
                                        point: true, bounds: (-122.4, 37.7, -122.4, 37.7), altitude: "15.5")
        engine.children["/o/a.kml#doc/inner"] = FakeOverlayEngine.feature("Blue trail", fid: 43, point: false,
                                                                         bounds: (-122.5, 37.6, -122.3, 37.8))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var kml: [FileOverlayRow] { files.lists(open: open, from: from).first { $0.type == "kml" }?.rows ?? [] }
    private var open: Set<String> = []
    private var from: CotPoint?

    func testAClosedRowIsNotRead() {
        XCTAssertNil(kml.first?.children)
        XCTAssertTrue(engine.read.isEmpty, "nothing asked of the store")
    }

    func testAnOpenRowHoldsItsFolderThenItsFeature() throws {
        open = ["/o/a.kml#doc"]
        let children = try XCTUnwrap(kml.first?.children)
        XCTAssertEqual(children.count, 2)
        guard case .folder(let inner) = children[0], case .feature(let road) = children[1] else {
            return XCTFail("a folder, then a feature: \(children)")
        }
        XCTAssertEqual(inner.trail, ["doc", "inner"])
        XCTAssertEqual(inner.path, "/o/a.kml")
        XCTAssertFalse(inner.visible)
        XCTAssertEqual(inner.childCount, 1)
        XCTAssertNil(inner.children, "the folder below is closed")
        XCTAssertEqual(road.fid, 42)
        XCTAssertEqual(road.name, "Red road")
        XCTAssertEqual(road.visible, false)
        XCTAssertEqual(road.icon, "asset://icons/x.png")
        XCTAssertEqual(road.color, 0xFF00_00FF, "ARGB from the signed int")
        XCTAssertTrue(road.isPoint)
        XCTAssertEqual(road.altitude, 15.5)
        XCTAssertTrue(road.deletable)
        XCTAssertEqual(road.store, .overlays)
        XCTAssertEqual(engine.read.map(\.trail), [["doc"]])
    }

    func testAnOpenFolderBelowIsReadToo() throws {
        open = ["/o/a.kml#doc", "/o/a.kml#doc/inner"]
        from = CotPoint(lat: 37.7, lon: -122.4)
        guard case .folder(let inner) = try XCTUnwrap(kml.first?.children?.first) else { return XCTFail("no folder") }
        guard case .feature(let trail) = try XCTUnwrap(inner.children?.first) else { return XCTFail("no feature") }
        XCTAssertEqual(trail.name, "Blue trail")
        XCTAssertFalse(trail.isPoint)
        XCTAssertNil(trail.altitude, "NaN: none")
        XCTAssertEqual(trail.bounds, GeoBounds(south: 37.6, west: -122.5, north: 37.8, east: -122.3))
        XCTAssertEqual(engine.read.map(\.trail), [["doc"], ["doc", "inner"]])
        XCTAssertEqual(engine.read.first?.from?.lat, 37.7, "by distance from the point")
    }

    func testAFolderOnlyOpenBelowAClosedRowIsNotRead() {
        open = ["/o/a.kml#doc/inner"]
        XCTAssertNil(kml.first?.children)
        XCTAssertTrue(engine.read.isEmpty)
    }

    func testASearchAsksTheStoreForTheSourcesFeatures() {
        engine.found = FakeOverlayEngine.feature("Blue trail", fid: 43) + ["junk"]
        let found = files.find(type: "kml", terms: "trail")
        XCTAssertEqual(engine.searches.map(\.type), ["kml"])
        XCTAssertEqual(engine.searches.map(\.terms), ["trail"])
        XCTAssertEqual(found.map(\.name), ["Blue trail"], "a short row is dropped")
    }

    func testAFeatureWithNoEyeIsNotShownOrHidden() {
        let f = FeatureRow(fid: 1, name: "x", icon: nil, color: 0, isPoint: true,
                           bounds: GeoBounds(south: 0, west: 0, north: 0, east: 0), visible: nil, deletable: false)
        files.setVisible(feature: f, false)
        files.delete(feature: f)
        XCTAssertTrue(engine.featureVisibility.isEmpty)
        XCTAssertTrue(engine.deletedFeatures.isEmpty)
    }
}
