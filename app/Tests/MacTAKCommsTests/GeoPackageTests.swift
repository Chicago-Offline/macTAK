// G4.2b: GeoPackages, as ATAK 5.5 imports them —
//
// - the kernel GeoPackageImportResolver, its "gpkg" registered for the
//   Import Manager's file browser: a name ending "gpkg" (no dot)
//   that is a GeoPackage (an SQLite header and a gpkg_contents table),
//   read without changing the file; sorted to the ATAK directory itself,
//   to the file-sorted listeners only, as "GeoPackage",
//   application/octet-stream; registered at run time, after the TXT
//   resolvers;
// - GeoPackageImporter's notices: "Starting Import", then "Finished
//   Import", "Skipped Duplicate Import" or "Failed Import"; ZOOM_TO_FILE
//   goes to the file's handler whatever the result; HIDE_FILE goes to the
//   engine;
// - the "Geopackage" lists: one per file, its root folders under it, no
//   GoTo; delete takes the file off the map and the disk, a row's delete
//   does nothing;
// - the whole chain, ImportFileTask to the engine; and FileOverlays' goTo
//   (notices, ImportFileSortedListener) reaching a GeoPackage's handler.

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

@MainActor
final class GeoPackageTests: XCTestCase {
    private var dir: URL!
    private var atak: URL { dir.appendingPathComponent("atak") }

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("geopackage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: atak, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// An SQLite file at `name` under the test directory, with a
    /// gpkg_contents table when `contents`.
    @discardableResult
    private func sqlite(_ name: String, contents: Bool = true) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let schema = contents ? "CREATE TABLE gpkg_contents (table_name TEXT);" : "CREATE TABLE other (x INTEGER);"
        _ = try SQLiteDatabase(url: url, schema: schema + "PRAGMA journal_mode=DELETE;")
        return url
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// The importer on a fake engine whose layers are open.
    private func importer(_ manager: ImporterManager? = nil) -> (GeoPackageImporter, FakeGeoPackageEngine) {
        let engine = FakeGeoPackageEngine()
        let importer = GeoPackageImporter(atakDir: atak, importers: manager)
        importer.attach(engine)
        return (importer, engine)
    }

    // MARK: - the resolver

    func testTheResolverMatchesAGpkgEndingThatIsAGeoPackage() throws {
        let r = GeoPackageImportResolver(atakDir: atak)
        XCTAssertTrue(r.match(try sqlite("a.gpkg")))
        XCTAssertTrue(r.match(try sqlite("B.GPKG")), "the ending in any case")
        XCTAssertTrue(r.match(try sqlite("cgpkg")), "\"gpkg\" has no dot")
        XCTAssertFalse(r.match(try sqlite("d.gpkg", contents: false)), "no gpkg_contents")
        XCTAssertFalse(r.match(try sqlite("e.sqlite")))
        let text = dir.appendingPathComponent("f.gpkg")
        try Data("not a database".utf8).write(to: text)
        XCTAssertFalse(r.match(text))
        let folder = dir.appendingPathComponent("g.gpkg")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertFalse(r.match(folder), "a directory")
        XCTAssertEqual(r.contentType, "GeoPackage")
        XCTAssertEqual(r.mimeType, "application/octet-stream")
        XCTAssertEqual(r.displayableName, "GeoPackage Feature Layer")
    }

    func testIsGeoPackageLeavesTheFileAsItIs() throws {
        let file = try sqlite("a.gpkg")
        let before = try Data(contentsOf: file)
        let date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        XCTAssertTrue(GeoPackageImportResolver.isGeoPackage(file))
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, date)
        XCTAssertFalse(exists(URL(fileURLWithPath: file.path + "-wal")), "no WAL file")
    }

