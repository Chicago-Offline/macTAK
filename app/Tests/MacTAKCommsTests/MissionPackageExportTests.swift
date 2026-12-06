// Data package building (G4.5c, c1): 5.5's manifest editing,
// MissionPackageListGroup, MissionPackageBuilder and CompressionTask. The
// gate: a package built here from a marker, a route, a range and bearing
// line, a file and an attachment, imported on another map through G4.5b,
// gives back the same items and files.

import Foundation
import MacTAKCot
import XCTest
@testable import MacTAKComms

final class MissionPackageExportTests: XCTestCase {
    private var dir: URL!
    /// What a chain needs kept alive for a test.
    private var kept: [AnyObject] = []

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mpx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        kept = []
        try? FileManager.default.removeItem(at: dir)
    }

    private let here = CotPoint(lat: 37.795, lon: -122.445)
    private let there = CotPoint(lat: 37.8044, lon: -122.4194)

    private func write(_ text: String, to path: String) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// A placed point's event, as a package carries it.
    private func markerXml(_ uid: String, _ callsign: String, at point: CotPoint) -> String {
        let now = Date()
        var detail = CotDetail("detail")
        var contact = CotDetail("contact")
        contact["callsign"] = callsign
        detail.add(contact)
        detail.add(CotDetail("archive"))
        return CotEvent(uid: uid, type: "a-f-G", time: now, stale: now.addingTimeInterval(3600), how: "h-g-i-g-o",
                        point: point, detail: detail).xml()
    }

    /// One app's map and package plumbing, under `atak`.
    @MainActor
    private func chain(_ atak: URL) async throws -> (FakeOverlayEngine, ImportResolvers, MissionPackageFileIO, MapItems,
                                                     PackageEvents) {
        try FileManager.default.createDirectory(at: atak, withIntermediateDirectories: true)
        let manager = ImporterManager()
        let model = FileOverlays(atakDir: atak, importers: manager)
        let engine = FakeOverlayEngine()
        engine.stored = []
        var scanned = false
        model.onScanned = { scanned = true }
        XCTAssertTrue(model.scanWhenReady(engine))
        try await waitFor("the store's scan") { scanned }
        let resolvers = ImportResolvers(atakDir: atak, importers: manager)
        resolvers.fileSortedListener = model.sortedListener
        let files = try FileInfoStore(url: atak.appendingPathComponent("fileinfodb.sqlite"))
        resolvers.missionPackageFiles = files
        let env = MissionPackageEnvironment(atakRoot: atak, resolvers: resolvers, files: files)
        let items = MapItems(me: .testing(MemorySettings()))
        env.importCot = { xml in onMain { items.importPackaged(xml) } }
        env.hasMapItem = { uid in onMain { items.hasItem(uid) } }
        env.exportCot = { uid in onMain { items.packageEvent(uid, style: .atak) } }
        env.describeMapItem = { uid in onMain { items.packageDescription(uid) } }
        env.routePoints = { uid in onMain { items.routePointCount(uid) } }
        env.fileContent = { file in
            file.pathExtension == "kml" ? FileContentInfo(title: file.lastPathComponent, contentType: "KML",
                                                         visible: true) : nil
        }
        let io = MissionPackageFileIO(env: env, registry: resolvers.registry) { "TESTER" }
        let recorder = PackageEvents()
        io.extracted = { zip, ok in recorder.add("\(zip.lastPathComponent) \(ok)") }
        io.toast = { recorder.add($0) }
        io.enableFileWatching()
        kept += [model, items, manager, io]
        return (engine, resolvers, io, items, recorder)
    }

    /// A marker, a route and a line from the marker, on `items`.
    @MainActor
    private func drawItems(on items: MapItems) {
        XCTAssertEqual(items.importPackaged(markerXml("px-marker", "EXPORT MARKER", at: here)), .success)
        var route = Route(id: "px-route", title: "Export Route",
                          points: [.waypoint(here, uid: "px-wp1"), .waypoint(there, uid: "px-wp2")])
        route.nameWaypoints()
        XCTAssertEqual(items.importPackaged(RouteEvent.make(route, center: nil, now: Date()).xml()), .success)
        let line = RangeBearingEvent.make(uid: "px-line", title: "R&B Export", start: here, end: there,
                                          startUID: "px-marker", endUID: nil, style: .atak, archive: true,
                                          creator: nil, now: Date())
        XCTAssertEqual(items.importPackaged(line.xml()), .success)
    }

    // MARK: - the manifest and the package model

    func testContentIsAddedAs55AddsIt() throws {
        let item = try XCTUnwrap(MissionPackageContent.mapItem("abc"))
        XCTAssertEqual(item.manifestUid, "abc/abc.cot")
        XCTAssertEqual(item.parameters[MissionPackageContent.parameterUID], "abc")
        XCTAssertEqual(item.parameters[MissionPackageContent.parameterLocalIsCoT], "true")
        XCTAssertNil(MissionPackageContent.mapItem(""))

        var m = MissionPackageManifest(name: "pkg", uid: "u-1", dir: "/x")
        XCTAssertEqual(m.path, "/x/pkg.zip")
        XCTAssertTrue(m.isEmpty)
        m.addMapItem("abc")
        m.addMapItem("abc")
        XCTAssertEqual(m.mapItems.count, 1, "an equal content is replaced")
        XCTAssertEqual(m.mapDataSize { _ in 3 }, 768 + 3 * 140, "estimateMapItemSize: 140 a route point")
        m.setName("renamed", dir: "/y")
        XCTAssertEqual(m.path, "/y/renamed.zip")
        XCTAssertEqual(m.lastSavedPath, "/x/pkg.zip")
        m.remarks = "a note"
        XCTAssertEqual(m.remarks, "a note")
        XCTAssertTrue(m.toXml(local: false).contains(#"<Parameter name="remarks" value="a note"/>"#))
    }

    @MainActor
    func testAFileIsNamedByItsPathsMD5WithWhatItsHandlerSays() throws {
        let kml = try write("<kml/>", to: "files/line.kml")
        let txt = try write("note", to: "files/note.txt")
        let atak = dir.appendingPathComponent("atak")
        let env = MissionPackageEnvironment(atakRoot: atak, resolvers: ImportResolvers(atakDir: atak,
                                                                                       importers: ImporterManager()),
                                            files: try FileInfoStore(url: dir.appendingPathComponent("db.sqlite")))
        env.fileContent = { $0.pathExtension == "kml" ? FileContentInfo(title: "line.kml", contentType: "KML",
                                                                         visible: false) : nil }
        let c = try XCTUnwrap(MissionPackageManifestAdapter.fileContent(kml, uid: "owner-1", env: env))
        let md5 = MissionPackageManifestAdapter.md5(kml.standardizedFileURL.path)
        XCTAssertEqual(md5.count, 32)
        XCTAssertEqual(c.manifestUid, md5 + "/line.kml")
        XCTAssertEqual(c.parameters[MissionPackageContent.parameterLocalPath], kml.standardizedFileURL.path)
        XCTAssertEqual(c.parameters[MissionPackageContent.parameterUID], "owner-1")
        XCTAssertEqual(c.parameters[MissionPackageContent.parameterName], "line.kml")
        XCTAssertEqual(c.parameters[MissionPackageContent.parameterContentType], "KML")
        XCTAssertEqual(c.parameters[MissionPackageContent.parameterVisible], "false")
        let plain = try XCTUnwrap(MissionPackageManifestAdapter.fileContent(txt, uid: nil, env: env))
        XCTAssertFalse(plain.parameters.has(MissionPackageContent.parameterName), "no handler, no name")
        XCTAssertNil(MissionPackageManifestAdapter.fileContent(dir, uid: nil, env: env), "a directory isn't a file")
        XCTAssertEqual(MissionPackageManifestAdapter.md5("abc"), "900150983cd24fb0d6963f7d28e17f72")
    }

    @MainActor
    func testAGroupIsModifiedUntilRebased() throws {
        let atak = dir.appendingPathComponent("atak")
        let env = MissionPackageEnvironment(atakRoot: atak, resolvers: ImportResolvers(atakDir: atak,
                                                                                       importers: ImporterManager()),
                                            files: try FileInfoStore(url: dir.appendingPathComponent("db.sqlite")))
        env.describeMapItem = { $0 == "on-map" ? MapItemDescription(type: "a-f-G", title: "ON MAP") : nil }
        var g = MissionPackageListGroup(manifest: MissionPackageManifest(name: "g", uid: "g-1", dir: dir.path),
                                        items: [], userName: nil)
        XCTAssertFalse(g.isModified)
        g.addMapItems(["on-map", "gone"], env: env)
        XCTAssertTrue(g.isModified)
        XCTAssertEqual(g.items.map { if case .mapItem(let t, let n, _) = $0 { return "\(t) \(n)" } else { return "" } },
                       ["a-f-G ON MAP", "unknown gone"])
        XCTAssertEqual(g.manifest.mapItems.first?.parameters[MissionPackageContent.parameterName], "ON MAP")
        g.rebase()
        XCTAssertFalse(g.isModified)
        g.addMapItems(["on-map"], env: env)
        XCTAssertEqual(g.items.count, 2, "replaced, not added twice")
        XCTAssertTrue(g.isModified, "a replaced item invalidates the baseline")
        g.rebase()
        let note = try write("n", to: "note.txt")
        XCTAssertTrue(g.addFile(note, uid: nil, env: env))
        XCTAssertTrue(g.addFile(note, uid: nil, env: env), "already in it: true, not added again")
        XCTAssertEqual(g.manifest.files.count, 1)
        XCTAssertFalse(g.addFile(try write("zip", to: "g.zip"), uid: nil, env: env), "not the package itself")
        XCTAssertTrue(g.removeItem(g.items.last!))
        XCTAssertFalse(g.isModified, "back to what was saved")
    }

    // MARK: - the zip

    func testTheWriterStreamsAFileThatZipArchiveReadsBack() throws {
        var bytes = Data(count: 3 << 20)
        bytes.withUnsafeMutableBytes { for i in 0..<$0.count { $0[i] = UInt8(truncatingIfNeeded: i &* 2654435761 >> 13) } }
        let big = dir.appendingPathComponent("big.bin")
        try bytes.write(to: big)
        let out = dir.appendingPathComponent("out.zip")
        let zip = try ZipFileWriter(writingTo: out)
        zip.comment = "c"
        try zip.add("a/big.bin", contentsOf: big)
        try zip.add("empty.txt", Data())
        try zip.finish()
        let archive = try XCTUnwrap(ImportResolver.zipArchive(out))
        XCTAssertEqual(archive.entries.map(\.name), ["a/big.bin", "empty.txt"])
        XCTAssertEqual(try archive.contents(of: archive.entries[0], limit: 1 << 30), bytes)
        XCTAssertEqual(try archive.contents(of: archive.entries[1], limit: 1), Data())
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-tq", out.path]
        unzip.standardOutput = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0, "Info-ZIP tests it clean (its CRCs too)")
    }

    func testTheBuilderWritesThePackage55Writes() throws {
        let note = try write("a note", to: "files/note.txt")
        var m = MissionPackageManifest(name: "built", uid: "b-1", dir: dir.path)
        m.addMapItem("item-1")
        var c = try XCTUnwrap(MissionPackageContent.mapItem("item-1"))
        c.parameters.set(MissionPackageContent.parameterName, "dup")   // same zip entry, another content
        m.addContent(c)
        var file = MissionPackageContent("h/note.txt")
        file.parameters.set(MissionPackageContent.parameterLocalPath, note.path)
        m.addContent(file)
        var missing = MissionPackageContent("h/missing.txt")
        missing.parameters.set(MissionPackageContent.parameterLocalPath, dir.appendingPathComponent("nope").path)
        m.addContent(missing)
        m.addMapItem("gone-1")
        var builder = MissionPackageBuilder(manifest: m) { $0 == "item-1" ? "<event uid=\"item-1\"/>" : nil }
        XCTAssertEqual(builder.build(), m.path)
        XCTAssertEqual(builder.warnings, ["Skipping, file path does not exist: h/missing.txt",
                                          "Failed to find MapItem: gone-1"])
        let zip = try XCTUnwrap(ImportResolver.zipArchive(URL(fileURLWithPath: m.path)))
        XCTAssertEqual(zip.entries.map(\.name), ["MANIFEST/manifest.xml", "item-1/item-1.cot", "h/note.txt"])
        let manifest = try String(decoding: zip.contents(of: zip.entries[0], limit: 1 << 20), as: UTF8.self)
        XCTAssertFalse(manifest.contains("localpath"), "sent without local paths")
        XCTAssertTrue(manifest.contains(#"zipEntry="gone-1/gone-1.cot""#), "the manifest keeps what couldn't go in")
        XCTAssertEqual(try zip.contents(of: zip.entries[1], limit: 100), Data(#"<event uid="item-1"/>"#.utf8))
        let raw = try Data(contentsOf: URL(fileURLWithPath: m.path))
        XCTAssertTrue(raw.suffix(60).range(of: Data("Created by ATAK. Mission Package version 2".utf8)) != nil)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".tmp") },
                       [], "no temp files left")

        // rebuilt once item-1 has gone: its CoT comes from the package replaced
        var again = MissionPackageBuilder(manifest: m) { _ in nil }
        XCTAssertEqual(again.build(), m.path)
        let rebuilt = try XCTUnwrap(ImportResolver.zipArchive(URL(fileURLWithPath: m.path)))
        XCTAssertEqual(try rebuilt.contents(of: try XCTUnwrap(rebuilt.entry(named: "item-1/item-1.cot")), limit: 100),
                       Data(#"<event uid="item-1"/>"#.utf8))

        // a build that fails leaves the package as it was
        let before = try Data(contentsOf: URL(fileURLWithPath: m.path))
        var invalid = m
        invalid.configuration = MissionPackageParameters()
        var failing = MissionPackageBuilder(manifest: invalid) { _ in nil }
        XCTAssertNil(failing.build(), "no manifest to write")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: m.path)), before)
    }

    // MARK: - saving and the round trip

    /// The gate.
    @MainActor
    func testAPackageBuiltHereImportsBackWithTheSameItemsAndFiles() async throws {
        let atakA = dir.appendingPathComponent("a/atak")
        let (_, _, io, items, recorder) = try await chain(atakA)
        defer { io.disableFileWatching() }
        drawItems(on: items)
        let kml = try write(try String(contentsOf: MissionPackageTests.fixtures.appendingPathComponent("overlay-line.kml"),
                                       encoding: .utf8), to: "elsewhere/overlay-line.kml")
        let photo = try write("a photo", to: "a/atak/attachments/px-marker/photo.txt")

        var group = MissionPackageListGroup(
            manifest: MissionPackageManifest(name: "Export Test", uid: "px-pkg",
                                             dir: io.env.missionPackageDir.path),
            items: [], userName: nil)
        group.addMapItems(["px-marker", "px-route", "px-line"], env: io.env)
        XCTAssertTrue(group.addFile(kml, uid: nil, env: io.env))
        XCTAssertTrue(group.addFile(photo, uid: "px-marker", env: io.env))
        XCTAssertEqual(group.items.count, 5)
        let saved = expectation(description: "saved")
        let manifest = io.save(group.manifest) { ok in XCTAssertTrue(ok); saved.fulfill() }
        await fulfillment(of: [saved], timeout: 10)
        group.update { $0 = manifest }
        group.rebase()
        XCTAssertFalse(group.isModified)

        // in the store under this callsign, with its manifest's local paths;
        // the watcher leaves a package saved here alone
        let package = io.env.missionPackageDir.appendingPathComponent("Export Test.zip")
        let info = try XCTUnwrap(io.env.files.fileInfo(for: package))
        XCTAssertEqual(info.userName, "TESTER")
        XCTAssertEqual(info.userLabel, "Export Test")
        XCTAssertEqual(info.sha256sum, FileInfo.sha256(package))
        XCTAssertTrue(info.fileMetadata?.contains(kml.standardizedFileURL.path) == true)
        let listed = MissionPackageManifestAdapter.uiPackages(env: io.env)
        XCTAssertEqual(listed.map(\.manifest.name), ["Export Test"])
        XCTAssertEqual(listed.first?.userName, "TESTER")
        XCTAssertEqual(listed.first?.items.count, 5)
        try await Task.sleep(for: .seconds(2.5))
        XCTAssertEqual(recorder.list, [], "not extracted here")

        // another map imports it through the Import Manager's task
        let atakB = dir.appendingPathComponent("b/atak")
        let (engineB, resolversB, ioB, itemsB, recorderB) = try await chain(atakB)
        defer { ioB.disableFileWatching() }
        let src = dir.appendingPathComponent("in/Export Test.zip")
        try FileManager.default.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: package, to: src)
        let result = await ImportFileTask(resolvers: resolversB, flags: [.copyFile]).run(src.path)
        XCTAssertTrue(result.isSuccess, result.error ?? "")
        try await waitFor("the extraction") { recorderB.list == ["Export Test.zip true"] }

        XCTAssertEqual(itemsB.markers["px-marker"]?.label, "EXPORT MARKER")
        XCTAssertEqual(itemsB.markers["px-marker"]?.point.lat ?? 0, here.lat, accuracy: 1e-7)
        let route = try XCTUnwrap(itemsB.routes["px-route"])
        XCTAssertEqual(route.title, "Export Route")
        XCTAssertEqual(route.points.count, 2)
        XCTAssertEqual(route.points.map(\.uid), items.routes["px-route"]?.points.map(\.uid))
        let line = try XCTUnwrap(itemsB.rangeBearing["px-line"])
        XCTAssertEqual(line.title, "R&B Export")
        XCTAssertEqual(line.start, .item("px-marker"), "tied to the marker again")
        let kmlB = atakB.appendingPathComponent("overlays/overlay-line.kml")
        XCTAssertEqual(try Data(contentsOf: kmlB), try Data(contentsOf: kml))
        try await waitFor("the KML's import") { engineB.imported.contains { $0.path == kmlB.path } }
        XCTAssertEqual(try String(contentsOf: atakB.appendingPathComponent("attachments/px-marker/photo.txt"),
                                  encoding: .utf8), "a photo")
        let infoB = try XCTUnwrap(ioB.env.files.fileInfo(for: atakB.appendingPathComponent(
            "tools/datapackage/Export Test.zip")))
        XCTAssertEqual(MissionPackageManifest.fromXml(try XCTUnwrap(infoB.fileMetadata), path: "")?.name,
                       "Export Test")
    }

    @MainActor
    func testARenameDeletesTheOldFileAndAFailedSaveToasts() async throws {
        let (_, _, io, items, recorder) = try await chain(dir.appendingPathComponent("atak"))
        defer { io.disableFileWatching() }
        drawItems(on: items)
        var m = MissionPackageManifest(name: "first", uid: "r-1", dir: io.env.missionPackageDir.path)
        m.addMapItem("px-marker")
        let one = expectation(description: "first save")
        m = io.save(m) { _ in one.fulfill() }
        await fulfillment(of: [one], timeout: 10)
        m.setName("second", dir: io.env.missionPackageDir.path)
        let two = expectation(description: "second save")
        m = io.save(m) { _ in two.fulfill() }
        await fulfillment(of: [two], timeout: 10)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: io.env.missionPackageDir.path)
            .filter { $0.hasSuffix(".zip") }, ["second.zip"])

        let bad = MissionPackageManifest(name: "bad", uid: "x", dir: dir.appendingPathComponent("no/such").path)
        let three = expectation(description: "failed save")
        io.save(bad) { ok in XCTAssertFalse(ok); three.fulfill() }
        await fulfillment(of: [three], timeout: 10)
        XCTAssertTrue(recorder.list.contains("Failed to create Package: \(bad.path)"))
    }
}

/// `body` on the main actor, from any thread, as the app runs a package's
/// map calls.
private func onMain<T>(_ body: @MainActor () -> T) -> T {
    if Thread.isMainThread { return MainActor.assumeIsolated { body() } }
    return withoutActuallyEscaping(body) { body in DispatchQueue.main.sync { MainActor.assumeIsolated { body() } } }
}

private final class PackageEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    var list: [String] { lock.withLock { items } }
    func add(_ s: String) { lock.withLock { items.append(s) } }
}
