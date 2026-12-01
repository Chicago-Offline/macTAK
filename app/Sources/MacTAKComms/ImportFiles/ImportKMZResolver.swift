// ImportKMZResolver.swift — ATAK 5.5's com.atakmap.android.importfiles.
// sort.ImportKMZResolver (G4.2a): a ".kmz" is sorted into overlays/ and
// imported as content type "KML", MIME application/vnd.google-earth.kmz
// (the KML content source's importer), when all three of 5.5's checks pass:
//
// 1. hasKML. Strict (the import task's KMZ strict flag): exactly one
//    top-level "doc.kml", in any case, no other entry ending ".kml", and
//    doc.kml's first 2048 characters are KML. Not strict: any ".kml" entry
//    that is KML. An archive 5.5's ZipFile can't open passes (ATAK-8959:
//    GDAL may still open it; check 3 decides).
// 2. KMZPackageImporter.getContentTypes holds "KML": the document KML has a
//    geometry inside a Placemark. A KMZ of GroundOverlays only is a GRG's.
// 3. OGR opens it, and the driver's name holds "kml" (ogr.Open, through
//    the engine: `ogrDriverName`).

import Foundation

public final class ImportKMZResolver: ImportResolver, @unchecked Sendable {
    /// The engine's ogr.Open(path).GetDriver().GetName(), or nil when OGR
    /// can't open the path.
    public typealias OGRDriverName = @Sendable (_ path: String) -> String?

    private let strict: Bool
    private let ogrDriverName: OGRDriverName?

    override public var contentType: String { ImportKMLResolver.contentTypeKML }
    override public var mimeType: String { SpatialDbContentSource.kmzMimeType }

    public init(displayName: String, destinationDir: URL?, strict: Bool, ogrDriverName: OGRDriverName?) {
        self.strict = strict
        self.ogrDriverName = ogrDriverName
        super.init(ext: ".kmz", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        // it is a .kmz, now lets see if it contains a .kml
        guard Self.hasKML(file, strict: strict) else { return false }
        // Skip KMZ files with no vector elements
        guard KMZPackageImporter.contentTypes(file).contains(ImportKMLResolver.contentTypeKML) else {
            NSLog("ImportKMZResolver: Skipping GRG KMZ: \(file.path)")
            return false
        }
        // the KML content source opens it the same way: a file it can't open
        // isn't a KMZ
        guard let name = ogrDriverName?(file.path) else { return false }
        return name.lowercased().contains("kml")
    }

    /// hasKML: see the file's header.
    static func hasKML(_ file: URL, strict: Bool) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        // ATAK-8959: a ZipException passes, for GDAL to decide
        guard let zip = zipArchive(file) else { return true }
        let probe = ImportKMLResolver.probeCharacters * 4
        if strict {
            // require a single doc.kml in the top level zip folder (no other KML files)
            var doc: ZipArchive.Entry?
            var otherKml = false
            for entry in zip.entries {
                if entry.name.caseInsensitiveCompare("doc.kml") == .orderedSame {
                    if doc != nil { return false }
                    doc = entry
                } else if entry.name.lowercased().hasSuffix(".kml") {
                    otherKml = true
                }
            }
            guard let doc, !otherKml else { return false }
            guard let head = try? zip.prefix(of: doc, count: probe) else { return true }
            return ImportKMLResolver.isKml(head)
        }
        // any old KML will do...
        for entry in zip.entries where entry.name.lowercased().hasSuffix(".kml") {
            guard let head = try? zip.prefix(of: entry, count: probe) else { return true }
            if ImportKMLResolver.isKml(head) { return true }
        }
        return false
    }
}

/// The part of ATAK 5.5's KMZPackageImporter the KMZ resolver uses (the
/// importer itself, for KMZs with GRGs and vectors, comes with G4.7a).
public enum KMZPackageImporter {
    /// GRGMapComponent.IMPORTER_CONTENT_TYPE.
    public static let grgContentType = "External GRG Data"
    /// ModelImporter.CONTENT_TYPE.
    public static let modelContentType = "3D Model"
    /// Pulled from https://developers.google.com/kml/documentation/kmlreference
    static let placemarkTypes: Set<String> = [
        "point", "linestring", "linearring", "polygon", "multigeometry", "gx:track", "gx:multitrack",
    ]

    /// getContentTypes: what a .kmz's document KML holds, in the order first
    /// met: a GroundOverlay is a GRG, a Model a 3D model, and a geometry
    /// inside a Placemark is KML. Empty for a file not named .kmz, or with no
    /// document KML; what was found before a parse error stands.
    public static func contentTypes(_ file: URL) -> [String] {
        guard file.lastPathComponent.lowercased().hasSuffix(".kmz"),
              let zip = ImportResolver.zipArchive(file),
              let doc = documentKML(zip),
              let data = try? zip.contents(of: doc, limit: .max) else { return [] }
        let scan = ContentScan()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = scan
        parser.parse()
        return scan.types
    }

    /// KmzLayerInfoSpi.findDocumentKML: the top-level "doc.kml", else the
    /// first top-level entry ending ".kml" in any case.
    static func documentKML(_ zip: ZipArchive) -> ZipArchive.Entry? {
        if let doc = zip.entries.first(where: { $0.name == "doc.kml" }) { return doc }
        return zip.entries.first { !$0.name.contains("/") && $0.name.lowercased().hasSuffix(".kml") }
    }

    /// The pull parser's loop: tags lowercased, prefixes kept ("gx:track").
    private final class ContentScan: NSObject, XMLParserDelegate {
        var types: [String] = []
        private var inPlacemark = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            let tag = name.lowercased()
            switch tag {
            case "groundoverlay": add(grgContentType)
            case "model": add(modelContentType)
            case "placemark": inPlacemark = true
            default: break
            }
            if inPlacemark && placemarkTypes.contains(tag) { add(ImportKMLResolver.contentTypeKML) }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name.lowercased() == "placemark" { inPlacemark = false }
        }

        private func add(_ type: String) {
            if !types.contains(type) { types.append(type) }
        }
    }
}
