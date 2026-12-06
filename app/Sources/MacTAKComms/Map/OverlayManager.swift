// OverlayManager.swift — what the Overlay Manager's rows do to the map's
// items (G3.11b), as 5.5's hierarchy actions do them:
//
// - the items it lists (OverlayItems): the contacts, the CoT markers, the
//   R&B lines where the map last drew them with their ground endpoints,
//   and the routes;
// - Visibility (MapItemHierarchyListItem.setVisible): an item is shown or
//   hidden only when that changes it. A route that changes shows or hides
//   its points with it, the markers it runs through too
//   (EditablePolyline.onVisibleChanged). A list shows or hides each of its
//   rows (AbstractHierarchyListItem2.setVisible), and is shown when all
//   its rows are, partly when some are, hidden when none are (or it has
//   none: getVisibility);
// - Delete (HierarchyListUserDelete): each item, a list's every row. A
//   contact or a CoT marker leaves the map here (removeFromGroup), an R&B
//   line or a route is deleted; an R&B endpoint leaves the list and its
//   line keeps the end where it was (an endpoint has no remove listener in
//   RangeAndBearingMapItem);
// - GoTo's point (MapItemHierarchyListItem.getPoint): a line's end (an
//   Arrow's point 2), a route's centre, a marker's point.
//
// An item that leaves the map takes its visibility with it (MapVisibility).
//
// File Overlays (G4.1c) keep their visibility in the store (FileOverlays):
// a row is shown when any of its features is (FeatureSetHierarchyListItem),
// a source list when any of its rows is, never partly
// (FeatureDataStoreHierarchyListItem is a Visibility, not a Visibility2).
// Its eye sets every feature set of its type, those out of view too; a
// delete takes a row's file, or every file of a source list, off the store
// and the disk.
//
// A GeoPackage (G4.2b) keeps its visibility in its own store, for the
// session (GeoPackageImporter): its list is shown when any row is, and its
// eye sets every feature set of the file. A delete of its list takes the
// file off the map, the catalog and the disk; a delete of one of its rows
// does nothing, as in 5.5 (the row can't find its file).
//
// A File Overlays row opens (G4.2c) onto folders, which act as rows do,
// and features (FeatureHierarchyListItem): a feature's eye is its own in
// the store, where the store keeps one (not a GeoPackage's), and a delete
// takes it out of the store (not the file), where the store deletes
// features (not a GeoPackage).
//
// Data Packages (G4.5c2): a map item row's eye is its item's, where the
// item is on the map; a file row always has one (5.5's
// MissionPackageFileHierarchyListItem is a Visibility), which is its content
// handler's and also writes the content's visible parameter; a package and
// the list are shown as their rows are, and have an eye when a row does
// (the list only with dpgkRootVisibilityToggle). A delete of a content row
// takes it out of its package only; a package's delete is the app's, which
// asks first whether its contents go too (DataPackages).
//
// Network Resources (G4.1d): a row's eye is its file's overlay and its
// sub-links', shown when any is, never partly (5.5's VisibilityMultiplexer
// is binary); a row whose files aren't in the store has none. A delete is
// the resource's, content and configuration (RemoteResourceListItem.delete).

import Combine
import Foundation
import MacTAKCot

@MainActor
public final class OverlayManager: ObservableObject {
    /// Visibility2's three states.
    public enum Visibility: Sendable, Equatable { case visible, partial, hidden }

    public let visibility: MapVisibility
    private let contacts: ContactStore
    private let markers: CotMarkerStore
    private let rangeBearing: RangeBearingLines
    private let routes: Routes
    private let routeEditor: RouteEditor
    private let pointEditor: PointEditor
    /// The R&B endpoints deleted from the list, by item id.
    @Published public private(set) var removedEndpoints: Set<String> = []
    private var watch: AnyCancellable?
    /// The file overlays (G4.1c), once the app has them.
    public weak var files: FileOverlays?
    /// The GeoPackage layers (G4.2b), once the app has them.
    public weak var geoPackages: GeoPackageImporter?
    /// The Network Resources (G4.1d), once the app has them.
    public weak var resources: NetworkResources?
    /// The Data Packages list (G4.5c2), once the app has it.
    public weak var dataPackages: DataPackages?

    public init(items: MapItems, routeEditor: RouteEditor, pointEditor: PointEditor) {
        contacts = items.contacts
        markers = items.markers
        rangeBearing = items.rangeBearing
        routes = items.routes
        visibility = items.visibility
        self.routeEditor = routeEditor
        self.pointEditor = pointEditor
        watch = items.changed.sink { [weak self] in self?.prune() }
    }

    // MARK: - the items

