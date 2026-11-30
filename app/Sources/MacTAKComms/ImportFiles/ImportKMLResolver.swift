// ImportKMLResolver.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportKMLResolver (G4.1b): a ".kml" whose first 2048 characters hold
// "<kml", or a namespaced "<...:kml", is sorted into overlays/ and imported
// as content type "KML", MIME application/vnd.google-earth.kml+xml (the
// KML content source's importer, FileOverlays).

import Foundation

public final class ImportKMLResolver: ImportResolver, @unchecked Sendable {
    public static let contentTypeKML = "KML"
    public static let mimeTypeKML = "application/vnd.google-earth.kml+xml"

    private static let kmlMatch = "<kml"
    /// KMLMATCH_REGEX_WITHNS, "(?s).*<[^>]+:kml.*", as a search.
    private static let kmlMatchWithNamespace = try! NSRegularExpression(pattern: "<[^>]+:kml")
    /// isKml reads one buffer of this many characters.
    static let probeCharacters = 2048

    override public var contentType: String { Self.contentTypeKML }
    override public var mimeType: String { Self.mimeTypeKML }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".kml", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file), let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        // 2048 UTF-8 characters are at most 8192 bytes
        guard let data = try? handle.read(upToCount: Self.probeCharacters * 4) else { return false }
        return Self.isKml(data)
    }

    /// isKml: the first 2048 characters, read as UTF-8 (InputStreamReader's
    /// default), contain "<kml" or a namespaced kml element.
    static func isKml(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        let content = String(String(decoding: data, as: UTF8.self).prefix(probeCharacters))
        if content.contains(kmlMatch) { return true }
        let range = NSRange(content.startIndex..., in: content)
        return kmlMatchWithNamespace.firstMatch(in: content, range: range) != nil
    }
}
