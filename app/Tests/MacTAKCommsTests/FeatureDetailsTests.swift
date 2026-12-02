// G4.2c2: a feature's details as the engine gives them for a click on the
// map or for its row (FeatureChildren.details), and what its menu does
// (FeatureInspector): the eye hides it in its store, a GeoPackage's has
// none; the label goes on and off again; the Raw box is kept.

import MacTAKCot
@testable import MacTAKComms
import XCTest

@MainActor
final class FeatureDetailsTests: XCTestCase {
    private var engine: FakeOverlayEngine!
    private var files: FileOverlays!
    private var settings: UserDefaults!
    private var suite: String!
    private var inspector: FeatureInspector!
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("feature-details-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("overlays"), withIntermediateDirectories: true)
        engine = FakeOverlayEngine()
        engine.stored = []
        files = FileOverlays(atakDir: dir, importers: ImporterManager())
        files.scanWhenReady(engine)
        suite = "feature-details-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)
        inspector = FeatureInspector(overlays: files, settings: settings)
    }

    override func tearDown() async throws {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    private let pier = FakeOverlayEngine.feature("Pier", fid: 7, shown: "1", point: true,
                                                 bounds: (-122.444, 37.7962, -122.444, 37.7962))
    private let zone = FakeOverlayEngine.feature("Zone", fid: 9, shown: "", point: false,
                                                 bounds: (-122.45, 37.79, -122.44, 37.80))

    func testAClickOnTheMapGivesItsDetails() throws {
        let at = CotPoint(lat: 37.7962, lon: -122.444)
        let d = try XCTUnwrap(FileOverlays.details(FakeOverlayEngine.details(pier), clickPoint: at))
        XCTAssertEqual(d.feature.fid, 7)
        XCTAssertEqual(d.feature.store, .overlays)
        XCTAssertNil(d.feature.geoPackage)
        XCTAssertEqual(d.title, "Pier")
        XCTAssertEqual(d.html, "<b>pier</b>")
        XCTAssertEqual(d.remarks, "pier")
        XCTAssertEqual(d.featureSet, "described")
        XCTAssertEqual(d.file, "/o/a.kmz")
        XCTAssertTrue(d.editable)
        XCTAssertEqual(d.clickPoint, at)
        XCTAssertFalse(d.visibilityNotSupported, "the file overlays' store keeps an eye per feature")
    }

    func testAGeoPackagesFeatureHasNoEyeAndNoFile() throws {
        let d = try XCTUnwrap(FileOverlays.details(
            FakeOverlayEngine.details(zone, geoPackage: "/o/z.gpkg", file: ""), clickPoint: nil))
        XCTAssertEqual(d.feature.store, .geoPackage)
        XCTAssertEqual(d.feature.geoPackage, "/o/z.gpkg")
        XCTAssertNil(d.file, "the store doesn't say")
        XCTAssertTrue(d.visibilityNotSupported)
        inspector.hide(d)
        XCTAssertTrue(engine.featureVisibility.isEmpty, "no eye, nothing hidden")
    }

    func testAShortOrFolderAnswerIsNoFeature() {
        XCTAssertNil(FileOverlays.details(Array(FakeOverlayEngine.details(pier).dropLast()), clickPoint: nil))
        XCTAssertNil(FileOverlays.details(FakeOverlayEngine.details(FakeOverlayEngine.folder("x")), clickPoint: nil))
    }

    func testARowOpensItsDetailsFromItsStore() throws {
        engine.details["/o/z.gpkg#9"] = FakeOverlayEngine.details(zone, geoPackage: "/o/z.gpkg", title: "Zone")
        let row = try XCTUnwrap(FileOverlays.details(
            FakeOverlayEngine.details(zone, geoPackage: "/o/z.gpkg"), clickPoint: nil)).feature
        inspector.inspect(row: row)
        XCTAssertEqual(engine.detailsAsked.map(\.geoPackage), ["/o/z.gpkg"])
        XCTAssertEqual(engine.detailsAsked.map(\.fid), [9])
        XCTAssertEqual(inspector.inspected?.title, "Zone")
        XCTAssertNil(inspector.inspected?.clickPoint, "no click")
    }

    func testTheEyeHidesItInItsStore() throws {
        let d = try XCTUnwrap(FileOverlays.details(FakeOverlayEngine.details(pier), clickPoint: nil))
        inspector.inspect(d)
        inspector.hide(d)
        XCTAssertEqual(engine.featureVisibility.map(\.fid), [7])
        XCTAssertEqual(engine.featureVisibility.map(\.visible), [false])
        XCTAssertEqual(inspector.inspected?.feature.visible, false)
    }

    func testTheLabelGoesOnThenOff() throws {
        let d = try XCTUnwrap(FileOverlays.details(
            FakeOverlayEngine.details(zone, geoPackage: "/o/z.gpkg"), clickPoint: nil))
        XCTAssertFalse(inspector.labelShown(d))
        inspector.toggleLabel(d)
        XCTAssertTrue(inspector.labelShown(d))
        inspector.toggleLabel(d)
        XCTAssertFalse(inspector.labelShown(d))
        XCTAssertEqual(engine.labels.map(\.visible), [true, false])
        XCTAssertEqual(engine.labels.map(\.geoPackage), ["/o/z.gpkg", "/o/z.gpkg"])
        XCTAssertEqual(engine.labels.map(\.fid), [9, 9])
    }

    func testTheRawBoxIsKept() {
        XCTAssertFalse(inspector.rawRemarks)
        inspector.rawRemarks = true
        XCTAssertTrue(FeatureInspector(overlays: files, settings: settings).rawRemarks)
    }
}
