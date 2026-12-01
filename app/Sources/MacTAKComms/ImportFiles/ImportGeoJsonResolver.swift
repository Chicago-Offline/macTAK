// ImportGeoJsonResolver.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportGeoJsonResolver and ImportGeoJsonZResolver (G4.2a), sorted into
// overlays/ by the base class, MIME application/octet-stream.
//
// - ImportGeoJsonResolver: a ".geojson" whose first 2048 characters hold
//   "FeatureCollection", content type "GeoJSON" (the GeoJSON content
//   source's importer).
// - ImportGeoJsonZResolver: a ".zip" with an entry ending ".geojson". Its
//   content type is the string "GEOJSON_CONTENT_TYPE", as 5.5 has it, which
//   no importer takes: the zip is sorted, the import finds no importer, and
//   it isn't parsed (5.5 never registers "geojson-zipped" either).

import Foundation

public final class ImportGeoJsonResolver: ImportResolver, @unchecked Sendable {
    public static let contentTypeGeoJSON = "GeoJSON"
    public static let mimeTypeGeoJSON = "application/octet-stream"

    private static let geoJSONMatch = "FeatureCollection"
    /// isGeoJSON reads one buffer of this many characters.
    static let probeCharacters = 2048

    override public var contentType: String { Self.contentTypeGeoJSON }
    override public var mimeType: String { Self.mimeTypeGeoJSON }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".geojson", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        return Self.leadingText(of: file, characters: Self.probeCharacters)?.contains(Self.geoJSONMatch) ?? false
    }
}

public final class ImportGeoJsonZResolver: ImportResolver, @unchecked Sendable {
    /// 5.5 sets the constant's name, not its value.
    public static let contentTypeGeoJSONZ = "GEOJSON_CONTENT_TYPE"

    override public var contentType: String { Self.contentTypeGeoJSONZ }
    override public var mimeType: String { ImportGeoJsonResolver.mimeTypeGeoJSON }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".zip", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        super.match(file) && Self.hasGeoJSON(file)
    }

    /// HasGeoJSON: an entry whose name ends ".geojson", in any case.
    public static func hasGeoJSON(_ file: URL) -> Bool {
        zipArchive(file)?.entries.contains { $0.name.lowercased().hasSuffix(".geojson") } ?? false
    }
}
