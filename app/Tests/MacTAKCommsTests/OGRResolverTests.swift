// The OGR import resolvers (G4.2a): GPX and GPX route, SHP and SHPZ,
// GeoJSON(Z), GML(Z) and KMZ, as 5.5's match, sort and content types, and
// each family imported through the whole chain to the overlay store with
// its provider hint.

import Foundation
import XCTest
@testable import MacTAKComms

final class OGRResolverTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ogr-resolvers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var atak: URL { dir.appendingPathComponent("atak") }
    private var overlays: URL { atak.appendingPathComponent("overlays") }

    @discardableResult
    private func file(_ path: String, _ data: Data) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    @discardableResult
    private func file(_ path: String, _ text: String) throws -> URL { try file(path, Data(text.utf8)) }

    private func zip(_ path: String, _ build: (inout ZipWriter) -> Void) throws -> URL {
        var z = ZipWriter()
        build(&z)
        return try file(path, z.archive())
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// A shapefile header's first bytes: file code 9994, big-endian.
    private let shpHead = Data([0x00, 0x00, 0x27, 0x0A]) + Data(count: 96)
    private let kml = #"<kml xmlns="http://www.opengis.net/kml/2.2"><Document>"#
        + "<Placemark><Point><coordinates>-122.4,37.8</coordinates></Point></Placemark></Document></kml>"
    private let grgKml = #"<kml xmlns="http://www.opengis.net/kml/2.2"><Document>"#
        + "<GroundOverlay><Icon><href>a.png</href></Icon></GroundOverlay></Document></kml>"

    // MARK: - GPX

    func testGpxMatchesByExtensionThenGpxInItsFirst1024Characters() throws {
        let r = ImportGPXResolver(displayName: "GPX File", destinationDir: overlays)
        XCTAssertTrue(r.match(try file("a.GPX", #"<?xml version="1.0"?><gpx version="1.1"/>"#)))
        XCTAssertFalse(r.match(try file("b.gpx", String(repeating: " ", count: 1024) + "<gpx/>")),
                       "past the one 1024-character buffer")
        XCTAssertFalse(r.match(try file("c.xml", "<gpx/>")))
        XCTAssertEqual(r.contentType, "GPX")
        XCTAssertEqual(r.mimeType, "application/gpx+xml")
    }

    func testAGpxRouteSortOnlyTellsTheFileSortedListeners() throws {
        let r = ImportGPXRouteResolver(displayName: "GPX File", destinationDir: overlays)
        let log = Log()
        r.addFileSortedListener(log)
        r.addFileImportedListener(log)
        XCTAssertTrue(r.beginImport(try file("in/a.gpx", "<gpx/>"), flags: [.importCopy]))
        XCTAssertEqual(log.events, ["sorted GPX application/gpx+xml"], "no import listeners")
        XCTAssertFalse(r.fileSorted, "5.5's override skips the base's onFileSorted")
        XCTAssertTrue(exists(overlays.appendingPathComponent("a.gpx")))
    }

    @MainActor
    func testAGpxSortToastsAs55DoesAndMakesNoRoute() throws {
        // 5.5 gives ImportRouteTask a File made from the source's file: URI,
        // which is never the file: the toast, then nothing
        let resolvers = ImportResolvers(atakDir: atak, importers: ImporterManager())
        let toasts = Paths()
        resolvers.toast = { toasts.add($0) }
        let sorters = resolvers.kernelSorters()
        let gpx = try XCTUnwrap(sorters.first { $0 is ImportGPXResolver && !($0 is ImportGPXRouteResolver) })
        let route = try XCTUnwrap(sorters.first { $0 is ImportGPXRouteResolver })
        XCTAssertTrue(gpx.beginImport(try file("in/my route&1.gpx", "<gpx/>"), flags: [.importCopy]))
        XCTAssertTrue(route.beginImport(try file("in/b.gpx", "<gpx/>"), flags: []))
        XCTAssertEqual(toasts.paths, ["Importing GPX Route: my20route261.gpx", "Importing GPX Route: b.gpx"],
                       "Uri.fromFile's %-escapes, less the '%', and the route resolver has the callback too")
        resolvers.cleanup(sorters)
    }

    func testImportRouteTaskReadsTheStringAsJavaFileDoes() {
        let task = ImportRouteTask(path: "file:/x//a.gpx/", toast: { _ in })
        XCTAssertEqual(task.contentType, "GPX")
        XCTAssertEqual(task.file.lastPathComponent, "a.gpx")
        XCTAssertFalse(task.file.path.hasPrefix("/x/"), "relative to the working directory, not /x")
        XCTAssertNil(ImportRouteTask(path: "a.txt", toast: { _ in }).contentType)
        XCTAssertEqual(GPXRouteCallback.androidFileUri("/a b/é~(1).gpx"), "file:///a%20b/%C3%A9~(1).gpx")
        XCTAssertEqual(FileNames.sanitizeWithSpacesAndSlashes(" file:///a%20b/../c.gpx "), "file:///a20b//c.gpx")
    }

    // MARK: - SHP and SHPZ

    func testShpMatchesOnItsMagicNumber() throws {
        let r = ImportSHPResolver(displayName: "Shapefile", destinationDir: overlays)
        XCTAssertTrue(r.match(try file("a.shp", shpHead)))
        XCTAssertFalse(r.match(try file("b.shp", Data([0, 0, 0x27, 0x0B]))))
        XCTAssertFalse(r.match(try file("c.shp", Data([0, 0, 0x27]))), "shorter than four bytes")
        XCTAssertEqual(r.contentType, "Shapefile")
        XCTAssertEqual(r.mimeType, "application/octet-stream")
    }

    func testAShapefileSortCopiesItsMemberFilesWhateverTheFlags() throws {
        let r = ImportSHPResolver(displayName: "Shapefile", destinationDir: overlays)
        let log = Log()
        r.addFileSortedListener(log)
        let shp = try file("in/Roads.shp", shpHead)
        for name in ["Roads.shx", "roads.DBF", "ROADS.prj", "Roads.shp.xml", "Roads2.dbf", "Other.shp"] {
            try file("in/\(name)", "x")
        }
        XCTAssertTrue(r.beginImport(shp, flags: [.importMove]))
        let copied = Set(try FileManager.default.contentsOfDirectory(atPath: overlays.path))
        XCTAssertEqual(copied, ["Roads.shp", "Roads.shx", "roads.DBF", "ROADS.prj", "Roads.shp.xml"],
                       "same name in any case, and <name>.shp.xml")
        XCTAssertTrue(exists(shp), "a move copies, as 5.5 does")
        XCTAssertEqual(log.destinations.last, overlays.appendingPathComponent("Roads.shp").path)

        let none = try file("in2/a.shp", shpHead)
        XCTAssertTrue(r.beginImport(none, flags: []), "with no strategy, copied too")
        XCTAssertTrue(exists(overlays.appendingPathComponent("a.shp")))

        let inPlace = try file("in3/b.shp", shpHead)
        XCTAssertTrue(r.beginImport(inPlace, flags: [.importCopy, .importInPlace]))
        XCTAssertEqual(log.destinations.last, inPlace.path, "in place wins over copy")
        XCTAssertFalse(exists(overlays.appendingPathComponent("b.shp")))
    }

    func testStripExtensionKeepsADotFileWhole() {
        XCTAssertEqual(ImportSHPResolver.stripExtension("a.b.shp"), "a.b")
        XCTAssertEqual(ImportSHPResolver.stripExtension(".shp"), ".shp")
        XCTAssertEqual(ImportSHPResolver.stripExtension("noext"), "noext")
    }

    func testAZippedShapefileNeedsAValidShpAShxAndADbf() throws {
        let r = ImportSHPZResolver(displayName: "Zipped Shapefile", destinationDir: overlays)
        let ok = try zip("ok.zip") { $0.add("d/roads.SHP", shpHead); $0.add("d/roads.shx", "x"); $0.add("roads.dbf", "x") }
        XCTAssertTrue(r.match(ok))
        let stored = try zip("stored.zip") {
            $0.add("a.shp", shpHead, deflate: false); $0.add("a.shx", "x"); $0.add("a.dbf", "x")
        }
        XCTAssertTrue(r.match(stored))
        XCTAssertFalse(r.match(try zip("noshx.zip") { $0.add("a.shp", shpHead); $0.add("a.dbf", "x") }))
        XCTAssertFalse(r.match(try zip("badshp.zip") {
            $0.add("a.shp", Data([1, 2, 3, 4])); $0.add("a.shx", "x"); $0.add("a.dbf", "x")
        }), "a .shp without the magic number")
        XCTAssertFalse(r.match(try file("plain.zip", "not a zip")))
        XCTAssertEqual(r.contentType, "Shapefile")
    }

    // MARK: - GeoJSON, GML

    func testGeoJsonAndGmlMatchOnTheirFirst2048Characters() throws {
        let g = ImportGeoJsonResolver(displayName: "GeoJSON", destinationDir: overlays)
        XCTAssertTrue(g.match(try file("a.geojson", #"{"type": "FeatureCollection", "features": []}"#)))
        XCTAssertFalse(g.match(try file("b.geojson", #"{"type": "Feature"}"#)))
        XCTAssertFalse(g.match(try file("c.geojson", String(repeating: " ", count: 2048) + "FeatureCollection")))
        XCTAssertEqual(g.contentType, "GeoJSON")

        let m = ImportGMLResolver(displayName: "GML", destinationDir: overlays)
        XCTAssertTrue(m.match(try file("a.gml", #"<ogr:FeatureCollection xmlns:gml="x"><gml:featureMember/>"#)))
        XCTAssertFalse(m.match(try file("b.gml", "<FeatureCollection/>")))
        XCTAssertEqual(m.contentType, "GML")
        XCTAssertEqual(m.mimeType, "application/octet-stream")
    }

    func testZippedGeoJsonAndGmlMatchAnEntryEndingSo() throws {
        let gz = ImportGeoJsonZResolver(displayName: "Zipped GeoJSON", destinationDir: overlays)
        let mz = ImportGMLZResolver(displayName: "Zipped GML", destinationDir: overlays)
        let geo = try zip("geo.zip") { $0.add("dir/A.GEOJSON", "{}") }
        let gml = try zip("gml.zip") { $0.add("a.gml", "<x/>") }
        XCTAssertTrue(gz.match(geo))
        XCTAssertFalse(gz.match(gml))
        XCTAssertTrue(mz.match(gml))
        XCTAssertFalse(mz.match(geo))
        XCTAssertEqual(gz.contentType, "GEOJSON_CONTENT_TYPE", "5.5 sets the constant's name")
        XCTAssertEqual(mz.contentType, "GML")
    }

    // MARK: - KMZ

    func testKmzStrictWantsOneTopLevelDocKmlAndNoOtherKml() throws {
        let one = try zip("one.kmz") { $0.add("DOC.KML", kml); $0.add("files/a.png", "x") }
        let other = try zip("other.kmz") { $0.add("doc.kml", kml); $0.add("files/b.kml", kml) }
        let nested = try zip("nested.kmz") { $0.add("files/doc.kml", kml) }
        let notKml = try zip("notkml.kmz") { $0.add("doc.kml", "<html/>") }
        XCTAssertTrue(ImportKMZResolver.hasKML(one, strict: true))
        XCTAssertFalse(ImportKMZResolver.hasKML(other, strict: true))
        XCTAssertFalse(ImportKMZResolver.hasKML(nested, strict: true), "doc.kml must be at the top")
        XCTAssertFalse(ImportKMZResolver.hasKML(notKml, strict: true))
        XCTAssertTrue(ImportKMZResolver.hasKML(other, strict: false))
        XCTAssertTrue(ImportKMZResolver.hasKML(nested, strict: false), "any .kml will do")
        XCTAssertFalse(ImportKMZResolver.hasKML(notKml, strict: false))
        XCTAssertTrue(ImportKMZResolver.hasKML(try file("broken.kmz", "not a zip"), strict: true),
                      "ATAK-8959: a zip 5.5 can't read passes, for GDAL to decide")
        XCTAssertFalse(ImportKMZResolver.hasKML(dir.appendingPathComponent("missing.kmz"), strict: false))
    }

    func testKmzContentTypesReadTheDocumentKml() throws {
        let both = try zip("both.kmz") {
            $0.add("doc.kml", #"<kml><Document><GroundOverlay/><Placemark><name>a</name>"#
                + "<gx:Track/></Placemark><Placemark><Model/></Placemark></Document></kml>")
        }
        XCTAssertEqual(KMZPackageImporter.contentTypes(both), ["External GRG Data", "KML", "3D Model"])
        let outside = try zip("outside.kmz") { $0.add("doc.kml", "<kml><Document><Point/><Placemark/></Document></kml>") }
        XCTAssertEqual(KMZPackageImporter.contentTypes(outside), [], "a geometry outside a Placemark isn't KML")
        let other = try zip("other.kmz") { $0.add("files/x.kml", kml); $0.add("Main.KML", kml) }
        XCTAssertEqual(KMZPackageImporter.contentTypes(other), ["KML"], "no doc.kml: the first top-level .kml")
        XCTAssertEqual(KMZPackageImporter.contentTypes(try zip("a.zip") { $0.add("doc.kml", kml) }), [],
                       "only a .kmz")
        let broken = try zip("broken.kmz") { $0.add("doc.kml", "<kml><Placemark><Point></kml>") }
        XCTAssertEqual(KMZPackageImporter.contentTypes(broken), ["KML"], "what came before a parse error stands")
    }

    func testAKmzMatchesWhenItHasVectorsAndOgrOpensItAsKml() throws {
        let kmz = try zip("a.kmz") { $0.add("doc.kml", kml) }
        let grg = try zip("grg.kmz") { $0.add("doc.kml", grgKml) }
        let opened = Paths()
        let libkml = ImportKMZResolver(displayName: "KMZ File", destinationDir: overlays, strict: true) {
            opened.add($0)
            return "LIBKML"
        }
        XCTAssertTrue(libkml.match(kmz))
        XCTAssertFalse(libkml.match(grg), "a GRG KMZ")
        XCTAssertEqual(opened.paths, [kmz.path], "OGR is asked last, and only for a KMZ with vectors")
        let other = ImportKMZResolver(displayName: "KMZ File", destinationDir: overlays, strict: true) { _ in "GPKG" }
        XCTAssertFalse(other.match(kmz), "a driver that isn't a KML one")
        XCTAssertFalse(ImportKMZResolver(displayName: "KMZ File", destinationDir: overlays, strict: true) { _ in nil }
            .match(kmz), "OGR can't open it")
        XCTAssertFalse(ImportKMZResolver(displayName: "KMZ File", destinationDir: overlays, strict: true,
                                         ogrDriverName: nil).match(kmz), "no engine")
        XCTAssertEqual(libkml.contentType, "KML")
        XCTAssertEqual(libkml.mimeType, "application/vnd.google-earth.kmz")
    }

    func testTheZipPrefixInflatesOnlyWhatItNeeds() throws {
        var z = ZipWriter()
        z.add("big.shp", shpHead + Data(repeating: 7, count: 100_000))
        z.add("lies.shp", Data([0, 0, 0x27, 0x0A]), deflate: false)
        let archive = try ZipArchive(data: z.archive())
        XCTAssertEqual(try archive.prefix(of: archive.entries[0], count: 4), shpHead.prefix(4))
        XCTAssertEqual(try archive.prefix(of: archive.entries[1], count: 8), Data([0, 0, 0x27, 0x0A]),
                       "no more than the entry holds")
    }

    // MARK: - through the chain

    @MainActor
    func testEachFamilyImportsToTheStoreWithItsProvider() async throws {
        let manager = ImporterManager()
        let model = FileOverlays(atakDir: atak, importers: manager)
        let engine = FakeOverlayEngine()
        engine.stored = []
        var scanned = false
        model.onScanned = { scanned = true }
        XCTAssertTrue(model.scanWhenReady(engine))
        try await waitUntil { scanned }
        let resolvers = ImportResolvers(atakDir: atak, importers: manager)
        resolvers.ogrDriverName = { _ in "LIBKML" }

        let cases: [(URL, String)] = [
            (try file("in/a.gpx", "<gpx/>"), "ogr"),
            (try file("in/b.shp", shpHead), "ogr"),
            (try zip("in/c.zip") { $0.add("c.shp", shpHead); $0.add("c.shx", "x"); $0.add("c.dbf", "x") }, "shp-zipped"),
            (try file("in/d.geojson", #"{"type":"FeatureCollection"}"#), "ogr"),
            (try file("in/e.gml", "<gml:x/>"), "ogr"),
            (try zip("in/f.zip") { $0.add("f.gml", "<x/>") }, "gml-zipped"),
            (try zip("in/g.kmz") { $0.add("doc.kml", kml) }, "ogr"),
        ]
        for (n, (src, hint)) in cases.enumerated() {
            let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(src.path)
            XCTAssertTrue(result.isSuccess, "\(src.lastPathComponent): \(result.error ?? "")")
            let dest = overlays.appendingPathComponent(src.lastPathComponent)
            XCTAssertEqual(result.file?.path, dest.path)
            try await waitUntil { engine.imported.count == n + 1 }
            XCTAssertEqual(engine.imported.last?.path, dest.path)
            XCTAssertEqual(engine.imported.last?.hint, hint, src.lastPathComponent)
        }

        // a zipped GeoJSON is sorted, but no importer takes 5.5's content type
        let geoz = try zip("in/h.zip") { $0.add("h.geojson", "{}") }
        let result = await ImportFileTask(resolvers: resolvers, flags: [.copyFile]).run(geoz.path)
        XCTAssertTrue(result.isSuccess)
        XCTAssertTrue(exists(overlays.appendingPathComponent("h.zip")))
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(engine.imported.count, cases.count, "not parsed")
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

private final class Log: FileSortedListener, ImportListener, @unchecked Sendable {
    var events: [String] = []
    /// Each sorted file's destination path.
    var destinations: [String] = []

    func onFileSorted(_ n: ImportResolver.FileSortedNotification) {
        events.append("sorted \(n.contentType) \(n.mimeType)")
        destinations.append(URL(string: n.dstUri)?.path ?? n.dstUri)
    }

    func onFileImported(src: URL, dst: URL, flags: Set<ImportResolver.SortFlag>) {
        events.append("imported")
    }
}

private final class Paths: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    var paths: [String] { lock.withLock { list } }
    func add(_ p: String) { lock.withLock { list.append(p) } }
}
