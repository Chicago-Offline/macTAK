// The DTED import resolvers and DTEDZCallback (G4.4a), as 5.5's: a cell
// named from its header and moved into DTED/, zipped DTED matched and
// unpacked under 5.5's names, the notices, their places in
// GetKernelSorters, and both through the import task.

import Foundation
import XCTest
@testable import MacTAKComms

final class DTEDResolverTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("dted-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var atak: URL { dir.appendingPathComponent("atak") }
    private var dted: URL { atak.appendingPathComponent("DTED") }

    /// A DTED User Header Label for the cell whose south-west corner is
    /// (lat, lon): "UHL1", the longitude DDDMMSSH, the latitude DDDMMSSH.
    private func header(lon: String, lat: String) -> Data {
        Data(("UHL1" + lon + lat + "0030003000000U  ").utf8)
    }

    private var w122n37: Data { header(lon: "1220000W", lat: "0370000N") }

    @discardableResult
    private func file(_ path: String, _ data: Data) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func zip(_ path: String, _ build: (inout ZipWriter) -> Void) throws -> URL {
        var z = ZipWriter()
        build(&z)
        return try file(path, z.archive())
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: - readDtedFile

    func testTheHeaderNamesTheCell() {
        XCTAssertEqual(ImportDTEDResolver.readDtedFile(w122n37, fileName: "x.DT2", destinationDir: dted)?.path,
                       dted.appendingPathComponent("w122/n37.dt2").path, "the name's extension, lower-cased")
        XCTAssertEqual(ImportDTEDResolver.readDtedFile(header(lon: "0150000E", lat: "0050000S"), fileName: "a.dt0",
                                                       destinationDir: dted)?.lastPathComponent, "s05.dt0")
        XCTAssertNil(ImportDTEDResolver.readDtedFile(Data("UHL1 short".utf8), fileName: "a.dt1", destinationDir: dted),
                     "fewer than 24 characters")
        XCTAssertNil(ImportDTEDResolver.readDtedFile(w122n37, fileName: "nodot", destinationDir: dted))
    }

    // MARK: - ImportDTEDResolver

    func testACellIsMovedToItsHeadersPlace() throws {
        let r = ImportDTEDResolver(displayName: "DTED Cell", destinationDir: dted)
        let cell = try file("in/Some Cell.DT1", w122n37 + Data(count: 100))
        XCTAssertTrue(r.match(cell), "any case")
        XCTAssertFalse(r.match(try file("in/a.dt4", w122n37)))
        XCTAssertEqual(r.contentType, "DTED")
        XCTAssertEqual(r.mimeType, "application/dted")
        let dest = dted.appendingPathComponent("w122/n37.dt1")
        XCTAssertEqual(r.destinationPath(for: cell)?.path, dest.path)
        XCTAssertTrue(r.beginImport(cell, flags: [.importCopy]))
        XCTAssertTrue(exists(dest))
        XCTAssertFalse(exists(cell), "moved, whatever the copy flag says, as 5.5")
        XCTAssertTrue(r.fileSorted)

        let again = ImportDTEDResolver(displayName: "DTED Cell", destinationDir: dted)
        XCTAssertTrue(again.beginImport(dest, flags: []), "already in place: nothing to do")
        XCTAssertFalse(again.fileSorted, "and not sorted")
        XCTAssertFalse(again.beginImport(try file("in/short.dt1", Data("UHL1".utf8)), flags: []), "no header")
    }

    // MARK: - ImportDTEDZResolver

    func testZippedDtedMatchesANamedCellOrAReadableHeader() throws {
        let v1 = ImportDTEDZv1Resolver(displayName: "Zipped DTED directories", destinationDir: dted)
        let v2 = ImportDTEDZv2Resolver(displayName: "Zipped DTED directories", destinationDir: dted)
        XCTAssertTrue(v1.match(try zip("a.zip") { $0.add("dted/w122/n37.dt2", w122n37) }))
        XCTAssertTrue(v2.match(try zip("a.DPK") { $0.add("n37_w122_1arc_v3.dt2", w122n37) }))
        XCTAssertTrue(v1.match(try zip("b.zip") { $0.add("cells/cell.dt1", w122n37) }), "a header it can read")
        XCTAssertFalse(v1.match(try zip("c.zip") { $0.add("cells/cell.dt1", Data("UHL1".utf8)) }), "nor that")
        XCTAssertFalse(v1.match(try zip("d.zip") { $0.add("Cells/N37.dt1", Data("x".utf8)) }),
                       "an upper-case N isn't a cell's name to this check")
        XCTAssertFalse(v1.match(try zip("e.zip") { $0.add("a.kml", "<kml/>") }))
        XCTAssertFalse(v1.match(try file("f.zip", Data("not a zip".utf8))))
        XCTAssertFalse(v2.match(try zip("g.zip") { $0.add("w122/n37.dt2", w122n37) }), "v2 is .dpk")
        XCTAssertEqual(v1.contentType, "Zipped DTED")
        XCTAssertEqual(v1.mimeType, "application/zip")

        var found: [ImportResolver] = [ImportGMLZResolver(displayName: "Zipped GML", destinationDir: dir), v1]
        v1.filterFoundResolvers(&found, file: dir.appendingPathComponent("a.zip"))
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found[0] === v1, "the only sorter for zipped DTED")
    }

    // MARK: - DTEDZCallback

    func testTheCallbackUnpacks55sNames() throws {
        let notices = Notices()
        let callback = DTEDZCallback(dtedDir: dted) { id, title, message, tone in
            notices.add(id, "\(title)|\(message ?? "")|\(tone)")
        }
        let archive = try zip("cells.zip") {
            $0.add("w100n10.dt2", Data("flat".utf8))
            $0.add("pack/W101/N11.DT2", Data("upper".utf8))
            $0.add("n12_w102_1arc_v3.dt1", Data("usgs".utf8))
            $0.add("other/cell.dt0", header(lon: "1030000W", lat: "0130000N"))
            $0.add("other/short.dt0", Data("UHL1".utf8))
            $0.add("readme.txt", Data("not a cell".utf8))
        }
        XCTAssertTrue(callback.onBeginImport(archive, flags: [], opaque: nil))
        let written = try FileManager.default.subpathsOfDirectory(atPath: dted.path)
            .filter { $0.contains(".") }.sorted()
        XCTAssertEqual(written, ["w100/n10.dt2", "w101/n11.dt2", "w102/n12.dt1", "w103/n13.dt0"])
        XCTAssertEqual(try String(contentsOf: dted.appendingPathComponent("w101/n11.dt2"), encoding: .utf8), "upper")
        XCTAssertTrue(exists(archive), "the archive stays")
        XCTAssertEqual(notices.list.map(\.1), [
            "Importing DTED||blue", "Importing DTED|Processing w100/n10.dt2|blue", "DTED Import Completed ||green",
        ], "a progress line every tenth cell")
        XCTAssertEqual(Set(notices.list.map(\.0)).count, 1, "one notice, replaced")
    }

    func testAnArchiveThatWontOpenEndsWithErrors() throws {
        let notices = Notices()
        let callback = DTEDZCallback(dtedDir: dted) { id, title, _, _ in notices.add(id, title) }
        XCTAssertFalse(callback.onBeginImport(try file("bad.zip", Data("nope".utf8)), flags: [], opaque: nil))
        XCTAssertEqual(notices.list.map(\.1), ["Importing DTED", "DTED Import Completed with errors"])
        // 5.5's file-sorted path opens the URI string as a path
        callback.onFileSorted(.init(contentType: "Zipped DTED", mimeType: "application/zip",
                                    srcUri: "file:///x.zip", dstUri: try zip("ok.zip") { $0.add("w1n1.dt1", w122n37) }
                                        .absoluteString, sortFlags: []))
        XCTAssertEqual(notices.list.last?.1, "DTED Import Completed with errors")
        XCTAssertFalse(exists(dted.appendingPathComponent("w1/n1.dt1")))
    }

    func testJavaFileNames() {
        XCTAssertEqual(DTEDZCallback.javaFileName("a/b/c.dt1"), "c.dt1")
        XCTAssertEqual(DTEDZCallback.javaParentName("a/b/c.dt1"), "b")
        XCTAssertNil(DTEDZCallback.javaParentName("c.dt1"))
        XCTAssertEqual(DTEDZCallback.javaSplit("n1__", "_"), ["n1"])
        XCTAssertEqual(DTEDZCallback.javaSplit("n1_w2_x", "_"), ["n1", "w2", "x"])
    }

    // MARK: - GetKernelSorters and the chain

    @MainActor
    func testTheyTakeTheirPlacesAndImportThroughTheTask() async throws {
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        let notices = Notices()
        resolvers.notice = { id, title, _, _ in notices.add(id, title) }
        let sorters = resolvers.kernelSorters()
        let at = try XCTUnwrap(sorters.firstIndex { $0 is ImportDTEDResolver })
        XCTAssertTrue(sorters[at - 1] is ImportDRWResolver)
        XCTAssertTrue(sorters[at + 1] is ImportDTEDZv1Resolver)
        XCTAssertTrue(sorters[at + 2] is ImportDTEDZv2Resolver)
        XCTAssertEqual(sorters[at].displayableName, "DTED Cell")
        XCTAssertEqual(sorters[at + 1].displayableName, "Zipped DTED directories")
        XCTAssertEqual(sorters[at].destinationDir?.path, dted.path)
        resolvers.cleanup(sorters)

        let cell = try file("in/cell.dt2", w122n37)
        let one = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(cell.path)
        XCTAssertTrue(one.isSuccess, one.error ?? "")
        XCTAssertTrue(exists(dted.appendingPathComponent("w122/n37.dt2")))

        let archive = try zip("in/pack.zip") { $0.add("DTED/w121/n36.dt1", w122n37) }
        let two = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(archive.path)
        XCTAssertTrue(two.isSuccess, two.error ?? "")
        XCTAssertTrue(exists(dted.appendingPathComponent("w121/n36.dt1")))
        XCTAssertEqual(notices.list.map(\.1), ["Importing DTED", "Importing DTED", "DTED Import Completed "],
                       "the zip's notices; a lone cell has only the import listeners'")
        XCTAssertFalse(resolvers.supportedExtensions.contains("dt1"), "5.5's file browser doesn't list cells")
    }
}

private final class Notices: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(String, String)] = []
    var list: [(String, String)] { lock.withLock { items } }
    func add(_ id: String, _ text: String) { lock.withLock { items.append((id, text)) } }
}
