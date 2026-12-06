// ImportCotResolver.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportCotResolver (G4.5a): a .cot file is dispatched as a CoT event
// rather than sorted into a directory.
//
// As 5.5:
// - it matches a name ending .cot, in any case, whose first 384
//   characters hold both "<event" and "<point";
// - its sort reads the whole file as UTF-8 and hands the text to the
//   begin-import listeners (CotCallback), and none else: the file-sorted
//   and import listeners never hear of it, so no overlay or notice comes
//   of it; an empty file isn't sorted;
// - its destination is the file itself, so it is never copied or moved;
// - "CoT Event", content type "CoT Event", MIME application/cot+xml.

import Foundation

public final class ImportCotResolver: ImportResolver, @unchecked Sendable {
    /// PROBE_SIZE: the characters match reads.
    static let probeSize = 384

    override public var contentType: String { "CoT Event" }
    override public var mimeType: String { "application/cot+xml" }

    public init(displayName: String, destinationDir: URL?) {
        super.init(ext: ".cot", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        // it is a .cot, now lets see if it contains reasonable CoT
        guard let head = Self.leadingText(of: file, characters: Self.probeSize) else {
            NSLog("ImportCotResolver: Failed to read .cot stream: \(file.path)")
            return false
        }
        return Self.isCoT(head)
    }

    /// isCoT: holds both "<event" and "<point".
    public static func isCoT(_ content: String) -> Bool {
        guard !content.isEmpty else {
            NSLog("ImportCotResolver: Unable to match empty content")
            return false
        }
        return content.contains("<event") && content.contains("<point")
    }

    override public func beginImport(_ file: URL, flags: Set<SortFlag>) -> Bool {
        guard let data = FileManager.default.contents(atPath: file.path) else {
            NSLog("ImportCotResolver: Failed to load CoT Event: \(file.path)")
            return false
        }
        let event = String(decoding: data, as: UTF8.self)
        guard !event.isEmpty else {
            NSLog("ImportCotResolver: Failed to load CoT Event: \(file.path)")
            return false
        }
        return notifyBeginImportListeners(file, flags: flags, opaque: event)
    }

    override public func destinationPath(for file: URL) -> URL? { file }
}
