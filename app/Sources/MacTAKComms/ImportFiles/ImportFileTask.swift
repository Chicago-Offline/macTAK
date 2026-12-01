// ImportFileTask.swift — ATAK 5.5's com.atakmap.android.importfiles.task.
// ImportFileTask (G4.1b): import one file.
//
// - Every resolver that matches is collected (a directory only by those
//   that take directories), then each one still in the set may trim it
//   (filterFoundResolvers).
// - None left: "Did not import unsupported file: <name>".
// - More than one and FlagPromptOnMultipleMatch: the user picks, from the
//   set deduplicated by displayable name; the pick goes first. With one
//   name left, nobody is asked.
// - For each candidate in turn: if a different file is already at its
//   destination, FlagSkipDeleteOnMD5Match drops an unchanged file (same
//   MD5) and reports it done, and FlagPromptOverwrite asks first. Then the
//   resolver sorts it with the flags below; the first that does wins.
// - The sort flags: SHOW_NOTIFICATIONS, ZOOM_TO_FILE and HIDE_FILE from
//   their task flags, then IMPORT_COPY with FlagCopyFile, else
//   IMPORT_INPLACE with FlagImportInPlace, else IMPORT_MOVE.
//
// The prompts are the caller's (the Import Manager's dialogs, G4.1c); the
// result's error is the text 5.5 puts in its "Import Cancelled" dialog.
// 5.5's content:// (Gallery) paths come with G4.7b.

import CryptoKit
import Foundation

