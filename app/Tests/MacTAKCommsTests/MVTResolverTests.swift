// The MVT import resolvers (G4.4b): 5.5's two ImportMVTResolvers, ".mvt"
// and ".mbtiles", their match (the engine's feature-content parse with the
// hint "MVT"), content and MIME types, names, place in GetKernelSorters and
// icon. 5.5 registers no "MVT" provider, so the parse answers no and a
// vector .mbtiles matches neither (dev/g4/test/mvt.sh shows it on the
// engine); with a parse that answers yes, one imports to the store with
// the "MVT" hint, as 5.5's would.

import Foundation
import XCTest
@testable import MacTAKComms

final class MVTResolverTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mvt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var atak: URL { dir.appendingPathComponent("atak") }
    private var overlays: URL { atak.appendingPathComponent("overlays") }

    private func file(_ path: String) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not read here".utf8).write(to: url)
        return url
    }

    // MARK: - match

    func testEachMatchesItsExtensionWhenTheEngineParsesItAsMVT() throws {
        let asked = Parses()
        let parses: FeatureContentParses = { path, hint in
            asked.add(path, hint)
            return true
        }
        let mvt = ImportMVTResolver(displayName: "Mapbox Vector Tiles", destinationDir: overlays,
                                    featureContentParses: parses)
        let mbtiles = ImportMVTResolver(ext: ".mbtiles", displayName: "Mapbox Vector Tiles",
                                        destinationDir: overlays, featureContentParses: parses)
        let tile = try file("a.MVT"), tiles = try file("b.mbtiles")
        XCTAssertTrue(mvt.match(tile), "the extension in any case")
        XCTAssertFalse(mvt.match(tiles))
        XCTAssertTrue(mbtiles.match(tiles))
        XCTAssertFalse(mbtiles.match(tile))
        XCTAssertEqual(asked.list, ["\(tile.path) MVT", "\(tiles.path) MVT"],
                       "the engine is asked only for the resolver's own extension, with the hint MVT")
        for r in [mvt, mbtiles] {
            XCTAssertEqual(r.contentType, "MVT")
            XCTAssertEqual(r.mimeType, "application/vnd.mapbox-vector-tile")
        }
    }

    func testNeitherMatchesWhenTheEngineDoesntParseIt() throws {
        let tiles = try file("b.mbtiles"), tile = try file("a.mvt")
        // 5.5's case: no "MVT" provider is registered, so the parse is null
        XCTAssertFalse(ImportMVTResolver(ext: ".mbtiles", displayName: "Mapbox Vector Tiles",
                                         destinationDir: overlays) { _, _ in false }.match(tiles))
        XCTAssertFalse(ImportMVTResolver(displayName: "Mapbox Vector Tiles", destinationDir: overlays) { _, _ in false }
            .match(tile))
        XCTAssertFalse(ImportMVTResolver(displayName: "Mapbox Vector Tiles", destinationDir: overlays,
                                         featureContentParses: nil).match(tile), "no engine")
    }

    // MARK: - GetKernelSorters

    @MainActor
    func testTheyTakeTheirPlacesAndNamesIn55sList() throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        resolvers.featureContentParses = { _, _ in true }
        let sorters = resolvers.kernelSorters()
        let first = try XCTUnwrap(sorters.firstIndex { $0 is ImportMVTResolver })
        XCTAssertTrue(sorters[first - 1] is ImportLPTResolver, "MVT right after LPT")
        let second = try XCTUnwrap(sorters[(first + 1)...].first { $0 is ImportMVTResolver })
        XCTAssertTrue(sorters[first + 1] === second, "then the .mbtiles one")
        XCTAssertTrue(sorters[first + 2] is ImportSHPResolver, "then the shapefile resolver, of those ported")
        XCTAssertEqual(sorters[first].ext, ".mvt")
        XCTAssertEqual(second.ext, ".mbtiles")
        for r in [sorters[first], second] {
            XCTAssertEqual(r.displayableName, "Mapbox Vector Tiles")
            XCTAssertEqual(r.destinationDir?.path, overlays.path)
        }
        XCTAssertTrue(second.match(try file("in/x.mbtiles")), "the resolvers' parse reaches them")
        resolvers.cleanup(sorters)
    }

    // MARK: - icon

    func testTheContentSourceTakes55sDrawable() {
        XCTAssertEqual(SpatialDbContentSource.mvt.iconPath, "android.resource://com.atakmap.app.civ/ic_mvt")
    }

    // MARK: - through the chain

    @MainActor
    func testAVectorMBTilesImportsOnlyWhenTheEngineParsesItAsMVT() async throws {
        let manager = ImporterManager()
        let model = FileOverlays(atakDir: atak, importers: manager)
        let engine = FakeOverlayEngine()
        engine.stored = []
        var scanned = false
        model.onScanned = { scanned = true }
        XCTAssertTrue(model.scanWhenReady(engine))
        try await waitUntil { scanned }
        let resolvers = ImportResolvers(atakDir: atak, importers: manager)
        let src = try file("in/tiles.mbtiles")

        // as in 5.5: no resolver ported so far takes it
        resolvers.featureContentParses = { _, _ in false }
        let refused = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
        XCTAssertFalse(refused.isSuccess)
        XCTAssertFalse(FileManager.default.fileExists(atPath: overlays.appendingPathComponent("tiles.mbtiles").path))
        XCTAssertTrue(engine.imported.isEmpty)

        // with an "MVT" provider, it goes to the store with MvtSpatialDb's hint
        resolvers.featureContentParses = { _, _ in true }
        let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
        XCTAssertTrue(result.isSuccess, result.error ?? "")
        let dest = overlays.appendingPathComponent("tiles.mbtiles")
        XCTAssertEqual(result.file?.path, dest.path)
        try await waitUntil { engine.imported.count == 1 }
        XCTAssertEqual(engine.imported.last?.path, dest.path)
        XCTAssertEqual(engine.imported.last?.hint, "MVT")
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

private final class Parses: @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [String] = []
    var list: [String] { lock.withLock { asked } }
    func add(_ path: String, _ hint: String) { lock.withLock { asked.append("\(path) \(hint)") } }
}
