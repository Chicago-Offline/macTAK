// CotCallback.swift — ATAK 5.5's com.atakmap.android.importfiles.
// callbacks.CotCallback (G4.5a): ImportCotResolver's begin-import
// listener, given it by the callback registry.
//
// As 5.5: the event's text goes to IMPORT_COT (here `importCot`, which the
// app points at ServerConnections.importCot), and a file under atakdata
// is then deleted, so the next start-up's ImportFilesTask doesn't import
// it again. A file anywhere else stays. The test is 5.5's: the path
// starts with atakdata's, as text.
//
// 5.5 deletes it with SecureDelete: the file is truncated, unlinked, and
// its open handle then overwritten with zeros. The truncate and unlink are
// ported; the overwrite isn't, as on APFS it writes new blocks (copy on
// write) and leaves the old ones as they were.

import Foundation

public final class CotCallback: BeginImportListener, @unchecked Sendable {
    /// IMPORT_COT's broadcast: the event's text.
    public typealias ImportCot = @Sendable (String) -> Void

    /// The app's atakdata directory (ImportFilesTask.appDirectory); nil
    /// for none.
    private let atakdata: @Sendable () -> URL?
    private let importCot: ImportCot

    public init(atakdata: @escaping @Sendable () -> URL?, importCot: @escaping ImportCot) {
        self.atakdata = atakdata
        self.importCot = importCot
    }

    public func onBeginImport(_ file: URL, flags: Set<ImportResolver.SortFlag>, opaque: Any?) -> Bool {
        guard let xml = opaque as? String else { return false }
        importCot(xml)
        // remove the .cot file from source location so it won't be reimported next time ATAK starts
        if let atakdata = atakdata(), file.path.hasPrefix(atakdata.path), Self.secureDelete(file) {
            NSLog("CotCallback: Deleted import CoT: \(file.path)")
        }
        return true
    }

    /// SecureDelete.delete, less the overwrite (see the header): false
    /// when the file is missing or can't be written.
    static func secureDelete(_ file: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path), fm.isWritableFile(atPath: file.path) else { return false }
        if let handle = FileHandle(forWritingAtPath: file.path) {
            try? handle.truncate(atOffset: 0)
            try? handle.close()
        }
        return (try? fm.removeItem(at: file)) != nil
    }
}