public struct ImportFileTask {
    /// 5.5's int flags, as a set.
    public struct Flags: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let validateExt = Flags(rawValue: 1)
        public static let promptOverwrite = Flags(rawValue: 1 << 1)
        public static let skipDeleteOnMD5Match = Flags(rawValue: 1 << 2)
        /// Leave the original where it is (copy); otherwise it is moved.
        public static let copyFile = Flags(rawValue: 1 << 3)
        /// Import from where it is, unless copyFile.
        public static let importInPlace = Flags(rawValue: 1 << 4)
        public static let kmzStrictMode = Flags(rawValue: 1 << 5)
        public static let promptOnMultipleMatch = Flags(rawValue: 1 << 6)
        public static let showNotificationsDuringImport = Flags(rawValue: 1 << 7)
        public static let zoomToFile = Flags(rawValue: 1 << 8)
        public static let hideFile = Flags(rawValue: 1 << 9)
    }

    /// 5.5's Result2.
    public struct Result {
        public let file: URL?
        /// The resolver's extension without the dot, upper-cased ("KML").
        public let type: String?
        public let fileMD5: String?
        public let resolver: ImportResolver?
        /// Nil on success.
        public let error: String?
        public var isSuccess: Bool { error == nil }

        static func failure(_ error: String) -> Result {
            Result(file: nil, type: nil, fileMD5: nil, resolver: nil, error: error)
        }
    }

    /// Which of several matching resolvers to use: an index into the list,
    /// or nil to cancel (5.5's TileButtonDialog).
    public typealias Choose = @Sendable (_ file: URL, _ candidates: [ImportResolver]) async -> Int?
    /// Whether to overwrite the file at a destination, or nil to cancel.
    public typealias ConfirmOverwrite = @Sendable (_ destination: URL) async -> Bool?

    public let resolvers: ImportResolvers
    public var flags: Flags
    public var choose: Choose?
    public var confirmOverwrite: ConfirmOverwrite?

    public init(resolvers: ImportResolvers, flags: Flags = [], choose: Choose? = nil,
                confirmOverwrite: ConfirmOverwrite? = nil) {
        self.resolvers = resolvers
        self.flags = flags
        self.choose = choose
        self.confirmOverwrite = confirmOverwrite
    }

    /// doInBackground: import the file at `path` (a path or a file: URI).
    public func run(_ path: String) async -> Result {
        guard !path.isEmpty else { return .failure("No file specified") }
        let sorters = resolvers.kernelSorters(kmzStrict: flags.contains(.kmzStrictMode))
        if sorters.isEmpty { return .failure("Found no app import handlers") }
        let file = path.hasPrefix("file:") ? URL(string: path).map { URL(fileURLWithPath: $0.path) } : URL(fileURLWithPath: path)
        guard let file else { return .failure("Import file not found: \(path)") }
        return await sort(file, sorters)
    }

    private func sort(_ file: URL, _ sorters: [ImportResolver]) async -> Result {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) else {
            resolvers.cleanup(sorters)
            return .failure("Import file not found: \(file.lastPathComponent)")
        }
        var matching = sorters.filter { (!isDirectory.boolValue || $0.directoriesSupported) && $0.match(file) }
        for r in matching where matching.contains(where: { $0 === r }) {
            r.filterFoundResolvers(&matching, file: file)
        }
        if matching.isEmpty {
            resolvers.cleanup(sorters)
            return .failure("Did not import unsupported file: \(file.lastPathComponent)")
        }
        if matching.count > 1 && flags.contains(.promptOnMultipleMatch) {
            // promptForUserOrder: one entry per displayable name, first kept
            var names = Set<String>()
            matching = matching.filter { names.insert($0.displayableName).inserted }
            if names.count > 1, let choose {
                guard let pick = await choose(file, matching), matching.indices.contains(pick) else {
                    return .failure("Cancelled import: \(file.lastPathComponent)")
                }
                matching.insert(matching.remove(at: pick), at: 0)
            }
        }
        resolvers.cleanup(sorters.filter { s in !matching.contains { $0 === s } })
        return await performImport(file, matching)
    }

    private func performImport(_ file: URL, _ matching: [ImportResolver]) async -> Result {
        defer { resolvers.cleanup(matching) }
        let fm = FileManager.default
        for sorter in matching {
            guard let dest = sorter.destinationPath(for: file) else { continue }
            var md5 = ""
            let sameFile = file.resolvingSymlinksInPath().standardizedFileURL.path
                == dest.resolvingSymlinksInPath().standardizedFileURL.path
            if fm.fileExists(atPath: dest.path) && !sameFile {
                md5 = Self.md5(file) ?? ""
                if flags.contains(.skipDeleteOnMD5Match), let existing = Self.md5(dest), existing == md5 {
                    // unchanged: drop the new copy, report the one in place
                    try? fm.removeItem(at: file)
                    return Result(file: dest, type: Self.type(sorter, dest), fileMD5: md5, resolver: sorter, error: nil)
                }
                // cancelled, or not to be overwritten
                if flags.contains(.promptOverwrite), let confirmOverwrite, await confirmOverwrite(dest) != true {
                    return .failure("Cancelled import: \(file.lastPathComponent)")
                }
            }
            if sorter.beginImport(file, flags: sortFlags) {
                return Result(file: dest, type: Self.type(sorter, dest), fileMD5: md5, resolver: sorter, error: nil)
            }
        }
        return .failure("Did not import unsupported file: \(file.lastPathComponent)")
    }

    /// The task flags as the resolvers' sort flags.
    var sortFlags: Set<ImportResolver.SortFlag> {
        var s = Set<ImportResolver.SortFlag>()
        if flags.contains(.showNotificationsDuringImport) { s.insert(.showNotifications) }
        if flags.contains(.zoomToFile) { s.insert(.zoomToFile) }
        if flags.contains(.hideFile) { s.insert(.hideFile) }
        if flags.contains(.copyFile) {
            s.insert(.importCopy)
        } else if flags.contains(.importInPlace) {
            s.insert(.importInPlace)
        } else {
            s.insert(.importMove)
        }
        return s
    }

    /// The resolver's extension without its dot, upper-cased; else the file's.
    static func type(_ sorter: ImportResolver, _ dest: URL) -> String {
        if let ext = sorter.ext, !ext.isEmpty { return String(ext.dropFirst()).uppercased() }
        return dest.pathExtension.uppercased()
    }

    /// HashingUtils.md5sum: lower-case hex, or nil when unreadable.
    static func md5(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