    /// Every item the Overlay Manager lists, as it is now.
    public func items() -> [OverlayItem] {
        let lines = rangeBearing.lines.flatMap { line -> [OverlayItem] in
            guard let ends = rangeBearing.placed[line.id] else { return [] }
            return OverlayItem.rangeAndBearing(line, start: ends.start, end: ends.end)
                .filter { !removedEndpoints.contains($0.id) }
        }
        return contacts.contacts.map(OverlayItem.init) + markers.markers.map(OverlayItem.init) + lines
            + routes.routes.map(OverlayItem.init)
    }

    /// Where GoTo takes the map for `item`.
    public func location(of item: OverlayItem) -> CotPoint? {
        switch item.location {
        case .point(let p): p
        case .line(let points) where item.type == RangeBearingEvent.type: points.last
        case .line: routes[item.id]?.center ?? item.center
        case nil: nil
        }
    }

    // MARK: - visibility

    /// Whether the row has an eye: a resource row needs its files in the store.
    public func hasVisibility(_ node: OverlayTree.Node) -> Bool {
        if let entry = node.packageEntry { return entry.isFile || entry.item != nil }
        if node.uid == OverlayTree.dataPackagesID, node.dataPackage == nil {
            guard dataPackages?.rootVisibilityToggle ?? true else { return false }
            return node.children?.contains(where: hasVisibility) ?? false
        }
        if node.dataPackage != nil { return node.children?.contains(where: hasVisibility) ?? false }
        if let row = node.remote { return row.visible != nil }
        if let feature = node.feature { return feature.visible != nil }
        if node.uid == OverlayTree.networkResourcesID { return node.children?.contains(where: hasVisibility) ?? false }
        return true
    }

    public func visibility(of node: OverlayTree.Node) -> Visibility {
        if let entry = node.packageEntry, entry.isFile { return entry.visible == true ? .visible : .hidden }
        if let row = node.file { return row.visible ? .visible : .hidden }
        if let feature = node.feature { return feature.visible == true ? .visible : .hidden }
        if let row = node.remote { return row.visible == true ? .visible : .hidden }
        if node.fileSource != nil || node.geoPackage != nil {
            return node.children?.contains { $0.file?.visible == true } == true ? .visible : .hidden
        }
        guard let children = node.children else { return visibility.isVisible(node.uid) ? .visible : .hidden }
        var partial = false, all = true
        for child in children where hasVisibility(child) {
            let state = visibility(of: child)
            partial = partial || state != .hidden
            all = all && state == .visible
        }
        return partial && all ? .visible : partial ? .partial : .hidden
    }

    public func isVisible(_ node: OverlayTree.Node) -> Bool { visibility(of: node) != .hidden }

    public func setVisible(_ node: OverlayTree.Node, _ visible: Bool) {
        if let entry = node.packageEntry, entry.isFile, let uid = node.packageUID {
            return dataPackages?.setFileVisible(uid, manifestUid: entry.manifestUid, visible) ?? ()
        }
        if let feature = node.feature {
            return feature.store == .overlays ? files?.setVisible(feature: feature, visible) ?? () : ()
        }
        if let row = node.file, row.store == .geoPackage { return geoPackages?.setVisible(row, visible) ?? () }
        if let row = node.file { return files?.setVisible(row, visible) ?? () }
        if let type = node.fileSource { return files?.setVisible(type: type, visible) ?? () }
        if let path = node.geoPackage { return geoPackages?.setVisible(path: path, visible) ?? () }
        if let row = node.remote { return resources?.setVisible(row, visible) ?? () }
        if let children = node.children {
            for child in children { setVisible(child, visible) }
            return
        }
        guard visibility.isVisible(node.uid) != visible else { return }
        visibility.set(node.uid, visible: visible)
        if let route = routes[node.uid] {
            visibility.set(route.points.map(\.uid), visible: visible)
        }
    }

    // MARK: - delete

    /// Deletes each item, and every row of each list. A data package goes
    /// with its contents when `packageContents` is set (the app asks).
    public func delete(_ nodes: [OverlayTree.Node], packageContents: Bool = false) {
        for node in nodes {
            if let entry = node.packageEntry, let uid = node.packageUID {
                dataPackages?.removeItem(uid, manifestUid: entry.manifestUid)
            } else if node.dataPackage != nil {
                if packageContents {
                    dataPackages?.deleteWithContents(node.uid)
                } else {
                    dataPackages?.deleteLeavingContents(node.uid)
                }
            } else if node.uid == OverlayTree.dataPackagesID, let children = node.children {
                delete(children, packageContents: packageContents)
            } else if node.remote != nil {
                if let r = resources?.resource(trail: node.remoteTrail) { resources?.delete(r, contentOnly: false) }
            } else if let type = node.fileSource {
                files?.delete(type: type)
            } else if let path = node.geoPackage {
                geoPackages?.delete(path: path)
            } else if let feature = node.feature {
                if feature.store == .overlays { files?.delete(feature: feature) }
            } else if let row = node.file, row.store == .geoPackage {
                geoPackages?.delete(row)
            } else if let row = node.file {
                files?.delete(row)
            } else if let children = node.children {
                delete(children, packageContents: packageContents)
            } else if let item = node.item {
                delete(item)
            }
        }
    }

