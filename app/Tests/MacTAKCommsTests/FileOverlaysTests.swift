// The file overlays' launch scan (G4.1a): 5.5's content sources
// (SpatialDbContentSource and WktMapComponent's eight), OverlaysScanner and
// WktMapComponent's refresh, against the rules read at the pin.

import Foundation
import XCTest
@testable import MacTAKComms

final class FileOverlaysTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("file-overlays-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: overlays, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var overlays: URL { dir.appendingPathComponent("overlays") }

    @discardableResult
    private func file(_ path: String, _ data: Data = Data("x".utf8)) throws -> URL {
        let url = overlays.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func zip(_ names: String...) -> Data {
        var z = ZipWriter()
        for n in names { z.add(n, "x") }
        return z.archive()
    }

    // MARK: - the content sources

    func testWktMapComponentsSourcesInItsScanOrder() {
        // HashMap<String, ContentSource> keyed by getType, iterated as 5.5 does
        XCTAssertEqual(SpatialDbContentSource.all.map(\.type), ["lpt", "GML", "drw", "shp", "MVT", "kml", "GeoJSON", "GPX"])
        XCTAssertTrue(SpatialDbContentSource.all.allSatisfy { $0.fileDirectoryName == "overlays" })
    }

    func testEachSourceAcceptsItsExtensionsInAnyCase() throws {
        let cases: [(SpatialDbContentSource, [String], String)] = [
            (.kml, ["a.kml", "b.KMZ"], "ogr"), (.shapefile, ["a.shp"], "ogr"), (.gpx, ["a.Gpx"], "ogr"),
            (.gml, ["a.gml"], "ogr"), (.geoJSON, ["a.geojson"], "ogr"), (.lpt, ["a.LPT"], "falconview"),
            (.drw, ["a.drw"], "falconview"), (.mvt, ["a.mvt", "b.mbtiles"], "MVT"),
        ]
        for (src, names, hint) in cases {
            for name in names {
                let url = try file(name)
                XCTAssertEqual(src.processAccept(url, depth: 1), .accept, "\(src.type) \(name)")
                XCTAssertEqual(src.providerHint(for: url), hint, "\(src.type) \(name)")
            }
            XCTAssertEqual(src.processAccept(try file("other.txt"), depth: 1), .reject, src.type)
        }
    }

    func testADirectoryIsRecursedAndAMissingFileRejected() {
        for src in SpatialDbContentSource.all {
            XCTAssertEqual(src.processAccept(overlays, depth: 0), .recurse, src.type)
            XCTAssertEqual(src.processAccept(overlays.appendingPathComponent("gone.kml"), depth: 1), .reject, src.type)
        }
    }

    func testAZipIsAcceptedOnlyByTheSourcesWhoseEntryItHolds() throws {
        let shpZip = try file("roads.zip", zip("roads/roads.SHP", "roads/roads.dbf"))
        XCTAssertEqual(SpatialDbContentSource.shapefile.processAccept(shpZip, depth: 1), .accept)
        XCTAssertEqual(SpatialDbContentSource.shapefile.providerHint(for: shpZip), "shp-zipped")
        XCTAssertEqual(SpatialDbContentSource.gml.processAccept(shpZip, depth: 1), .reject)
        XCTAssertEqual(SpatialDbContentSource.geoJSON.processAccept(shpZip, depth: 1), .reject)
        XCTAssertEqual(SpatialDbContentSource.kml.processAccept(shpZip, depth: 1), .reject)

        let gmlZip = try file("areas.zip", zip("areas.gml"))
        XCTAssertEqual(SpatialDbContentSource.gml.providerHint(for: gmlZip), "gml-zipped")
        XCTAssertEqual(SpatialDbContentSource.gml.processAccept(gmlZip, depth: 1), .accept)
        let jsonZip = try file("points.zip", zip("points.geojson"))
        XCTAssertEqual(SpatialDbContentSource.geoJSON.processAccept(jsonZip, depth: 1), .accept)
        XCTAssertEqual(SpatialDbContentSource.geoJSON.providerHint(for: jsonZip), "geojson-zipped")

        // not a zip at all: no source takes it
        let junk = try file("junk.zip")
        XCTAssertTrue(SpatialDbContentSource.all.allSatisfy { $0.processAccept(junk, depth: 1) == .reject })
    }

    // MARK: - the scan

    func testFullScanParsesWhatTheStoreLacksWithEachSourcesProvider() throws {
        let kml = try file("a.kml")
        let lpt = try file("sub/deeper/b.lpt")
        let kept = try file("c.gpx")
        try file("notes.txt")
        let plan = OverlaysScanner.fullScan(atakDir: dir, stored: [kept.path])
        XCTAssertEqual(plan.removals, [])
        XCTAssertEqual(Set(plan.adds.map(\.path)), [kml.path, lpt.path])
        XCTAssertEqual(plan.adds.first { $0.path == lpt.path }?.hint, "falconview")
        XCTAssertEqual(plan.adds.first { $0.path == kml.path }?.hint, "ogr")
    }

    func testRefreshDropsStoredFilesThatAreGone() throws {
        let here = try file("here.kml")
        let gone = overlays.appendingPathComponent("gone.kml").path
        let elsewhere = "/nowhere/imported-in-place.shp"
        let plan = OverlaysScanner.fullScan(atakDir: dir, stored: [here.path, gone, elsewhere])
        XCTAssertEqual(plan.removals, [gone, elsewhere])
        XCTAssertEqual(plan.adds, [])
    }

    func testAZipHoldingTwoFormatsGoesToBothSourcesInScanOrder() throws {
        let both = try file("both.zip", zip("x.shp", "y.gml"))
        let plan = OverlaysScanner.fullScan(atakDir: dir, stored: [])
        // GML is visited before shp; the second add refreshes the file in the store
        XCTAssertEqual(plan.adds, [OverlaysScanner.Add(path: both.path, hint: "gml-zipped", type: "GML"),
                                   OverlaysScanner.Add(path: both.path, hint: "shp-zipped", type: "shp")])
    }

    func testNoOverlaysDirectoryScansNothing() throws {
        try FileManager.default.removeItem(at: overlays)
        XCTAssertEqual(OverlaysScanner.fullScan(atakDir: dir, stored: []), OverlaysScanner.Plan())
    }

    // MARK: - FileOverlays

    @MainActor
    func testScansOnceTheStoreOpensAndOnlyOnce() async throws {
        let kml = try file("a.kml")
        let engine = FakeOverlayEngine()
        let overlays = FileOverlays(atakDir: dir)
        XCTAssertFalse(overlays.scanWhenReady(engine), "the store isn't open yet")
        engine.stored = [("/gone/old.kml", "kml")]
        XCTAssertTrue(overlays.scanWhenReady(engine))
        try await waitUntil { !engine.added.isEmpty }
        XCTAssertEqual(engine.removed, ["/gone/old.kml"])
        XCTAssertEqual(engine.added.map(\.path), [kml.path])
        XCTAssertTrue(overlays.scanWhenReady(engine))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(engine.added.count, 1, "a second call doesn't scan again")
    }

    func testTheAppDirectoryKeepsASuiteApart() throws {
        let app = try FileOverlays.appDirectory(suite: nil)
        XCTAssertEqual(app.lastPathComponent, "macTAK")
        let suite = "file-overlays-test-\(UUID().uuidString)"
        let copy = try FileOverlays.appDirectory(suite: suite)
        defer { try? FileManager.default.removeItem(at: copy) }
        XCTAssertEqual(copy.path, app.appendingPathComponent("suites/\(suite)").path)
    }

    @MainActor
    private func waitUntil(_ done: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !done() {
            if Date() > deadline { XCTFail("timed out"); return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

@MainActor
private final class FakeOverlayEngine: OverlayEngine {
    var stored: [(path: String, type: String)]?
    var added: [(path: String, hint: String)] = []
    var removed: [String] = []

    func addOverlay(path: String, hint: String) { added.append((path, hint)) }
    func removeOverlay(path: String) { removed.append(path) }
    func overlays() -> [(path: String, type: String)]? { stored }
}
