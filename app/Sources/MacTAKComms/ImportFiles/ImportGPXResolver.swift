// ImportGPXResolver.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportGPXResolver and ImportGPXRouteResolver (G4.2a).
//
// - ImportGPXResolver: a ".gpx" whose first 1024 characters hold "<gpx" is
//   sorted into overlays/ and imported as content type "GPX", MIME
//   application/gpx+xml (the GPX content source's importer).
// - ImportGPXRouteResolver: the same match, but a sorted file only goes to
//   the file-sorted listeners: no import listeners, and `fileSorted` stays
//   unset (5.5's override skips the base's onFileSorted).
//
// The callback registry gives both GPXRouteCallback (G3.10 routes from
// the file's routes and tracks), as 5.5 registers it for
// ImportGPXResolver and its subclasses.

import Foundation

open class ImportGPXResolver: ImportResolver, @unchecked Sendable {
    public static let contentTypeGPX = "GPX"
    public static let mimeTypeGPX = "application/gpx+xml"

    private static let gpxMatch = "<gpx"
    /// isGpx reads one buffer of this many characters.
    static let probeCharacters = 1024

    override open var contentType: String { Self.contentTypeGPX }
    override open var mimeType: String { Self.mimeTypeGPX }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".gpx", destinationDir: destinationDir, displayName: displayName)
    }

    override open func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        return Self.leadingText(of: file, characters: Self.probeCharacters)?.contains(Self.gpxMatch) ?? false
    }
}

public final class ImportGPXRouteResolver: ImportGPXResolver, @unchecked Sendable {
    override public func onFileSorted(src: URL, dst: URL, flags: Set<SortFlag>) {
        notifyFileSortedListeners(src: src, dst: dst, flags: flags)
    }
}