    func testASortGoesToTheAtakDirectoryAndOnlyToTheFileSortedListeners() throws {
        let r = GeoPackageImportResolver(atakDir: atak)
        let log = SortLog()
        r.addFileSortedListener(log)
        r.addFileImportedListener(log)
        let src = try sqlite("in/a.gpkg")
        XCTAssertTrue(r.beginImport(src, flags: [.importCopy]))
        XCTAssertTrue(exists(atak.appendingPathComponent("a.gpkg")))
        XCTAssertEqual(log.events, ["sorted GeoPackage application/octet-stream"], "no import listeners")
        XCTAssertFalse(r.fileSorted, "the override skips the base's onFileSorted")
        XCTAssertEqual(r.destinationPath(for: URL(fileURLWithPath: "/x/A.GPKG"))?.lastPathComponent, "A.GPKGgpkg",
                       "the ending is appended, case-sensitively")
    }

    func testItSortsWithTheRunTimeResolversBeforeKmz() throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        let (importer, _) = importer()
        resolvers.addImporterClass(importer.resolver)
        let sorters = resolvers.kernelSorters()
        defer { resolvers.cleanup(sorters) }
        let names = sorters.map { String(describing: type(of: $0)) }
        let at = try XCTUnwrap(names.firstIndex(of: "GeoPackageImportResolver"))
        XCTAssertLessThan(names.firstIndex(of: "ImportSHPZResolver") ?? .max, at)
        XCTAssertLessThan(at, names.firstIndex(of: "ImportKMZResolver") ?? -1)
    }

    func testAddingItRegistersGpkgForTheFileBrowser() throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        XCTAssertFalse(resolvers.supportedExtensions.contains("gpkg"))
        XCTAssertTrue(resolvers.supportedExtensions.isSuperset(of: ["kml", "kmz", "shp", "gpx", "geojson", "gml"]))
        let (importer, _) = importer()
        resolvers.addImporterClass(importer.resolver)
        XCTAssertTrue(resolvers.supportedExtensions.contains("gpkg"), "registerExtension")
        resolvers.removeImporterClass(importer.resolver)
        XCTAssertFalse(resolvers.supportedExtensions.contains("gpkg"), "unregisterExtension")
    }

    // MARK: - the importer's notices

    func testAShownImportSaysFinishedOrSkippedOrFailed() throws {
        let (importer, engine) = importer()
        let notices = Notices()
        importer.notifier = notices
        let cases: [(String, String, NoticeTone, Bool)] = [
            ("SUCCESS", "Finished Import: a.gpkg", .green, true),
            ("IGNORE", "Skipped Duplicate Import: a.gpkg", .green, true),
            ("FAILURE", "Failed Import: a.gpkg", .red, false),
        ]
        for (result, title, tone, zooms) in cases {
            notices.posted = []
            let file = atak.appendingPathComponent("a.gpkg")
            XCTAssertEqual(importer.importData(file, mime: "application/octet-stream",
                                               options: ImportOptions(showNotifications: true)), .success)
            XCTAssertEqual(engine.imported.last?.path, file.path)
            XCTAssertEqual(notices.posted.map(\.title), ["Starting Import: a.gpkg"])
            XCTAssertEqual(notices.posted.first?.tone, .blue)
            engine.results = [(file.path, result)]
            let before = importer.revision
            importer.poll()
            XCTAssertEqual(notices.posted.map(\.title), ["Starting Import: a.gpkg", title], result)
            XCTAssertEqual(notices.posted[0].id, notices.posted[1].id, "the same notice, updated")
            XCTAssertEqual(notices.posted[1].tone, tone, result)
            XCTAssertEqual(notices.posted[1].zoomTo, zooms ? file.path : nil, result)
            XCTAssertGreaterThan(importer.revision, before, "the Overlay Manager rebuilds")
        }
    }

    func testZoomToFileGoesToTheHandlerWhateverTheResult() throws {
        let (importer, engine) = importer()
        var fitted: [[CotPoint]] = []
        importer.fit = { fitted.append($0) }
        let file = atak.appendingPathComponent("a.gpkg")
        engine.bounds[file.path] = "-122.4462,37.7948,-122.4438,37.7952"
        _ = importer.importData(file, mime: "application/octet-stream", options: ImportOptions(zoomToFile: true))
        engine.results = [(file.path, "IGNORE")]
        importer.poll()
        XCTAssertEqual(fitted.count, 1)
        XCTAssertEqual(fitted.first?.map(\.lat).max(), 37.7952)

        let gone = atak.appendingPathComponent("gone.gpkg")
        _ = importer.importData(gone, mime: "application/octet-stream", options: ImportOptions(zoomToFile: true))
        engine.results = [(gone.path, "FAILURE")]
        importer.poll()
        XCTAssertEqual(fitted.count, 1, "no handler, no bounds: nowhere to go")
    }

    func testAQuietImportPostsNothingAndHideFileGoesToTheEngine() throws {
        let (importer, engine) = importer()
        let notices = Notices()
        importer.notifier = notices
        let file = atak.appendingPathComponent("a.gpkg")
        _ = importer.importData(file, mime: "application/octet-stream", options: ImportOptions(hideFile: true))
        XCTAssertEqual(engine.imported.first?.hide, true)
        engine.results = [(file.path, "SUCCESS")]
        importer.poll()
        XCTAssertEqual(notices.posted.count, 0)
    }

    func testOnlyFileUrisAndOnlyOnceTheEngineIsThere() throws {
        let (importer, _) = importer()
        XCTAssertEqual(importer.importData(URL(string: "https://example.invalid/a.gpkg")!, mime: "", options: .init()),
                       .failure)
        let detached = GeoPackageImporter(atakDir: atak)
        XCTAssertEqual(detached.importData(atak.appendingPathComponent("a.gpkg"), mime: "", options: .init()), .failure)
    }

    // MARK: - the "Geopackage" lists

    func testAListPerFileItsRootsUnderItWithNoGoTo() throws {
        let (importer, engine) = importer()
        engine.roots = FakeOverlayEngine.row("/atak/b.gpkg", "gpkg", "roads", child: 1, descendant: 7)
            + FakeOverlayEngine.row("/atak/b.gpkg", "gpkg", "rivers", inView: false)
            + FakeOverlayEngine.row("/atak/a.gpkg", "gpkg", "line", shown: false)
        let lists = importer.lists()
        XCTAssertEqual(lists.map(\.title), ["b.gpkg", "a.gpkg"], "in the layers' order")
        XCTAssertEqual(lists.map(\.geoPackage), ["/atak/b.gpkg", "/atak/a.gpkg"])
        XCTAssertEqual(lists.first?.icon, OverlayTree.drawable("gpkg"))
        XCTAssertEqual(lists.first?.rows.map(\.folder), ["roads"], "a row out of view is dropped")
        XCTAssertEqual(lists.first?.rows.first?.store, .geoPackage)
        XCTAssertNil(lists.first?.rows.first?.bounds, "a GeoPackage's row has no GoTo")
        XCTAssertEqual(lists.last?.rows.first?.visible, false)
    }

    func testVisibilityByRowAndByFile() throws {
        let (importer, engine) = importer()
        let row = FileOverlayRow(path: "/atak/a.gpkg", folder: "line", visible: true, childCount: 1,
                                 descendantCount: 1, bounds: nil, store: .geoPackage)
        importer.setVisible(row, false)
        importer.setVisible(path: "/atak/a.gpkg", true)
        XCTAssertEqual(engine.visibility.map(\.trail), [["line"], nil])
        XCTAssertEqual(engine.visibility.map(\.visible), [false, true])
    }

    func testDeleteTakesTheFileOffTheMapAndTheDiskButARowDeletesNothing() throws {
        let (importer, engine) = importer()
        let file = try sqlite("atak/a.gpkg")
        importer.delete(FileOverlayRow(path: file.path, folder: "line", visible: true, childCount: 1,
                                       descendantCount: 1, bounds: nil, store: .geoPackage))
        XCTAssertEqual(engine.deleted, [], "the row can't find its file")
        XCTAssertTrue(exists(file))
        importer.delete(path: file.path)
        XCTAssertEqual(engine.deleted, [file.path])
        XCTAssertFalse(exists(file))
    }

    // MARK: - the chain, and the handler

    func testAnImportedFileReachesTheEngineThroughTheChain() async throws {
        let manager = ImporterManager()
        let resolvers = ImportResolvers(atakDir: atak, importers: manager)
        let (importer, engine) = importer(manager)
        resolvers.addImporterClass(importer.resolver)
        let src = try sqlite("in/a.gpkg")
        let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
        XCTAssertTrue(result.isSuccess, result.error ?? "")
        let dest = atak.appendingPathComponent("a.gpkg")
        XCTAssertEqual(result.file?.path, dest.path)
        XCTAssertEqual(result.type, "PKG", "5.5 drops the extension's first character, here a letter")
        let deadline = Date().addingTimeInterval(5)
        while engine.imported.isEmpty && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(engine.imported.map(\.path), [dest.path])
    }

    func testFileOverlaysGoToReachesAGeoPackagesHandler() async throws {
        let (importer, engine) = importer()
        let overlayEngine = FakeOverlayEngine()
        overlayEngine.stored = []
        let overlays = FileOverlays(atakDir: atak)
        overlays.scanWhenReady(overlayEngine)
        overlays.geoPackages = importer
        var fitted = 0
        importer.fit = { _ in fitted += 1 }
        engine.bounds["/atak/a.gpkg"] = "-122.4462,37.7948,-122.4438,37.7952"
        overlays.goTo(path: "/atak/a.gpkg")
        XCTAssertEqual(fitted, 1)
        overlays.goTo(path: "/atak/none.gpkg")
        XCTAssertEqual(fitted, 1)
    }
}

