// GeoPackageImportResolver.swift — ATAK 5.5's gov.tak.api.importfiles.
// GeoPackageImportResolver (G4.2b), the one GeoPackageImporter registers
// at start-up (GeopackageMapComponent: addImporterClass), so it sorts
// after the TXT resolvers with the other run-time resolvers.
//
// As 5.5:
// - its extension is "gpkg", without the dot: a name that ends "gpkg" in
//   any case matches, and one that doesn't end "gpkg" exactly is sorted to
//   "<name>gpkg" ("A.GPKG" to "A.GPKGgpkg");
// - a match is also a GeoPackage (GeoPackage.isGeoPackage): a file whose
//   header says "SQLite format 3" and that has a gpkg_contents table or
//   view. Whether it holds features isn't asked (the deprecated app
//   resolver asked; this one doesn't);
// - it sorts into the ATAK directory itself (FileSystemUtils.getRoot), not
//   overlays/;
// - a sorted file goes to the file-sorted listeners only, so the importer
//   for "GeoPackage", application/octet-stream gets it: no import
//   listeners, and `fileSorted` stays unset (its onFileSorted override
//   skips the base's).

import Foundation

public final class GeoPackageImportResolver: ImportResolver, @unchecked Sendable {
    /// GeoPackageImporter.CONTENT_TYPE and MIME_TYPE.
    public static let contentTypeGeoPackage = "GeoPackage"
    public static let mimeTypeGeoPackage = "application/octet-stream"
    /// The name GeoPackageImporter gives it.
    public static let displayName = "GeoPackage Feature Layer"

    override public var contentType: String { Self.contentTypeGeoPackage }
    override public var mimeType: String { Self.mimeTypeGeoPackage }

    /// `atakDir` is 5.5's FileSystemUtils.getRoot.
    public init(atakDir: URL) {
        super.init(ext: "gpkg", destinationDir: atakDir, displayName: Self.displayName)
    }

    override public func match(_ file: URL) -> Bool {
        super.match(file) && Self.isGeoPackage(file)
    }

    override public func onFileSorted(src: URL, dst: URL, flags: Set<SortFlag>) {
        notifyFileSortedListeners(src: src, dst: dst, flags: flags)
    }

    /// GeoPackage.isGeoPackage: a file (not a directory) whose first 16
    /// bytes, trimmed as Java trims, read "SQLite format 3", and whose
    /// database, opened read-only, has a table or view named gpkg_contents
    /// in any case. The application id ("GP10") isn't checked: 5.5 left it
    /// out because its sample data lacked it.
    public static func isGeoPackage(_ file: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              let handle = try? FileHandle(forReadingFrom: file) else { return false }
        let header = (try? handle.read(upToCount: 72)) ?? Data()
        try? handle.close()
        let magic = String(decoding: header.prefix(16), as: UTF8.self)
        guard javaTrim(magic) == "SQLite format 3" else { return false }
        guard let db = try? SQLiteDatabase(readingOnly: file) else { return false }
        var exists = false
        try? db.query("SELECT name FROM sqlite_master WHERE type IN ('table', 'view') AND name=? COLLATE NOCASE LIMIT 1",
                      ["gpkg_contents"]) { _ in exists = true }
        return exists
    }

    /// String.trim: every character up to U+0020 off both ends (the header's
    /// NUL among them).
    private static func javaTrim(_ s: String) -> String {
        let scalars = s.unicodeScalars
        guard let first = scalars.firstIndex(where: { $0.value > 0x20 }),
              let last = scalars.lastIndex(where: { $0.value > 0x20 }) else { return "" }
        return String(scalars[first...last])
    }
}
