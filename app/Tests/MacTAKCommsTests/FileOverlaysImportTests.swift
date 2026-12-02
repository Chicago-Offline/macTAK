// G4.1c: what an imported file's parse leads to, and the File Overlays
// rows' actions, as 5.5 does them:
//
// - SpatialDbContentSource.importData's notices: "Starting Import", then
//   the same notice "Finished Import" (its tap zooms to the file) or
//   "Failed Import"; processFile's "Error processing file" on any failed
//   parse, the launch scan's too; ZOOM_TO_FILE fits the file's bounds on
//   success only;
// - NotifyingImportListener's "Finished Import: <original name>", only
//   with SHOW_NOTIFICATIONS; ImportFileSortedListener goes to a sorted file
//   the store already has, whatever the flags; ImportResolvers attaches
//   both, the sorted listener before the receiver;
// - the lists: one per content source in WktMapComponent's order, a row in
//   its source by the feature sets' type, only rows in the view's box;
// - visibility: a row sets its root folder, a source list every file of its
//   type (those out of view too); delete: a row's file, a source's every
//   file, off the store and the disk (ImportReceiver.remove);
// - the Overlay Manager's rows: a source list is shown or hidden, never
//   partly; its eye and Multi-Select delete reach the store.

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

@MainActor
final class FileOverlaysImportTests: XCTestCase {
    private var dir: URL!
    private var overlaysDir: URL { dir.appendingPathComponent("overlays") }

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("file-overlays-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: overlaysDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// FileOverlays on a fake engine whose store is open (scanned).
    private func opened(manager: ImporterManager? = nil) async throws -> (FileOverlays, FakeOverlayEngine) {
        let engine = FakeOverlayEngine(), manager = manager ?? ImporterManager()
        engine.stored = []
        let overlays = FileOverlays(atakDir: dir, importers: manager)
        var scanned = false
        overlays.onScanned = { scanned = true }
        overlays.scanWhenReady(engine)
        let deadline = Date().addingTimeInterval(5)
        while !scanned && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(scanned)
        return (overlays, engine)
    }

    private func kml(_ name: String) throws -> URL {
        let url = overlaysDir.appendingPathComponent(name)
        try Data("<kml/>".utf8).write(to: url)
        return url
    }

    // MARK: - the parse's outcome

    func testAShownImportPostsStartingThenFinishedAndZooms() async throws {
        let (overlays, engine) = try await opened()
        let notices = Notices()
        overlays.notifier = notices
        var fitted: [[CotPoint]] = []
        overlays.fit = { fitted.append($0) }
        let file = try kml("a.kml")

        let options = ImportOptions(showNotifications: true, zoomToFile: true)
        XCTAssertEqual(overlays.importData(file, source: .kml, options: options), .success)
        XCTAssertEqual(engine.imported.map(\.path), [file.path])
        XCTAssertEqual(notices.posted.map(\.title), ["Starting Import: a.kml"])

        engine.roots = FakeOverlayEngine.row(file.path, "kml", "a")
        engine.results = [("import", file.path, true)]
        let before = overlays.revision
        overlays.poll()
        XCTAssertEqual(notices.posted.map(\.title), ["Starting Import: a.kml", "Finished Import: a.kml"])
        XCTAssertEqual(notices.posted[0].id, notices.posted[1].id, "the same notice, updated")
        XCTAssertEqual(notices.posted[1].tone, .green)
        XCTAssertEqual(notices.posted[1].zoomTo, file.path, "a tap zooms to the file")
        XCTAssertEqual(fitted.count, 1, "ZOOM_TO_FILE fits the file")
        XCTAssertEqual(fitted.first?.map(\.lat).max(), 37.795)
        XCTAssertGreaterThan(overlays.revision, before, "the Overlay Manager rebuilds")
    }

    func testAFailedImportSaysSoTwiceAndDoesNotZoom() async throws {
        let (overlays, engine) = try await opened()
        let notices = Notices()
        overlays.notifier = notices
        var fitted = 0
        overlays.fit = { _ in fitted += 1 }
        let file = try kml("bad.kml")
        _ = overlays.importData(file, source: .kml, options: ImportOptions(showNotifications: true, zoomToFile: true))
        engine.results = [("import", file.path, false)]
        overlays.poll()
        XCTAssertEqual(notices.posted.map(\.title),
                       ["Starting Import: bad.kml", "Error processing file: bad.kml", "Failed Import: bad.kml"])
        XCTAssertEqual(notices.posted[2].tone, .red)
        XCTAssertNil(notices.posted[2].zoomTo)
        XCTAssertEqual(fitted, 0)
    }

    func testAQuietImportPostsNothingButAFailedParse() async throws {
        let (overlays, engine) = try await opened()
        let notices = Notices()
        overlays.notifier = notices
        let file = try kml("quiet.kml")
        _ = overlays.importData(file, source: .kml, options: ImportOptions(hideFile: true))
        XCTAssertEqual(engine.imported.first?.hide, true, "HIDE_FILE goes to the engine")
        engine.results = [("import", file.path, true), ("add", "/scan/broken.kml", false), ("add", "/scan/ok.kml", true)]
        overlays.poll()
        XCTAssertEqual(notices.posted.map(\.title), ["Error processing file: broken.kml"],
                       "the launch scan's failed parse is the only notice")
    }

    func testNotifyingImportListenerOnlyWithShowNotifications() async throws {
        let notices = Notices()
        let listener = NotifyingImportListener(notifier: notices)
        let src = URL(fileURLWithPath: "/Downloads/x.kml"), dst = URL(fileURLWithPath: "/atak/overlays/x.kml")
        listener.onFileImported(src: src, dst: dst, flags: [.importMove])
        listener.onFileImported(src: src, dst: dst, flags: [.importMove, .showNotifications])
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(notices.posted.map(\.title), ["Finished Import: x.kml"])
        XCTAssertEqual(notices.posted.first?.tone, .blue)
        XCTAssertEqual(notices.posted.first?.zoomTo, dst.path)
    }

    func testTheSortedListenerGoesToAFileTheStoreHas() async throws {
        let (overlays, engine) = try await opened()
        var fitted = 0
        overlays.fit = { _ in fitted += 1 }
        engine.roots = FakeOverlayEngine.row("/atak/overlays/known.kml", "kml", "known")
        let n = { (path: String) in
            ImportResolver.FileSortedNotification(contentType: "KML", mimeType: "x", srcUri: path,
                                                  dstUri: URL(fileURLWithPath: path).absoluteString, sortFlags: [])
        }
        overlays.sortedListener.onFileSorted(n("/atak/overlays/new.kml"))
        overlays.sortedListener.onFileSorted(n("/atak/overlays/known.kml"))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(fitted, 1, "only the file the store already has")
    }

    func testTheResolversCarryTheAppsListenersInOrder() async throws {
        let manager = ImporterManager()
        let resolvers = ImportResolvers(atakDir: dir, importers: manager)
        let order = Order()
        resolvers.fileSortedListener = order
        resolvers.importListener = order
        let sorters = resolvers.kernelSorters()
        let resolver = try XCTUnwrap(sorters.first)
        let src = dir.appendingPathComponent("in.kml")
        try Data("<kml></kml>".utf8).write(to: src)
        XCTAssertTrue(resolver.beginImport(src, flags: [.importCopy]))
        XCTAssertEqual(order.events, ["sorted", "imported"])
        resolvers.cleanup(sorters)
        order.events = []
        _ = resolver.beginImport(src, flags: [.importCopy])
        XCTAssertEqual(order.events, [], "cleanup takes them off")
    }

    // MARK: - the lists

    func testListsAreTheSourcesInOrderWithTheirRowsInView() async throws {
        let (overlays, engine) = try await opened()
        engine.roots = FakeOverlayEngine.row("/o/a.kml", "kml", "a")
            + FakeOverlayEngine.row("/o/b.kml", "kml", "b", inView: false)
            + FakeOverlayEngine.row("/o/c.gpx", "GPX", "c", shown: false, child: 2, descendant: 7, bounds: "")
            + FakeOverlayEngine.row("/o/d.xyz", "other", "d")
        let box = (west: -123.0, south: 37.0, east: -122.0, north: 38.0)
        let lists = overlays.lists(in: box)
        XCTAssertEqual(engine.boxes.last??.west, -123)
        XCTAssertEqual(lists.map(\.title), ["LPT", "GML", "DRW", "Shapefile", "Mapbox Vector Tiles", "KML", "GeoJSON", "GPX"])
        let kmlRows = try XCTUnwrap(lists.first { $0.type == "kml" }).rows
        XCTAssertEqual(kmlRows.map(\.folder), ["a"], "b is out of view")
        XCTAssertEqual(kmlRows.first?.bounds, GeoBounds(south: 37.795, west: -122.446, north: 37.795, east: -122.444))
        let gpx = try XCTUnwrap(lists.first { $0.type == "GPX" }).rows.first
        XCTAssertEqual(gpx?.visible, false)
        XCTAssertEqual(gpx?.childCount, 2)
        XCTAssertEqual(gpx?.descendantCount, 7)
        XCTAssertNil(gpx?.bounds, "no geometry, no GoTo")
        XCTAssertEqual(lists.flatMap(\.rows).count, 2, "a type no source lists stays out")
    }

    func testVisibilityByRowAndBySource() async throws {
        let (overlays, engine) = try await opened()
        engine.roots = FakeOverlayEngine.row("/o/a.kml", "kml", "a") + FakeOverlayEngine.row("/o/a.kml", "kml", "a2")
            + FakeOverlayEngine.row("/o/b.kml", "kml", "b", inView: false) + FakeOverlayEngine.row("/o/c.gpx", "GPX", "c")
        let row = try XCTUnwrap(overlays.lists().first { $0.type == "kml" }?.rows.first)
        overlays.setVisible(row, false)
        XCTAssertEqual(engine.visibility.last?.trail, ["a"])
        engine.visibility = []
        overlays.setVisible(type: "kml", true)
        XCTAssertEqual(Set(engine.visibility.map(\.path)), ["/o/a.kml", "/o/b.kml"], "every kml file, once each")
        XCTAssertEqual(engine.visibility.count, 2)
        XCTAssertTrue(engine.visibility.allSatisfy { $0.trail == nil && $0.visible })
    }

    func testDeleteTakesTheFileOffTheStoreAndTheDisk() async throws {
        let manager = ImporterManager()
        let (overlays, engine) = try await opened(manager: manager)
        let a = try kml("a.kml"), b = try kml("b.kml")
        let gpx = overlaysDir.appendingPathComponent("c.gpx")
        try Data("<gpx/>".utf8).write(to: gpx)
        engine.roots = FakeOverlayEngine.row(a.path, "kml", "a") + FakeOverlayEngine.row(b.path, "kml", "b")
            + FakeOverlayEngine.row(gpx.path, "GPX", "c")
        let row = try XCTUnwrap(overlays.lists().first { $0.type == "kml" }?.rows.first)
        overlays.delete(row)
        XCTAssertEqual(engine.removed, [a.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path), "deleted from the disk")
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))

        engine.removed = []
        overlays.delete(type: "kml")
        XCTAssertEqual(engine.removed, [a.path, b.path], "every file of the source")
        XCTAssertFalse(FileManager.default.fileExists(atPath: b.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: gpx.path), "another source's file stays")
    }

    func testParseRootsSkipsAShortRow() {
        let rows = FileOverlays.parseRoots(FakeOverlayEngine.row("/o/a.kml", "kml", "a") + ["/o/b.kml", "kml"])
        XCTAssertEqual(rows.map(\.row.folder), ["a"])
    }
}

@MainActor
private final class Notices: ImportNotifier {
    var posted: [(id: String, title: String, tone: NoticeTone, zoomTo: String?)] = []

    func post(id: String, title: String, message: String?, tone: NoticeTone, zoomTo: String?) {
        posted.append((id, title, tone, zoomTo))
    }
}

private final class Order: FileSortedListener, ImportListener, @unchecked Sendable {
    var events: [String] = []
    func onFileSorted(_ n: ImportResolver.FileSortedNotification) { events.append("sorted") }
    func onFileImported(src: URL, dst: URL, flags: Set<ImportResolver.SortFlag>) { events.append("imported") }
}
