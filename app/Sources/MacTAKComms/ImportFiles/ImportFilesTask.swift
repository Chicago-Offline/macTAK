// ImportFilesTask.swift — ATAK 5.5's com.atakmap.android.importfiles.task.
// ImportFilesTask (G4.1b): sort every file under a directory. 5.5 runs it
// once at start-up (ImportExportMapComponent.onCotServiceConnected) over
// <app cache>/atakdata, where files left for ATAK wait; macTAK runs it over
// Caches/macTAK/atakdata (FileOverlays starts it once the store is open).
//
// As 5.5:
// - subdirectories are sorted first, as met, then each file goes to the
//   first resolver that matches and sorts it;
// - no flags: every file is imported in place;
// - a file whose destination a file sorted earlier in this run already
//   took is left alone (the earlier one may still be importing), and so
//   is everything after it for that file;
// - a directory left empty is deleted, then each resolver that sorted
//   something finalises.
//
// 5.5 lists a directory in the file system's order; this sorts by name.

import Foundation

public final class ImportFilesTask {
    private let resolvers: ImportResolvers
    /// Destinations taken in this run (5.5's _sortedFiles).
    private var sortedFiles = Set<String>()

    public init(resolvers: ImportResolvers) {
        self.resolvers = resolvers
    }

    /// The app's atakdata directory: Caches/macTAK/atakdata, or
    /// Caches/macTAK/suites/<suite>/atakdata.
    public static func appDirectory(suite: String?) throws -> URL {
        var dir = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true)
            .appendingPathComponent("macTAK", isDirectory: true)
        if let suite { dir = dir.appendingPathComponent("suites", isDirectory: true).appendingPathComponent(suite) }
        return dir.appendingPathComponent("atakdata", isDirectory: true)
    }

    /// doInBackground over one directory: how many files were sorted.
    public func run(_ dir: URL) -> Int {
        let sorters = resolvers.kernelSorters()
        defer { resolvers.cleanup(sorters) }
        return sorters.isEmpty ? 0 : sort(dir, sorters)
    }

    func sort(_ dir: URL, _ sorters: [ImportResolver]) -> Int {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDirectory), isDirectory.boolValue else { return 0 }
        var count = 0
        for name in (try? fm.contentsOfDirectory(atPath: dir.path).sorted()) ?? [] {
            let file = dir.appendingPathComponent(name)
            var childIsDirectory: ObjCBool = false
            guard fm.fileExists(atPath: file.path, isDirectory: &childIsDirectory) else { continue }
            if childIsDirectory.boolValue {
                count += sort(file, sorters)
                continue
            }
            for sorter in sorters where sorter.match(file) {
                guard let dest = sorter.destinationPath(for: file) else { continue }
                if sortedFiles.contains(dest.path) { break }
                if sorter.beginImport(file, flags: []) {
                    count += 1
                    sortedFiles.insert(dest.path)
                    break
                }
            }
        }
        if (try? fm.contentsOfDirectory(atPath: dir.path))?.isEmpty ?? true {
            try? fm.removeItem(at: dir)
        }
        for sorter in sorters where sorter.fileSorted { sorter.finalizeImport() }
        return count
    }
}
