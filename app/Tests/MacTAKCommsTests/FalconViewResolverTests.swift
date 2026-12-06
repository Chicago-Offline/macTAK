// The FalconView import resolvers (G4.3): DRW and LPT, as 5.5's match
// (an Access table with a row, asked of the engine), content types, names,
// place in GetKernelSorters and icons, and each imported through the whole
// chain to the overlay store with the "falconview" provider hint.

import Foundation
import XCTest
@testable import MacTAKComms

final class FalconViewResolverTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("falconview-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var atak: URL { dir.appendingPathComponent("atak") }
    private var overlays: URL { atak.appendingPathComponent("overlays") }

    @discardableResult
    private func file(_ path: String) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not read here".utf8).write(to: url)
        return url
    }

    // MARK: - match

    func testDrwMatchesWhenItsMainTableHasARow() throws {
        let asked = Queries()
        let r = ImportDRWResolver(displayName: "DRW File", destinationDir: overlays) { path, table in
            asked.add(path, table)
            return true
        }
        let drw = try file("a.DRW")
        XCTAssertTrue(r.match(drw), "the extension in any case")
        XCTAssertFalse(r.match(try file("b.lpt")))
        XCTAssertEqual(asked.list, ["\(drw.path) Main"], "the engine is asked only for a .drw, of table Main")
        XCTAssertFalse(ImportDRWResolver(displayName: "DRW File", destinationDir: overlays) { _, _ in false }
            .match(drw), "no row, or not an Access database")
        XCTAssertFalse(ImportDRWResolver(displayName: "DRW File", destinationDir: overlays, msAccessHasRows: nil)
            .match(drw), "no engine")
        XCTAssertEqual(r.contentType, "DRW")
        XCTAssertEqual(r.mimeType, "application/x-msaccess")
    }

    func testLptMatchesWhenItsPointsTableHasARow() throws {
        let asked = Queries()
        let r = ImportLPTResolver(displayName: "GPX File", destinationDir: overlays) { path, table in
            asked.add(path, table)
            return true
        }
        let lpt = try file("a.lpt")
        XCTAssertTrue(r.match(lpt))
        XCTAssertFalse(r.match(try file("b.drw")))
        XCTAssertEqual(asked.list, ["\(lpt.path) Points"], "the engine is asked only for a .lpt, of table Points")
        XCTAssertFalse(ImportLPTResolver(displayName: "GPX File", destinationDir: overlays) { _, _ in false }
            .match(lpt))
        XCTAssertFalse(ImportLPTResolver(displayName: "GPX File", destinationDir: overlays, msAccessHasRows: nil)
            .match(lpt), "no engine")
        XCTAssertEqual(r.contentType, "LPT")
        XCTAssertEqual(r.mimeType, "application/x-msaccess")
    }

    // MARK: - GetKernelSorters

    @MainActor
    func testTheyTakeTheirPlacesAndNamesIn55sList() throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        resolvers.msAccessHasRows = { _, _ in true }
        let sorters = resolvers.kernelSorters()
        let drw = try XCTUnwrap(sorters.firstIndex { $0 is ImportDRWResolver })
        let lpt = try XCTUnwrap(sorters.firstIndex { $0 is ImportLPTResolver })
        XCTAssertTrue(sorters[drw - 1] is ImportCotResolver, "DRW right after CoT (G4.5a), of those ported")
        XCTAssertTrue(sorters[lpt - 1] is ImportGPXRouteResolver, "LPT right after the GPX route resolver")
        XCTAssertTrue(sorters[lpt + 1] is ImportMVTResolver, "then MVT (G4.4b)")
        XCTAssertEqual(sorters[drw].displayableName, "DRW File")
        XCTAssertEqual(sorters[lpt].displayableName, "GPX File", "5.5 passes R.string.gpx_file")
        XCTAssertEqual(sorters[drw].destinationDir?.path, overlays.path)
        XCTAssertEqual(sorters[lpt].destinationDir?.path, overlays.path)
        XCTAssertTrue(sorters[lpt].match(try file("in/x.lpt")), "the resolvers' query reaches them")
        resolvers.cleanup(sorters)
    }

    // MARK: - icons

    func testTheContentSourcesTake55sDrawables() {
        XCTAssertEqual(SpatialDbContentSource.lpt.iconPath, "android.resource://com.atakmap.app.civ/ic_falconview_lpt")
        XCTAssertEqual(SpatialDbContentSource.drw.iconPath, "android.resource://com.atakmap.app.civ/ic_falconview_drw")
    }

    // MARK: - through the chain

    @MainActor
    func testEachImportsToTheStoreWithTheFalconViewProvider() async throws {
        let manager = ImporterManager()
        let model = FileOverlays(atakDir: atak, importers: manager)
        let engine = FakeOverlayEngine()
        engine.stored = []
        var scanned = false
        model.onScanned = { scanned = true }
        XCTAssertTrue(model.scanWhenReady(engine))
        try await waitUntil { scanned }
        let resolvers = ImportResolvers(atakDir: atak, importers: manager)
        resolvers.msAccessHasRows = { _, _ in true }

        for (n, name) in ["a.drw", "b.lpt"].enumerated() {
            let src = try file("in/\(name)")
            let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
            XCTAssertTrue(result.isSuccess, "\(name): \(result.error ?? "")")
            let dest = overlays.appendingPathComponent(name)
            XCTAssertEqual(result.file?.path, dest.path)
            try await waitUntil { engine.imported.count == n + 1 }
            XCTAssertEqual(engine.imported.last?.path, dest.path)
            XCTAssertEqual(engine.imported.last?.hint, "falconview", name)
        }

        // an Access file with no rows matches nothing
        resolvers.msAccessHasRows = { _, _ in false }
        let empty = try file("in/c.drw")
        let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(empty.path)
        XCTAssertFalse(result.isSuccess)
        XCTAssertFalse(FileManager.default.fileExists(atPath: overlays.appendingPathComponent("c.drw").path))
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

private final class Queries: @unchecked Sendable {
    private let lock = NSLock()
    private var queries: [String] = []
    var list: [String] { lock.withLock { queries } }
    func add(_ path: String, _ table: String) { lock.withLock { queries.append("\(path) \(table)") } }
}