/// The engine's GeoPackage layers, as the tests see them.
@MainActor
final class FakeGeoPackageEngine: GeoPackageEngine {
    var imported: [(path: String, hide: Bool)] = []
    var deleted: [String] = []
    var visibility: [(path: String, trail: [String]?, visible: Bool)] = []
    var children: [String: [String]] = [:]
    var found: [String] = []
    /// What geoPackageResults hands out next.
    var results: [(path: String, result: String)] = []
    /// GeoPackages.roots' rows, eight fields each.
    var roots: [String] = []
    var bounds: [String: String] = [:]

    func importGeoPackage(path: String, hide: Bool) { imported.append((path, hide)) }
    func deleteGeoPackage(path: String) { deleted.append(path) }
    func setGeoPackageVisible(path: String, trail: [String]?, visible: Bool) {
        visibility.append((path, trail, visible))
    }

    func geoPackageChildren(path: String, trail: [String], from: (lat: Double, lon: Double)?) -> [String]? {
        children[path + "#" + trail.joined(separator: "/")] ?? []
    }

    func findGeoPackageFeatures(path: String, terms: String,
                                box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? {
        found
    }

    func geoPackageResults() -> [(path: String, result: String)] {
        defer { results = [] }
        return results
    }

    func geoPackageRoots(box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? { roots }
    func geoPackageBounds(path: String) -> String? { bounds[path] }
}

private final class Notices: ImportNotifier {
    var posted: [(id: String, title: String, tone: NoticeTone, zoomTo: String?)] = []

    func post(id: String, title: String, message: String?, tone: NoticeTone, zoomTo: String?) {
        posted.append((id, title, tone, zoomTo))
    }
}

private final class SortLog: FileSortedListener, ImportListener, @unchecked Sendable {
    var events: [String] = []
    func onFileSorted(_ n: ImportResolver.FileSortedNotification) { events.append("sorted \(n.contentType) \(n.mimeType)") }
    func onFileImported(src: URL, dst: URL, flags: Set<ImportResolver.SortFlag>) { events.append("imported") }
}