    /// MapItem.removeFromGroup, by uid (a data package's Remove Contents).
    public func removeMapItem(_ uid: String) {
        if let item = items().first(where: { $0.id == uid }) { delete(item) }
    }

    private func delete(_ item: OverlayItem) {
        switch item.type {
        case OverlayItem.rangeAndBearingEndpointType: removedEndpoints.insert(item.id)
        case RangeBearingEvent.type: rangeBearing.remove(id: item.id)
        case Route.type where routes[item.id] != nil: routeEditor.delete(item.id)
        default:
            if markers[item.id] != nil { pointEditor.delete(item.id) } else { contacts.remove(item.id) }
        }
    }

    // MARK: - into a data package

    /// Whether a row can go into a data package (HierarchyListUserMissionPackage
    /// through MissionPackageExportMarshal's filters): a list that exports
    /// its rows (a filter overlay, a parent, a map group, a file source
    /// list), a file row, and a map item that isn't machine generated, a
    /// team member (atakRoleType) or never CoT (an R&B line's end). A
    /// package's map item row exports its item. The rest (Network
    /// Resources, GeoPackages, features, Data Packages and their files)
    /// don't.
    public func isPackageExportable(_ node: OverlayTree.Node) -> Bool {
        if let entry = node.packageEntry { return entry.item.map(isPackageExportable) ?? false }
        if node.dataPackage != nil || node.uid == OverlayTree.dataPackagesID { return false }
        if node.remote != nil || node.uid == OverlayTree.networkResourcesID { return false }
        if node.feature != nil || node.geoPackage != nil { return false }
        if let row = node.file { return row.store != .geoPackage }
        if node.fileSource != nil { return true }
        if node.uid == OverlayTree.geoPackagesID { return false }
        if node.isList { return true }
        return node.item.map(isPackageExportable) ?? false
    }

    /// MissionPackageExportMarshal.filterItem.
    private func isPackageExportable(_ item: OverlayItem) -> Bool {
        if item.type == OverlayItem.rangeAndBearingEndpointType { return false }
        if contacts[item.id] != nil || !(item.role ?? "").isEmpty { return false }
        if let how = markers[item.id]?.event.how, how.hasPrefix("m-") { return false }
        return true
    }

    /// The tree as HierarchyListUserMissionPackage shows it: only what can
    /// go into a package, no deeper than a file row (acceptEntry), and the
    /// lists left empty hidden.
    public func packageExportTree(_ nodes: [OverlayTree.Node]) -> [OverlayTree.Node] {
        nodes.compactMap { node in
            guard isPackageExportable(node) else { return nil }
            var n = node
            if node.file != nil {
                n.children = []
            } else if let children = node.children {
                n.children = packageExportTree(children)
                if n.children?.isEmpty == true, node.uid != OverlayTree.markersID { return nil }
            }
            return n
        }
    }

    /// toObjectOf(MissionPackageExportWrapper): the map items and files the
    /// rows hold (a list, its rows'; a file source, all its files).
    public func packageExport(_ nodes: [OverlayTree.Node]) -> DataPackageExport {
        var exports: [DataPackageExport] = []
        for node in nodes where isPackageExportable(node) {
            if let entry = node.packageEntry, let item = entry.item {
                exports.append(DataPackageExport(uids: [item.id]))
            } else if let row = node.file {
                exports.append(DataPackageExport(paths: [row.path]))
            } else if let type = node.fileSource {
                exports.append(DataPackageExport(paths: files?.paths(ofType: type) ?? []))
            } else if let children = node.children {
                exports.append(packageExport(children))
            } else if let item = node.item {
                exports.append(DataPackageExport(uids: [item.id]))
            }
        }
        return .merged(exports)
    }

    // MARK: - forgetting what left

    /// Forgets the visibility of what left the map, and the deleted
    /// endpoints of lines that are gone.
    func prune() {
        var present = Set(contacts.contacts.map(\.uid))
        present.formUnion(markers.markers.map(\.uid))
        for line in rangeBearing.lines {
            present.formUnion([line.id, line.id + ".start", line.id + ".end"])
        }
        for route in routes.routes {
            present.insert(route.id)
            present.formUnion(route.points.map(\.uid))
        }
        visibility.keepOnly(present)
        let endpoints = removedEndpoints.intersection(present)
        if endpoints != removedEndpoints { removedEndpoints = endpoints }
    }
}
