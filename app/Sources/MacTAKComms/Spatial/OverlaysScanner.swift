// OverlaysScanner.swift — the overlays/ scan at launch (G4.1a), ported from
// ATAK 5.5's com.atakmap.spatial.wkt.OverlaysScanner and the part of
// WktMapComponent.fullScan around it:
//
// - refresh: a file the store has that is gone from disk is dropped
//   (WktMapComponent.refresh);
// - scan: overlays/ is walked; each content source accepts, rejects or
//   recurses into each entry, and an accepted file the store doesn't have
//   yet is parsed with that source's provider. Only the sources that
//   recursed into a directory look at what is inside it.
//
// 5.5 parses on a pool of five threads; here the plan is made off the main
// thread and the engine parses on its own worker (EngineBridge.addOverlay).
// 5.5 walks a directory in File.listFiles order, which is the file
// system's; this walks it sorted by name, so a scan is repeatable. 5.5's
// FileDatabase hook (no FileDatabase is registered in 5.5) is left out.

import Foundation

public enum OverlaysScanner {
    /// What the launch refresh and scan do to the store.
    public struct Plan: Equatable, Sendable {
        /// Files the store has that are gone: remove them.
        public var removals: [String] = []
        /// Files to parse, each with its source's provider.
        public var adds: [Add] = []
    }

    public struct Add: Equatable, Sendable {
        public let path: String
        public let hint: String
        public let type: String
    }

    /// WktMapComponent.fullScan: refresh against `stored` (the store's
    /// files), then scan `atakDir`/overlays with `sources`.
    public static func fullScan(atakDir: URL, stored: [String],
                                sources: [SpatialDbContentSource] = SpatialDbContentSource.all) -> Plan {
        let fm = FileManager.default
        var plan = Plan()
        plan.removals = stored.filter { !fm.fileExists(atPath: $0) }
        let kept = Set(stored).subtracting(plan.removals)
        let overlays = atakDir.appendingPathComponent(SpatialDbContentSource.overlaysDirectory, isDirectory: true)
        scan(overlays, depth: 0, sources: sources, contains: kept, into: &plan.adds)
        return plan
    }

    /// OverlaysScanner.scanImpl.
    static func scan(_ file: URL, depth: Int, sources: [SpatialDbContentSource],
                     contains: Set<String>, into adds: inout [Add]) {
        var recurse: [SpatialDbContentSource] = []
        for src in sources {
            switch src.processAccept(file, depth: depth) {
            case .accept:
                if !contains.contains(file.path) {
                    adds.append(Add(path: file.path, hint: src.providerHint(for: file), type: src.type))
                }
            case .reject:
                break
            case .recurse:
                recurse.append(src)
            }
        }
        // children named under the parent's own path, as File.listFiles makes
        // them: the store keeps paths as given, symlinks (/var) unresolved
        guard !recurse.isEmpty,
              let names = try? FileManager.default.contentsOfDirectory(atPath: file.path) else { return }
        for name in names.sorted() {
            scan(file.appendingPathComponent(name), depth: depth + 1, sources: recurse, contains: contains, into: &adds)
        }
    }
}
