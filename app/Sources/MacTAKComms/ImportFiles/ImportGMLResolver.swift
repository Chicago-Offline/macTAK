// ImportGMLResolver.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportGMLResolver and ImportGMLZResolver (G4.2a), content type "GML",
// MIME application/octet-stream (the GML content source's importer),
// sorted into overlays/ by the base class.
//
// - ImportGMLResolver: a ".gml" whose first 2048 characters hold "<gml".
// - ImportGMLZResolver: a ".zip" with an entry ending ".gml"; the engine's
//   "gml-zipped" provider parses it.
//
// The engine opens GML with the GML driver alone, schema downloads, xlink
// resolution and .gfs writing off (issue 168).

import Foundation

public final class ImportGMLResolver: ImportResolver, @unchecked Sendable {
    public static let contentTypeGML = "GML"
    public static let mimeTypeGML = "application/octet-stream"

    private static let gmlMatch = "<gml"
    /// isGML reads one buffer of this many characters.
    static let probeCharacters = 2048

    override public var contentType: String { Self.contentTypeGML }
    override public var mimeType: String { Self.mimeTypeGML }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".gml", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        return Self.leadingText(of: file, characters: Self.probeCharacters)?.contains(Self.gmlMatch) ?? false
    }
}

public final class ImportGMLZResolver: ImportResolver, @unchecked Sendable {
    override public var contentType: String { ImportGMLResolver.contentTypeGML }
    override public var mimeType: String { ImportGMLResolver.mimeTypeGML }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".zip", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        super.match(file) && Self.hasGML(file)
    }

    /// HasGML: an entry whose name ends ".gml", in any case.
    public static func hasGML(_ file: URL) -> Bool {
        zipArchive(file)?.entries.contains { $0.name.lowercased().hasSuffix(".gml") } ?? false
    }
}
