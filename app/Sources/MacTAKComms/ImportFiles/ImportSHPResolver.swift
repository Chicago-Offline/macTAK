// ImportSHPResolver.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportSHPResolver and ImportSHPZResolver (G4.2a), content type
// "Shapefile", MIME application/octet-stream (the shapefile content
// source's importer).
//
// - ImportSHPResolver: a ".shp" whose first four bytes, big-endian, are
//   9994. Sorting copies the shapefile's member files (same name, any case
//   and extension, and <name>.shp.xml) into overlays/, unless the import
//   is in place. As 5.5: it copies whatever the flags say, a move too, and
//   with no copy, move or in-place flag; the base class's sorting is never
//   used.
// - ImportSHPZResolver: a ".zip" holding a .shp with that magic number, a
//   .shx and a .dbf. The base class sorts it.

import Foundation

public final class ImportSHPResolver: ImportResolver, @unchecked Sendable {
    public static let contentTypeSHP = "Shapefile"
    public static let mimeTypeSHP = "application/octet-stream"
    /// The shapefile header's file code.
    private static let magicNumber: UInt32 = 9994

    override public var contentType: String { Self.contentTypeSHP }
    override public var mimeType: String { Self.mimeTypeSHP }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".shp", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file), let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        return Self.isShp((try? handle.read(upToCount: 4)) ?? Data())
    }

    /// isShp: the first four bytes, big-endian, are the magic number.
    static func isShp(_ head: Data) -> Bool {
        guard head.count >= 4 else { return false }
        let b = [UInt8](head.prefix(4))
        return UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]) == magicNumber
    }

    override public func beginImport(_ file: URL, flags: Set<SortFlag>) -> Bool {
        if flags.contains(.importInPlace) {
            onFileSorted(src: file, dst: file, flags: flags)
            return true
        }
        // otherwise copy all related files
        guard let dest = destinationPath(for: file) else { return false }
        let destParent = dest.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath: destParent.path) {
            do {
                try fm.createDirectory(at: destParent, withIntermediateDirectories: true)
            } catch {
                NSLog("ImportSHPSort: Failed to create directory: \(destParent.path)")
                return false
            }
        }
        guard let files = Self.shapefileMemberFiles(file), !files.isEmpty else {
            NSLog("ImportSHPSort: Unable to locate any relevant files for file: \(file.path)")
            return false
        }
        for member in files {
            do {
                try Self.copy(member, to: destParent.appendingPathComponent(member.lastPathComponent))
            } catch {
                NSLog("ImportSHPSort: Failed to copy file: \(member.path)")
                return false
            }
        }
        onFileSorted(src: file, dst: destParent.appendingPathComponent(file.lastPathComponent), flags: flags)
        return true
    }

    /// getShapefileMemberFiles: the files beside `file` whose name, without
    /// its extension, is the same ignoring case, then <name>.shp.xml if it
    /// is there; nil when the directory or the name is missing.
    public static func shapefileMemberFiles(_ file: URL) -> [URL]? {
        let parent = file.deletingLastPathComponent()
        let fm = FileManager.default
        guard fm.fileExists(atPath: parent.path) else { return nil }
        let dataSetName = stripExtension(file.lastPathComponent)
        guard !dataSetName.isEmpty else { return nil }
        var files: [URL] = []
        if let names = try? fm.contentsOfDirectory(atPath: parent.path) {
            for name in names where !name.isEmpty
                && stripExtension(name).caseInsensitiveCompare(dataSetName) == .orderedSame {
                files.append(parent.appendingPathComponent(name))
            }
        }
        // also look for <dataset>.shp.xml
        let xml = parent.appendingPathComponent(file.lastPathComponent + ".xml")
        if fm.fileExists(atPath: xml.path) { files.append(xml) }
        return files
    }

    /// FileSystemUtils.stripExtension: the name up to its last '.', or the
    /// whole name when it has none or only a leading one.
    static func stripExtension(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return name }
        return String(name[..<dot])
    }
}

public final class ImportSHPZResolver: ImportResolver, @unchecked Sendable {
    override public var contentType: String { ImportSHPResolver.contentTypeSHP }
    override public var mimeType: String { ImportSHPResolver.mimeTypeSHP }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".zip", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        super.match(file) && Self.hasSHP(file)
    }

    /// HasSHP: a valid .shp, a .shx and a .dbf among the entries.
    public static func hasSHP(_ file: URL) -> Bool {
        guard let zip = zipArchive(file) else { return false }
        var shp = false, shx = false, dbf = false
        for entry in zip.entries {
            let name = entry.name.lowercased()
            if name.hasSuffix(".shp") {
                if let head = try? zip.prefix(of: entry, count: 4), ImportSHPResolver.isShp(head) {
                    shp = true
                } else {
                    NSLog("ImportSHPZSort: Found invalid archived SHP file: \(entry.name)")
                }
            } else if name.hasSuffix(".shx") {
                shx = true
            } else if name.hasSuffix(".dbf") {
                dbf = true
            }
            if shp && shx && dbf { break }
        }
        return shp && shx && dbf
    }
}
