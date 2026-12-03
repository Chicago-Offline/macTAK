// ImportDTEDResolvers.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportDTEDResolver and ImportDTEDZResolver (G4.4a).
//
// - ImportDTEDResolver ("DTED Cell"): a file named .dt0 to .dt3, in any
//   case, is moved into DTED/ under the name its header gives
//   (readDtedFile: "w123/n37.dt1"), as content type "DTED", MIME
//   application/dted. As 5.5, it always moves the file, whatever the
//   import's copy flag says, and a file already at its place is left
//   there unsorted. Nothing imports a "DTED" file further: the engine
//   serves DTED/ itself (AtakDted, 5.5's ElevationMapComponent).
// - ImportDTEDZResolver ("Zipped DTED directories"): a .zip (v1) or .dpk
//   (v2) holding a DTED entry. Once it matches it is the only resolver
//   used (filterFoundResolvers), and its sort is DTEDZCallback's: the
//   cells are unpacked into DTED/, the archive stays where it is, and no
//   import listener hears of it.
//
// Not as 5.5: a cell that can't be opened has no destination (5.5 throws a
// RuntimeException out of getDestinationPath).

import Foundation

public final class ImportDTEDResolver: ImportResolver, @unchecked Sendable {
    /// What readDtedFile reads: DTED's User Header Label, as characters.
    static let headerCharacters = 24

    override public var contentType: String { "DTED" }
    override public var mimeType: String { "application/dted" }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: nil, destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        Self.isDted(file.lastPathComponent)
    }

    override public func beginImport(_ file: URL, flags: Set<SortFlag>) -> Bool {
        guard let dest = destinationPath(for: file) else { return false }
        // Nothing to do
        if file.standardizedFileURL.path == dest.standardizedFileURL.path { return true }
        let fm = FileManager.default
        let parent = dest.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            do {
                try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            } catch {
                NSLog("ImportDTEDResolver: could not create: \(parent.path)")
                return false
            }
        }
        // FileSystemUtils.renameTo: a rename, else a copy and a delete
        if rename(file.path, dest.path) != 0 {
            do {
                try Self.copy(file, to: dest)
                try fm.removeItem(at: file)
            } catch {
                NSLog("ImportDTEDResolver: Failed to rename \(file.path) to \(dest.path)")
                return false
            }
        }
        onFileSorted(src: file, dst: dest, flags: flags)
        return true
    }

    override public func destinationPath(for file: URL) -> URL? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: Self.headerCharacters * 4)) ?? Data()
        return Self.readDtedFile(head, fileName: file.lastPathComponent, destinationDir: destinationDir)
    }

    /// isDted / ImportDTEDZResolver.containsDT: ends .dt0 to .dt3, any case.
    static func isDted(_ name: String) -> Bool {
        let s = name.lowercased()
        return [".dt3", ".dt2", ".dt1", ".dt0"].contains { s.hasSuffix($0) }
    }

    /// readDtedFile: where a cell goes, from its first 24 characters (DTED's
    /// User Header Label): the longitude's hemisphere and degrees
    /// (characters 11, 4-6) name the directory, the latitude's hemisphere
    /// and last two degree digits (19, 13-14) the file, which keeps
    /// `fileName`'s extension, lower-cased. Nil when there are fewer than
    /// 24 characters or the name has no extension.
    static func readDtedFile(_ head: Data, fileName: String, destinationDir: URL?) -> URL? {
        let b = Array(String(decoding: head, as: UTF8.self).prefix(headerCharacters))
        guard b.count == headerCharacters else { return nil }
        let filename = String([b[19], b[13], b[14]]).lowercased()
        let basedir = String([b[11], b[4], b[5], b[6]]).lowercased()
        let origName = fileName.lowercased()
        // 5.5's substring(lastIndexOf('.')) throws without one
        guard let dot = origName.lastIndex(of: ".") else { return nil }
        let path = FileNames.sanitizeWithSpacesAndSlashes(basedir + "/" + filename + origName[dot...])
        return (destinationDir ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
            .appendingPathComponent(path)
    }
}

public class ImportDTEDZResolver: ImportResolver, @unchecked Sendable {
    override public var contentType: String { "Zipped DTED" }
    override public var mimeType: String { "application/zip" }

    fileprivate init(ext: String, displayName: String, destinationDir: URL?) {
        super.init(ext: ext, destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        // it is a .zip, now lets see if it contains a DTED directory
        return hasDTED(file)
    }

    override public func filterFoundResolvers(_ resolvers: inout [ImportResolver], file: URL) {
        // this should be the only sorter used for zipped dted
        resolvers = [self]
    }

    override public func beginImport(_ file: URL, flags: Set<SortFlag>) -> Bool {
        notifyBeginImportListeners(file, flags: flags, opaque: nil)
    }

    override public func onFileSorted(src: URL, dst: URL, flags: Set<SortFlag>) {
        notifyFileSortedListeners(src: src, dst: dst, flags: flags)
    }

    /// hasDTED: an entry ending .dt0 to .dt3 whose own name starts with a
    /// lower-case n, s, w or e, or else whose header readDtedFile can read.
    func hasDTED(_ file: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else {
            NSLog("ImportDTEDZResolver: ZIP does not exist: \(file.path)")
            return false
        }
        guard let zip = Self.zipArchive(file) else {
            NSLog("ImportDTEDZResolver: Failed to find DTED content in: \(file.path)")
            return false
        }
        for entry in zip.entries where ImportDTEDResolver.isDted(entry.name) {
            let s = DTEDZCallback.javaFileName(entry.name)
            if ["n", "s", "w", "e"].contains(where: { s.hasPrefix($0) }) {
                NSLog("ImportDTEDZResolver: Matched archived DTED: \(file.path)")
                return true
            }
            // fallback to read the data in the dted file since its not marked correctly on the filename
            if let head = try? zip.prefix(of: entry, count: ImportDTEDResolver.headerCharacters * 4),
               ImportDTEDResolver.readDtedFile(head, fileName: entry.name, destinationDir: destinationDir) != nil {
                NSLog("ImportDTEDZResolver: Matched archived DTED: \(file.path)")
                return true
            }
        }
        return false
    }
}

/// ImportDTEDZResolver.ImportDTEDZv1Resolver: a .zip.
public final class ImportDTEDZv1Resolver: ImportDTEDZResolver, @unchecked Sendable {
    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".zip", displayName: displayName, destinationDir: destinationDir)
    }
}

/// ImportDTEDZResolver.ImportDTEDZv2Resolver: a .dpk.
public final class ImportDTEDZv2Resolver: ImportDTEDZResolver, @unchecked Sendable {
    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".dpk", displayName: displayName, destinationDir: destinationDir)
    }
}
