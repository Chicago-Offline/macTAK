// ImportResolvers.swift — the resolver side of ATAK 5.5's
// ImportExportMapComponent (G4.1b):
//
// - `kernelSorters` is ImportFilesTask.GetKernelSorters: a fresh list of
//   resolvers in 5.5's order, each set up by initImportResolver;
// - initImportResolver gives each resolver ImportReceiver (a sorted file
//   goes to the importer for its content and MIME type) and the callback
//   registry's callbacks; cleanupResolvers takes them off.
//
// 5.5's other two listeners there come with the Import Manager (G4.1c):
// ImportFileSortedListener (go to the file's content handler, before the
// receiver; FileOverlays.sortedListener) and NotifyingImportListener
// ("Finished Import: <name>" with SHOW_NOTIFICATIONS, its tap zooming to
// the file). The app sets both before it imports anything. The Overlay
// Manager refreshes when the engine has parsed (FileOverlays.poll).

import Foundation

public final class ImportResolvers: @unchecked Sendable {
    /// 5.5's GetKernelSorters order, by class: each later G4 PR ports its
    /// resolvers into their place here. ImportMissionV1PackageResolver is
    /// twice: strict after the user icon sets, then non-strict last.
    public static let kernelOrder = [
        "ImportKMLResolver", "ImportAlternateContactResolver", "ImportCotResolver", "ImportDRWResolver",
        "ImportDTEDResolver", "ImportDTEDZv1Resolver", "ImportDTEDZv2Resolver", "ImportGeoJsonResolver",
        "ImportGeoJsonZResolver", "ImportGMLResolver", "ImportGMLZResolver", "ImportGPXResolver",
        "ImportGPXRouteResolver", "ImportLPTResolver", "ImportMVTResolver", "ImportMVTResolver(.mbtiles)",
        "ImportPrefResolver", "ImportSHPResolver", "ImportSHPZResolver", "ImportMissionV1PackageResolver",
        "ImportMissionV2PackageResolver", "ImportUserIconSetResolver", "ImportTXTResolver(.txt)",
        "ImportTXTResolver(.xml)",
        // then the dynamically registered resolvers (GeoPackageImportResolver), then:
        "ImportLayersResolver", "ImportSupportInfoResolver", "ImportVideoResolver", "ImportAPKResolver",
        "ImportTilesetResolver", "ImportKMZPackageResolver", "ImportGRGResolver", "ImportKMZResolver",
        "ImportSQLiteResolver", "ImportJSONPrefResolver", "ImportCertResolver", "ImportJPEGResolver(.jpg)",
        "ImportJPEGResolver(.jpeg)", "ImportINFZResolver", "ImportMissionV1PackageResolver(non-strict)",
    ]

    /// 5.5's atak/ directory.
    public let atakDir: URL
    public let registry: ImportResolverCallbackRegistry
    private let receiver: ImportReceiver
    private let lock = NSLock()
    /// ImportExportMapComponent's kernel importer resolvers, added at run
    /// time (GeoPackageImportResolver, G4.2b); GetKernelSorters puts them
    /// after the TXT resolvers.
    private var dynamic: [ImportResolver] = []
    /// ImportFileSortedListener: told of a sorted file first.
    public var fileSortedListener: (any FileSortedListener)?
    /// NotifyingImportListener.
    public var importListener: (any ImportListener)?
    /// The engine's ogr.Open, for the KMZ resolver's last check (G4.2a);
    /// with none, no KMZ matches.
    public var ogrDriverName: ImportKMZResolver.OGRDriverName?
    /// Toast.LENGTH_LONG, for the callbacks' toasts (GPXRouteCallback);
    /// called on the sorting thread.
    public var toast: (@Sendable (String) -> Void)?

    public init(atakDir: URL, importers: ImporterManager,
                registry: ImportResolverCallbackRegistry = ImportResolverCallbackRegistry()) {
        self.atakDir = atakDir
        self.registry = registry
        receiver = ImportReceiver(importers: importers)
        // registerCallbacks' entries, as each one's resolver is ported
        registry.register(ImportGPXResolver.self, .init(fileSorted: [GPXRouteCallback { [weak self] text in
            self?.toast?(text)
        }]))
    }

