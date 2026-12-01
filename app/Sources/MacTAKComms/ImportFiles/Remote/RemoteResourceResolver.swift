// RemoteResourceResolver.swift — ATAK 5.5's RemoteResourceResolver
// (G4.1d), which LayersMapComponent adds to the import resolvers: a ".kml"
// with a NetworkLink, or an ".xml" of RemoteResources, becomes Network
// Resources.
//
// As 5.5:
// - it matches by extension (.kml or .xml), then content: a KML with
//   "<kml" and "<NetworkLink", an XML whose first 8192 characters hold
//   "<RemoteResource>". (5.5's KMZ branch can't be reached: an extension
//   that isn't .kml or .xml has already failed.)
// - a KML's links become resources: the href (its query not added), the
//   link's name else the href's file name, the type from that file name's
//   extension ("OTHER" with none), the file named by the link's id when it
//   has one, kept under tools/import/cache, the link's refresh. An XML's
//   resources are read as import_links.xml is.
// - one resource opens the add/edit dialog on it; more (or none) are
//   added, updated, with "Added N KML network links" (or "Failed to add
//   KML network links"), and the Overlay Manager opens at Network
//   Resources;
// - a KML is then imported as it is, where it is, by the KML importer;
// - beginImport returns false, so ImportFileTask tries the next resolver
//   that matched: when the user picks Network Resource for a KML, the KML
//   resolver sorts it too.

import Foundation

public final class RemoteResourceResolver: ImportResolver, @unchecked Sendable {
    /// CONTENT_TYPE.
    public static let contentTypeRemoteResource = "Remote Resource"

    private weak var resources: NetworkResources?

    override public var contentType: String { Self.contentTypeRemoteResource }
    override public var mimeType: String { ImportKMLResolver.mimeTypeKML }

    @MainActor
    init(resources: NetworkResources) {
        self.resources = resources
        super.init(ext: ".kml",
                   destinationDir: resources.atakDir.appendingPathComponent(SpatialDbContentSource.overlaysDirectory,
                                                                            isDirectory: true),
                   displayName: "Network Resource")
    }

    override public func match(_ file: URL) -> Bool {
        let isKML = FileNames.checkExtension(file, "kml"), isXML = FileNames.checkExtension(file, "xml")
        guard isKML || isXML, let data = try? Data(contentsOf: file) else { return false }
        return isKML ? NetworkLinks.isNetworkKML(data) : NetworkLinks.isNetworkXML(data)
    }

    override public func beginImport(_ file: URL, flags: Set<SortFlag>) -> Bool {
        let isKML = FileNames.checkExtension(file, "kml")
        let data = try? Data(contentsOf: file)
        let links = isKML ? data.map(NetworkLinks.parse) ?? [] : []
        Task { @MainActor [weak resources] in
            guard let resources else { return }
            let list: [RemoteResource]
            if isKML {
                list = links.compactMap { Self.resource(from: $0, cache: resources.linkCacheDir) }
            } else {
                list = RemoteResourcesFile.load(file) ?? []
            }
            if list.count == 1 {
                resources.ui?.editResource(list[0], kind: list[0].isKML ? .kml : .other, forceUpdate: true)
            } else {
                if resources.addResources(list, update: true) {
                    resources.ui?.toast("Added \(list.count) KML network links")
                    resources.ui?.openNetworkResources()
                } else {
                    resources.ui?.toast("Failed to add KML network links")
                }
            }
            // import the rest of the KML normally
            if isKML { resources.importKML(file) }
        }
        return false
    }

    /// createRemoteResource.
    @MainActor
    static func resource(from nl: NetworkLinks.NetworkLink, cache: URL) -> RemoteResource? {
        guard let url = nl.link?.href, !url.isEmpty else { return nil }
        let afterSlash = url.lastIndex(of: "/").map { String(url[url.index(after: $0)...]) } ?? url
        var fileName = FileNames.sanitizeFilename(afterSlash)
        if let q = fileName.firstIndex(of: "?"), q > fileName.startIndex { fileName = String(fileName[..<q]) }
        let name = (nl.name ?? "").isEmpty ? fileName : nl.name!
        let ext = fileName.lastIndex(of: ".").map { String(fileName[fileName.index(after: $0)...]) }
        if let id = nl.id, !id.isEmpty { fileName = id + (ext.map { "." + $0 } ?? "") }
        let r = RemoteResource(name: name, url: url)
        r.setType(ext ?? "OTHER")
        r.localPath = cache.appendingPathComponent(fileName).path
        r.setRefreshSeconds(nl.link?.refreshInterval)
        r.deleteOnExit = false
        return r
    }
}
