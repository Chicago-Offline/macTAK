// FileOverlays.swift — the file overlays at launch (G4.1a): the app half of
// ATAK 5.5's WktMapComponent. The engine opens the one feature store
// (mactak.render.OverlayStore, Databases/spatial2.sqlite under the ATAK
// directory); once it is open, this drops the files that are gone and
// parses what overlays/ holds that the store doesn't, as backgroundInit's
// fullScan does. The plan is made off the main thread; the engine calls are
// made on it.

import Foundation

/// The engine calls the file overlays need (EngineBridge in the app).
@MainActor
public protocol OverlayEngine: AnyObject {
    func addOverlay(path: String, hint: String)
    func removeOverlay(path: String)
    /// The store's files and types; nil until the store opens.
    func overlays() -> [(path: String, type: String)]?
}

@MainActor
public final class FileOverlays {
    /// 5.5's atak/ directory for this copy of the app.
    public let atakDir: URL
    private var scanned = false

    public init(atakDir: URL) {
        self.atakDir = atakDir
    }

    /// The app's ATAK directory: Application Support/macTAK, or
    /// Application Support/macTAK/suites/<suite> for a --settings-suite
    /// copy. 5.5's layout goes under it: overlays/, Databases/.
    public nonisolated static func appDirectory(suite: String?) throws -> URL {
        var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true)
            .appendingPathComponent("macTAK", isDirectory: true)
        if let suite { dir = dir.appendingPathComponent("suites", isDirectory: true).appendingPathComponent(suite) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The launch refresh and scan, once, when the engine's store is open;
    /// false while it isn't yet (call again).
    @discardableResult
    public func scanWhenReady(_ engine: OverlayEngine) -> Bool {
        guard !scanned else { return true }
        guard let stored = engine.overlays() else { return false }
        scanned = true
        let atakDir = atakDir, paths = stored.map(\.path)
        Task.detached(priority: .utility) {
            let plan = OverlaysScanner.fullScan(atakDir: atakDir, stored: paths)
            await MainActor.run { [weak engine] in
                guard let engine else { return }
                for path in plan.removals { engine.removeOverlay(path: path) }
                for add in plan.adds { engine.addOverlay(path: add.path, hint: add.hint) }
            }
        }
        return true
    }
}