    /// GetKernelSorters: the ported resolvers in 5.5's order, initialised.
    /// `kmzStrict` is the KMZ resolver's strict mode (the import task's
    /// FlagKMZStrictMode). Clean them up (`cleanup`) when done.
    public func kernelSorters(kmzStrict: Bool = false) -> [ImportResolver] {
        let overlays = atakDir.appendingPathComponent(SpatialDbContentSource.overlaysDirectory, isDirectory: true)
        var sorters: [ImportResolver] = [
            ImportKMLResolver(displayName: "KML File", destinationDir: overlays),
            ImportGeoJsonResolver(displayName: "GeoJSON", destinationDir: overlays),
            ImportGeoJsonZResolver(displayName: "Zipped GeoJSON", destinationDir: overlays),
            ImportGMLResolver(displayName: "GML", destinationDir: overlays),
            ImportGMLZResolver(displayName: "Zipped GML", destinationDir: overlays),
            ImportGPXResolver(displayName: "GPX File", destinationDir: overlays),
            ImportGPXRouteResolver(displayName: "GPX File", destinationDir: overlays),
            ImportSHPResolver(displayName: "Shapefile", destinationDir: overlays),
            ImportSHPZResolver(displayName: "Zipped Shapefile", destinationDir: overlays),
        ]
        lock.lock()
        sorters += dynamic
        lock.unlock()
        sorters += [
            ImportKMZResolver(displayName: "KMZ File", destinationDir: overlays, strict: kmzStrict,
                              ogrDriverName: ogrDriverName),
        ]
        sorters.forEach(initImportResolver)
        return sorters
    }

    /// addImporterClass: a resolver for every later list, once.
    public func addImporterClass(_ resolver: ImportResolver) {
        lock.lock()
        defer { lock.unlock() }
        if !dynamic.contains(where: { $0 === resolver }) { dynamic.append(resolver) }
    }

    /// removeImporterClass.
    public func removeImporterClass(_ resolver: ImportResolver) {
        lock.lock()
        defer { lock.unlock() }
        dynamic.removeAll { $0 === resolver }
    }

    /// initImportResolver.
    public func initImportResolver(_ resolver: ImportResolver) {
        if let fileSortedListener { resolver.addFileSortedListener(fileSortedListener) }
        resolver.addFileSortedListener(receiver)
        if let importListener { resolver.addFileImportedListener(importListener) }
        registry.registerResolver(resolver)
    }

    /// cleanupResolvers.
    public func cleanup(_ resolvers: [ImportResolver]) {
        for r in resolvers {
            if let fileSortedListener { r.removeFileSortedListener(fileSortedListener) }
            r.removeFileSortedListener(receiver)
            if let importListener { r.removeFileImportedListener(importListener) }
            registry.unregisterResolver(r)
        }
    }
}

/// 5.5's ImportReceiver as a FileSortedListener: the sorted file goes to the
/// importer for its content and MIME type, off the sorting thread (5.5's
/// ImportParserThread pool; here the main actor, where importers run).
final class ImportReceiver: FileSortedListener, @unchecked Sendable {
    private let importers: ImporterManager

    init(importers: ImporterManager) {
        self.importers = importers
    }

    func onFileSorted(_ n: ImportResolver.FileSortedNotification) {
        guard !n.dstUri.isEmpty, let uri = URL(string: n.dstUri) else {
            NSLog("ImportReceiver: Import requires URI or URI list.")
            return
        }
        let options = ImportOptions(showNotifications: n.sortFlags.contains(.showNotifications),
                                    zoomToFile: n.sortFlags.contains(.zoomToFile),
                                    hideFile: n.sortFlags.contains(.hideFile))
        let importers = importers
        Task { @MainActor in
            // 5.5 asks the MarshalManager when the type is missing; every
            // ported resolver gives both
            guard let importer = importers.findImporter(contentType: n.contentType, mime: n.mimeType) else {
                NSLog("ImportReceiver: failed to import \(n.dstUri), no Importer found.")
                return
            }
            _ = importer.importData(uri, mime: n.mimeType, options: options)
        }
    }
}
