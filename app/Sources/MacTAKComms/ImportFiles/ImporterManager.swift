// ImporterManager.swift — ATAK 5.5's com.atakmap.android.importexport.
// ImporterManager and Importer (G4.1b): the importers by content type, and
// the one for a sorted file's content and MIME type. ImportReceiver hands
// a sorted file to it; the file overlays' content sources register theirs
// (FileOverlays), as WktMapComponent does.
//
// 5.5's manager is static; here the app owns one, on the main actor, where
// the engine calls are made.

import Foundation

/// 5.5's ImportExportMapComponent ImportReceiver extras.
public struct ImportOptions: Equatable, Sendable {
    public var showNotifications = false
    public var zoomToFile = false
    public var hideFile = false

    public init(showNotifications: Bool = false, zoomToFile: Bool = false, hideFile: Bool = false) {
        self.showNotifications = showNotifications
        self.zoomToFile = zoomToFile
        self.hideFile = hideFile
    }
}

/// 5.5's Importer, for files (`importData(Uri, ...)`); stream and CoT
/// imports come with their importers.
@MainActor
public protocol Importer: AnyObject {
    var contentType: String { get }
    var supportedMIMETypes: Set<String> { get }
    func importData(_ uri: URL, mime: String, options: ImportOptions) -> ImportResult
    func deleteData(_ uri: URL, mime: String) -> Bool
}

@MainActor
public final class ImporterManager {
    /// Content type → its importers, in the order registered (LinkedHashSet).
    private var importers: [String: [any Importer]] = [:]

    public init() {}

    public func registerImporter(_ importer: any Importer) {
        var s = importers[importer.contentType] ?? []
        if !s.contains(where: { $0 === importer }) { s.append(importer) }
        importers[importer.contentType] = s
    }

    public func unregisterImporter(_ importer: any Importer) {
        importers[importer.contentType]?.removeAll { $0 === importer }
    }

    /// The first importer of `contentType` that takes `mime`.
    public func findImporter(contentType: String, mime: String) -> (any Importer)? {
        importers[contentType]?.first { $0.contentType == contentType && $0.supportedMIMETypes.contains(mime) }
    }
}
