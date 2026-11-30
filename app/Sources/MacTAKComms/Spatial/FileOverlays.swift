// FileOverlays.swift — the file overlays at launch (G4.1a): the app half of
// ATAK 5.5's WktMapComponent. The engine opens the one feature store
// (mactak.render.OverlayStore, Databases/spatial2.sqlite under the ATAK
// directory); once it is open, this drops the files that are gone and
// parses what overlays/ holds that the store doesn't, as backgroundInit's
// fullScan does. The plan is made off the main thread; the engine calls are
// made on it.
//
// It also registers each content source's two importers (by type and by
// content type), as WktMapComponent's ContentSource does: an imported file
// reaches the store through them (G4.1b). Their importData is
// SpatialDbContentSource.importData: a file the store has is removed, then
// parsed again. The engine parses off the main thread, so success here
// means the parse is queued; its outcome, the notices, zoom to file and
// hiding the file come with G4.1c.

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
    /// The engine, once its store is open.
    private weak var engine: OverlayEngine?
    private var importers: [SpatialDbImporter] = []
    /// Called once the launch scan's engine calls are made.
    public var onScanned: (() -> Void)?

    public init(atakDir: URL, importers manager: ImporterManager? = nil) {
        self.atakDir = atakDir
        guard let manager else { return }
        for source in SpatialDbContentSource.all {
            // XXX in 5.5 too: "resolve type v. content type post 3.3"
            for contentType in [source.type, source.contentType] {
                let importer = SpatialDbImporter(contentType: contentType, source: source, overlays: self)
                importers.append(importer)
                manager.registerImporter(importer)
            }
        }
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
        self.engine = engine
        let atakDir = atakDir, paths = stored.map(\.path)
        Task.detached(priority: .utility) {
            let plan = OverlaysScanner.fullScan(atakDir: atakDir, stored: paths)
            await MainActor.run { [weak engine] in
                guard let engine else { return }
                for path in plan.removals { engine.removeOverlay(path: path) }
                for add in plan.adds { engine.addOverlay(path: add.path, hint: add.hint) }
                self.onScanned?()
            }
        }
        return true
    }

    /// SpatialDbContentSource.importData: file: URIs only; a file the store
    /// has is dropped first, then parsed with the source's provider.
    func importData(_ uri: URL, source: SpatialDbContentSource) -> ImportResult {
        guard uri.isFileURL, let engine, let stored = engine.overlays() else { return .failure }
        let path = uri.path
        if stored.contains(where: { $0.path == path }) { engine.removeOverlay(path: path) }
        engine.addOverlay(path: path, hint: source.providerHint(for: uri))
        return .success
    }

    /// SpatialDbContentSource.deleteData.
    func deleteData(_ uri: URL) -> Bool {
        guard let engine else { return false }
        engine.removeOverlay(path: uri.path)
        return true
    }
}

/// 5.5's WktImporter: one content source's importer for one content type.
@MainActor
final class SpatialDbImporter: Importer {
    let contentType: String
    let source: SpatialDbContentSource
    private unowned let overlays: FileOverlays

    init(contentType: String, source: SpatialDbContentSource, overlays: FileOverlays) {
        self.contentType = contentType
        self.source = source
        self.overlays = overlays
    }

    var supportedMIMETypes: Set<String> { source.supportedMIMETypes }

    func importData(_ uri: URL, mime: String, options: ImportOptions) -> ImportResult {
        overlays.importData(uri, source: source)
    }

    func deleteData(_ uri: URL, mime: String) -> Bool {
        uri.isFileURL && overlays.deleteData(uri)
    }
}
