// OverlayTree.swift — the Overlay Manager's tree (G3.11a), as ATAK 5.5's
// HierarchyListAdapter shows MapOverlayManager's overlays:
//
// - the top level, by order (MENU_ITEM_COMP): Team (the XML's friendlyteam,
//   0), Markers (the "markerroot" parent, 2), Navigation (5) and Shapes
//   (the "shapesoverlays" parent, 7). The XML's overlays with parent
//   "markerroot" sit under Markers; the Range & Bearing map group sits
//   under Shapes (RangeAndBearingMapComponent); the Route Manager's list
//   is Navigation › Routes (RouteListModel).
// - a filter overlay's list (FilterMapOverlay.ListModelImpl) shows its
//   child overlays first, by order, then its own items, sorted. An item is
//   listed when every filter on passes: the field of view (Show All off)
//   and Self-Authored (the item's author is this device). A filter never
//   drops a list.
// - an empty list is hidden (EmptyListFilter; hideIfEmpty), all but
//   Markers, whose parent is made always visible (UserMapComponent).
// - a list's counts: its rows ("N Items") and, when more, its rows and
//   all its lists' rows below ("(M including sub-items)";
//   getDescendantCount counts a list as a row of its parent too).
// - the sorts the lists offer (getDefaultSortModes): alphabetical, and by
//   distance when a row has a place. Alphabetical is MENU_ITEM_COMP: lists
//   by order, then titles ignoring case, then uids. By distance, from the
//   self marker (else the map's centre): rows with a place first, nearest
//   first, then the rest alphabetically. A filter overlay keeps its child
//   lists first either way. (5.5's Z–A sort, SortAlphabetDesc, is offered
//   only by the TAK server channel lists; these lists fall back to
//   alphabetical.)
// - a search (searchImpl) asks each top-level list's Search.find, and
//   finds the list itself when its lowered title holds the term as typed
//   (rootSearchEngine). Each list's find lowers the term and:
//   - a filter overlay (ListModelImpl): a row whose title holds it, else
//     a child overlay's find; a list that matches isn't searched into;
//   - Routes (RouteListModel): a route by its title or a waypoint's
//     callsign;
//   - a parent (MapOverlayParent, Markers and Shapes): its lists' finds,
//     not their titles;
//   - the Range & Bearing group (MapGroupHierarchyListItem): an item
//     whose lowered title matches "*term*" ('*' in the term a wildcard).
//   One row per uid, sorted as the lists are.
// - File Overlays (G4.1c; MapOverlayManager.addFilesOverlay, order 9): a
//   list per content source (FeatureDataStoreMapOverlay, by its group
//   name, hidden when empty), and under it a row per root folder of each
//   file (FileOverlayList). With the field of view on, a row is kept only
//   when a feature of it lies in the view's box (isEmpty over
//   buildQueryParams2). Self-Authored, a map-item filter, drops every row
//   (MapItemFilter rejects FeatureSetHierarchyListItem), so the lists
//   empty and hide. A source list's count is its rows and its features
//   (getDescendantCount is the features); a row's is its own counts.
//   An open row (G4.2c) lists, in the store's order, the folders below it
//   (FeatureSetHierarchyListItem rows of their own, import_folder_icon, not
//   filtered) and then its own features (FeatureHierarchyListItem, its
//   style's icon in its colour); a closed one has its counts only. A search
//   asks each source list's find (FeatureDataStoreHierarchyListItem.find:
//   the features whose names hold the term, in the field of view when it is
//   on), which the store answers (`features`); its rows are features.
//   Beside the source lists, the "Geopackage" parent (G4.2b;
//   GeopackageMapComponent's MapOverlayParent, added to File Overlays): a
//   list per GeoPackage file (GeoPackageMapOverlay), titled by its name, its
//   uid the store's URI and "::null" (no type filter), and under it the
//   file's root folders. Hidden when empty, as its lists are.
// - Network Resources (G4.1d; ImportManagerMapOverlay, order 8): a row per
//   remote resource (RemoteResourceListItem), its sub-links under it, by
//   title; hidden when empty. A row has no place, so the field of view
//   keeps it; Self-Authored (MapItemFilter: not a map item) keeps only a
//   row with sub-links, and of those only theirs with sub-links. The list
//   and a row count their rows, never "including sub-items"
//   (getDescendantCount is getChildCount). A search finds a top row whose
//   title, URL or type holds the term (the list's find, no deeper).
// - Data Packages (G4.5c2; MissionPackageMapOverlay, order 4): a row per
//   package (MissionPackageHierarchyListItem), its map items and files
//   under it, sorted as the lists are. The list hides when it has no
//   package; a package hides when empty only while a filter is on. A
//   content row is a map item user: the field of view and Self-Authored
//   test its map item (a file's, the item it is attached to), and drop
//   the row when it has none (MapItemFilter, FOVFilter). The list and a
//   package count their rows (getDescendantCount is getChildCount). A
//   search finds a package by its name, who sent it, or a content: a
//   file by its name, a map item on the map by its title as "*term*".

import CryptoKit
import Foundation

public enum OverlayTree {
    /// MapOverlayParent ids and the Range & Bearing group's name.
    public static let markersID = "markerroot", shapesID = "shapesoverlays", rangeAndBearingID = "Range & Bearing"
    /// The Route Manager's overlay.
    public static let routesID = "routes"
    /// MapOverlayParent's id for the file overlays.
    public static let fileOverlaysID = "fileoverlays"
    /// GeopackageMapComponent's MapOverlayParent: its id and name.
    public static let geoPackagesID = "Geopackage"
    /// ImportManagerMapOverlay's identifier.
    public static let networkResourcesID = "com.atakmap.android.importfiles.ui.ImportManagerMapOverlay"
    /// MissionPackageMapOverlay's identifier.
    public static let dataPackagesID = "com.atakmap.android.missionpackage.ui.MissionPackageMapOverlay"

    public enum Sort: Sendable, Equatable {
        case alphabetical
        /// SortDistanceFrom: from this point (the self marker's, else the
        /// map's centre).
        case distance(from: CotPoint)
    }

    /// The filters on; nil is off.
    public struct Filters: Sendable, Equatable {
        /// FOVFilter: Show All off.
        public var fieldOfView: FieldOfView?
        /// AuthorFilter: Self-Authored on, with this device's uid.
        public var author: String?

        public init(fieldOfView: FieldOfView? = nil, author: String? = nil) {
            self.fieldOfView = fieldOfView; self.author = author
        }

        func accept(_ item: OverlayItem) -> Bool {
            if let fieldOfView, !fieldOfView.contains(item.location) { return false }
            if let author, item.author != author { return false }
            return true
        }
    }

    public struct Node: Sendable, Equatable, Identifiable {
        /// Its path from the top, unique in the tree (an item can be in two
        /// lists, and the XML repeats an id).
        public var id: String
        /// The overlay's id, or the item's uid.
        public var uid: String
        public var title: String
        /// The list's icon and colour (the XML's); nil for an item.
        public var icon: String?
        public var iconColor: String?
        /// The item; nil for a list.
        public var item: OverlayItem?
        /// A list's rows; nil for an item.
        public var children: [Node]?
        /// getPreferredListIndex: a list's order; -1 for an item.
        public var order: Int
        /// Which of 5.5's list classes it is, for search.
        var kind: Kind = .item
        /// A File Overlays row's file and folder; nil for anything else.
        public var file: FileOverlayRow?
        /// A feature's row (G4.2c); nil for anything else.
        public var feature: FeatureRow?
        /// A File Overlays source list's type; nil for anything else.
        public var fileSource: String?
        /// A File Overlays folder row's list type (FeatureSetHierarchyListItem's
        /// contentType, G4.2c3); nil for anything else, a GeoPackage's rows too.
        public var contentType: String?
        /// A GeoPackage's list: the file; nil for anything else.
        public var geoPackage: String?
        /// The counts 5.5 gives a list it doesn't build rows for (a file
        /// row's, a source list's features); nil to count the rows.
        var counts: (child: Int, descendant: Int)?
        /// A Network Resources row, and the URLs from the top row to it.
        public var remote: NetworkResourceRow?
        public var remoteTrail: [String] = []
        /// A Data Packages package row (G4.5c2); nil for anything else.
        public var dataPackage: DataPackageList?
        /// A package's content row, and its package's uid; nil for anything else.
        public var packageEntry: DataPackageEntry?
        public var packageUID: String?

        enum Kind: Sendable, Equatable {
            case item
            /// FilterMapOverlay.ListModelImpl (RouteListModel for Routes).
            case overlay
            /// MapOverlayParent.
            case parent
            /// MapGroupHierarchyListItem.
            case group
            /// FeatureDataStoreHierarchyListItem and its rows: their finds
            /// search features (G4.2c).
            case features
            /// ImportManagerMapOverlay's list and RemoteResourceListItems.
            case resources
            /// MissionPackageMapOverlay's list and its packages (G4.5c2).
            case dataPackages
        }

        public static func == (a: Node, b: Node) -> Bool {
            a.id == b.id && a.uid == b.uid && a.title == b.title && a.icon == b.icon && a.iconColor == b.iconColor
                && a.item == b.item && a.children == b.children && a.order == b.order && a.kind == b.kind
                && a.file == b.file && a.feature == b.feature && a.fileSource == b.fileSource
                && a.contentType == b.contentType
                && a.geoPackage == b.geoPackage
                && a.counts?.child == b.counts?.child && a.counts?.descendant == b.counts?.descendant
                && a.remote == b.remote && a.remoteTrail == b.remoteTrail
                && a.dataPackage == b.dataPackage && a.packageEntry == b.packageEntry && a.packageUID == b.packageUID
        }

        public var isList: Bool { children != nil }

        /// getChildCount.
        public var childCount: Int { counts?.child ?? children?.count ?? 0 }

        /// getDescendantCount: its rows, and its lists' descendants.
        public var descendantCount: Int {
            if let counts { return counts.descendant }
            guard let children else { return 0 }
            return children.count + children.reduce(0) { $0 + $1.descendantCount }
        }

        /// The row's count, as HierarchyListAdapter writes it; nil for an
        /// item.
        public var countText: String? {
            guard isList || counts != nil else { return nil }
            var text = childCount == 1 ? "1 Item" : "\(childCount) Items"
            if childCount > 0, descendantCount > childCount { text += " (\(descendantCount) including sub-items)" }
            return text
        }

        /// The point the distance sort measures from.
        var center: CotPoint? { item?.center ?? feature?.center }

        /// EmptyListFilter: an empty list that hides when empty.
        var isHiddenEmpty: Bool { isList && (children?.isEmpty ?? true) && uid != OverlayTree.markersID }
    }

    /// An Android drawable as 5.5 names one for an icon
    /// ("android.resource://<package>/" + R.drawable.<name>): MapOverlayManager's
    /// Shapes is `shape`, RangeAndBearingMapComponent's group `ruler`. 5.5
    /// writes the resource's number; the name stands for it here.
    public static func drawable(_ name: String) -> String { drawablePrefix + name }

    /// What `drawable` puts before the name.
    public static let drawablePrefix = "android.resource://com.atakmap.app.civ/"

    // MARK: - building

    /// The top-level lists over `items`, empty ones hidden.
    public static func build(_ items: [OverlayItem], files: [FileOverlayList] = [],
                             geoPackages: [FileOverlayList] = [],
                             resources: [NetworkResourceRow] = [], dataPackages: [DataPackageList] = [],
                             showEmptyDataPackages: Bool = false, filters: Filters = Filters(),
                             sort: Sort = .alphabetical, overlays: [OverlayConfig] = OverlayConfig.atak) -> [Node] {
        var placed: [String: [OverlayItem]] = [:]
        for item in items where filters.accept(item) {
            for id in OverlayConfig.place(item, in: overlays) { placed[id, default: []].append(item) }
        }
        let builder = Builder(placed: placed, sort: sort)

        var top = overlays.filter { $0.parent == nil }.map { builder.list($0, path: "") }
        let markers = overlays.filter { $0.parent == markersID }
        top.append(builder.parent(id: markersID, title: "Markers", icon: "asset://icons/affiliations.png", order: 2,
                                  children: markers.map { builder.list($0, path: "/" + markersID) }))
        let rangeAndBearing = items.filter { $0.group == .rangeAndBearing && filters.accept($0) }
        top.append(builder.parent(id: shapesID, title: "Shapes", icon: OverlayTree.drawable("shape"), order: 7, children: [
            builder.group(id: rangeAndBearingID, title: "Range & Bearing", icon: OverlayTree.drawable("ruler"),
                          items: rangeAndBearing, path: "/" + shapesID),
        ]))
        // Self-Authored keeps no file rows; the field of view is tested in
        // the store (FileOverlays lists only the rows in view)
        let fileLists = files.map { builder.files($0, rows: filters.author == nil ? $0.rows : []) }
        let geoPackageLists = geoPackages.map { builder.files($0, rows: filters.author == nil ? $0.rows : []) }
        top.append(builder.parent(id: fileOverlaysID, title: "File Overlays",
                                  icon: OverlayTree.drawable("ic_menu_overlays"), order: 9,
                                  children: fileLists + [builder.geoPackages(geoPackageLists)]))
        top.append(builder.resources(resources, selfAuthored: filters.author != nil))
        top.append(builder.dataPackages(dataPackages, filters: filters))
        // the Data Package tool opens the list as the root (navigateTo's
        // isRootList), so it shows empty there
        return top.filter { !$0.isHiddenEmpty || (showEmptyDataPackages && $0.uid == dataPackagesID) }
            .sorted(by: alphabetical)
    }

    private struct Builder {
        let placed: [String: [OverlayItem]]
        let sort: Sort

        /// A filter overlay's list: its child lists by order, then its items.
        func list(_ config: OverlayConfig, path: String) -> Node {
            let here = path + "/" + config.id + "#\(config.order)"
            let lists = config.children.map { list($0, path: here) }.sorted(by: alphabetical)
            let rows = rows(placed[config.id] ?? [], path: here)
            return Node(id: here, uid: config.id, title: config.title, icon: config.icon, iconColor: config.iconColor,
                        children: (lists + rows).filter { !$0.isHiddenEmpty }, order: config.order, kind: .overlay)
        }

        /// A MapOverlayParent's list.
        func parent(id: String, title: String, icon: String, order: Int, children: [Node]) -> Node {
            Node(id: "/" + id, uid: id, title: title, icon: icon,
                 children: children.filter { !$0.isHiddenEmpty }.sorted(by: alphabetical), order: order, kind: .parent)
        }

        /// A map group's list (MapGroupHierarchyListItem), no order of its own.
        func group(id: String, title: String, icon: String, items: [OverlayItem], path: String) -> Node {
            let here = path + "/" + id
            return Node(id: here, uid: id, title: title, icon: icon, children: rows(items, path: here), order: -1,
                        kind: .group)
        }

        /// The "Geopackage" parent under File Overlays: its files' lists.
        func geoPackages(_ lists: [Node]) -> Node {
            Node(id: "/" + fileOverlaysID + "/" + geoPackagesID, uid: geoPackagesID, title: geoPackagesID,
                 icon: OverlayTree.drawable("gpkg"),
                 children: lists.filter { !$0.isHiddenEmpty }.sorted(by: alphabetical), order: -1, kind: .parent)
        }

        /// A content source's list (FeatureDataStoreMapOverlay.ListItem), or
        /// a GeoPackage's, and its files' root folders, by title.
        func files(_ list: FileOverlayList, rows: [FileOverlayRow]) -> Node {
            let here = list.geoPackage.map { "/" + fileOverlaysID + "/" + geoPackagesID + "/" + $0 }
                ?? "/" + fileOverlaysID + "/" + list.type
            let children = rows.map { fileRow($0, icon: list.icon, path: here, contentType: list.geoPackage == nil ? list.type : nil) }
                .sorted(by: alphabetical)
            // getUID: the store's URI and its type filter (a GeoPackage's has none)
            let uid = list.geoPackage.map { URL(fileURLWithPath: $0).absoluteString + "::null" }
                ?? "spatial2::" + list.type
            var n = Node(id: here, uid: uid, title: list.title, icon: list.icon,
                         children: children, order: -1, kind: .features)
            if let path = list.geoPackage { n.geoPackage = path } else { n.fileSource = list.type }
            n.counts = (children.count, rows.reduce(0) { $0 + $1.descendantCount })
            return n
        }

        /// A FeatureSetHierarchyListItem: its counts, and its children in the
        /// store's order once it is open.
        func fileRow(_ row: FileOverlayRow, icon: String?, path: String, contentType: String?) -> Node {
            let here = path + "/" + row.uid
            var n = Node(id: here, uid: row.uid, title: row.title, icon: icon, order: -1, kind: .features)
            n.file = row
            n.contentType = contentType
            n.counts = (row.childCount, row.descendantCount)
            n.children = row.children.map { children in
                children.map { child in
                    switch child {
                    case .folder(let folder):
                        return fileRow(folder, icon: OverlayTree.drawable("import_folder_icon"), path: here,
                                       contentType: contentType)
                    case .feature(let feature):
                        return OverlayTree.featureNode(feature, path: here)
                    }
                }
            } ?? []
            return n
        }

        /// ImportManagerMapOverlay's list: a row per resource, with its
        /// sub-links (RemoteResourceListItem), by title.
        func resources(_ rows: [NetworkResourceRow], selfAuthored: Bool) -> Node {
            let here = "/" + networkResourcesID
            let children = resourceRows(rows, path: here, trail: [], selfAuthored: selfAuthored)
            var n = Node(id: here, uid: networkResourcesID, title: "Network Resources",
                         icon: OverlayTree.drawable("ic_menu_import_file"), children: children, order: 8,
                         kind: .resources)
            n.counts = (children.count, children.count)
            return n
        }

        private func resourceRows(_ rows: [NetworkResourceRow], path: String, trail: [String],
                                  selfAuthored: Bool) -> [Node] {
            rows.filter { !selfAuthored || !$0.children.isEmpty }.map { row in
                let here = path + "/" + row.uid
                let below = trail + [row.uid]
                let children = row.children.isEmpty ? nil
                    : resourceRows(row.children, path: here, trail: below, selfAuthored: selfAuthored)
                var n = Node(id: here, uid: row.uid, title: row.title, children: children, order: -1, kind: .resources)
                n.remote = row
                n.remoteTrail = below
                if let children { n.counts = (children.count, children.count) }
                return n
            }.sorted(by: alphabetical)
        }

        /// MissionPackageMapOverlay's list: a row per package, by title, its
        /// contents under it (G4.5c2).
        func dataPackages(_ packages: [DataPackageList], filters: Filters) -> Node {
            let here = "/" + dataPackagesID
            let filtering = filters.fieldOfView != nil || filters.author != nil
            let children = packages.map { dataPackage($0, filters: filters, path: here) }
                .filter { !filtering || !($0.children ?? []).isEmpty }
                .sorted(by: alphabetical)
            let modified = packages.contains(where: \.modified)
            var n = Node(id: here, uid: dataPackagesID, title: "Data Packages",
                         icon: OverlayTree.drawable(modified ? "ic_missionpackage_modified" : "ic_menu_missionpackage"),
                         children: children, order: 4, kind: .dataPackages)
            n.counts = (children.count, children.count)
            return n
        }

        private func dataPackage(_ package: DataPackageList, filters: Filters, path: String) -> Node {
            let here = path + "/" + package.uid
            let rows = package.entries.filter { OverlayTree.accept($0, filters) }.map { entry -> Node in
                var n = Node(id: here + "/" + entry.manifestUid, uid: OverlayTree.entryUID(entry), title: entry.title,
                             item: entry.item, order: -1)
                if case .file = entry.kind {
                    n.icon = entry.icon
                    n.iconColor = entry.iconColor.map { String(format: "#%08X", $0) }
                } else if entry.item == nil {
                    n.icon = entry.icon
                    n.iconColor = entry.iconColor.map { String(format: "#%08X", $0) }
                }
                n.packageEntry = entry
                n.packageUID = package.uid
                return n
            }.sorted(by: OverlayTree.order(sort))
            var n = Node(id: here, uid: package.uid, title: package.title,
                         icon: OverlayTree.drawable(package.modified ? "ic_missionpackage_modified"
                                                                     : "ic_menu_missionpackage"),
                         children: rows, order: -1, kind: .dataPackages)
            n.dataPackage = package
            n.counts = (rows.count, rows.count)
            return n
        }

        func rows(_ items: [OverlayItem], path: String) -> [Node] {
            items.map { Node(id: path + "/" + $0.id, uid: $0.id, title: $0.title, item: $0, order: -1) }
                .sorted(by: OverlayTree.order(sort))
        }
    }

    /// A FeatureHierarchyListItem's row: its name, its style's icon in its
    /// colour, its id its uid.
    static func featureNode(_ feature: FeatureRow, path: String) -> Node {
        var n = Node(id: path + "/" + feature.uid, uid: feature.uid, title: feature.name, icon: feature.icon,
                     iconColor: feature.icon == nil ? nil : String(format: "#%08X", feature.color), order: -1)
        n.feature = feature
        return n
    }

    /// A package content row's filter: a map item user is tested by its
    /// map item, and dropped without one while a filter is on.
    static func accept(_ entry: DataPackageEntry, _ filters: Filters) -> Bool {
        guard filters.fieldOfView != nil || filters.author != nil else { return true }
        let item: OverlayItem? = switch entry.kind {
        case .mapItem: entry.item
        case .file: entry.attachedItem
        }
        guard let item else { return false }
        return filters.accept(item)
    }

    /// A content row's uid: a map item's uid; a file's, the SHA-256 of its
    /// path (MissionPackageFileHierarchyListItem.getUID).
    public static func entryUID(_ entry: DataPackageEntry) -> String {
        switch entry.kind {
        case .mapItem(let uid): uid
        case .file(let path, _): JavaString.sha256Hex(path)
        }
    }

    // MARK: - searching

    /// The rows under `top` (the top-level lists) a search for `term`
    /// finds; none for an empty term (searchListAndFilterResults).
    /// `features` answers a File Overlays list's find: the features of a
    /// source list (`fileSource`) or a GeoPackage's list (`geoPackage`)
    /// whose names hold the term.
    public static func search(_ term: String, in top: [Node], sort: Sort = .alphabetical,
                              features: (Node, String) -> [FeatureRow] = { _, _ in [] }) -> [Node] {
        guard !term.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var found: [Node] = []
        for list in top {
            found += find(term, in: list, features: features)
            // The root search (rootSearchEngine) lowers the title, not the term.
            if list.title.lowercased().contains(term) { found.append(list) }
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.uid).inserted }.sorted(by: order(sort))
    }

    /// A list's Search.find, by its class; each lowers the term first.
    private static func find(_ term: String, in list: Node, features: (Node, String) -> [FeatureRow]) -> [Node] {
        let term = term.lowercased()
        let rows = list.children ?? []
        switch list.kind {
        case .item:
            return []
        case .features:
            // FeatureDataStoreHierarchyListItem.find: the store's features
            guard list.fileSource != nil || list.geoPackage != nil else { return [] }
            return features(list, term).map { featureNode($0, path: list.id) }
        case .dataPackages:
            // MissionPackageOverlayListModel: a package by its name, who
            // sent it, or a content (MissionPackageHierarchyListItem.find)
            guard list.dataPackage == nil else { return [] }
            return rows.filter { row in
                guard let p = row.dataPackage else { return false }
                return p.title.lowercased().contains(term) || p.userName.lowercased().contains(term)
                    || (row.children ?? []).contains { packageEntryFind(term, $0) }
            }
        case .resources:
            // RemoteResourcesOverlayListModel: a top row by title, URL or type.
            guard list.remote == nil else { return [] }
            return rows.filter { row in
                guard let r = row.remote, r.valid else { return false }
                return [r.title, r.url ?? "", r.type ?? ""].contains { $0.lowercased().contains(term) }
            }
        case .parent:
            // MapOverlayParent: its lists' finds, not their titles.
            return rows.flatMap { find(term, in: $0, features: features) }
        case .group:
            // MapGroupHierarchyListItem: deepFindItems(field, "*term*").
            // String.matches: the whole value.
            let pattern = "^(?:" + wildcardRegex("*" + term + "*") + ")$"
            return rows.filter { $0.title.lowercased().range(of: pattern, options: .regularExpression) != nil }
        case .overlay where list.uid == routesID:
            // RouteListModel: a route's title, or a waypoint's callsign.
            return rows.filter { row in
                ([row.title] + (row.item?.searchNames ?? [])).contains { !$0.isEmpty && $0.lowercased().contains(term) }
            }
        case .overlay:
            // ListModelImpl: a row by its title, else into a list.
            return rows.flatMap { row -> [Node] in
                if !row.title.isEmpty, row.title.lowercased().contains(term) { return [row] }
                return row.kind == .overlay ? find(term, in: row, features: features) : []
            }
        }
    }

    /// A content row's find: a file by its name; a map item on the map by
    /// its title as "*term*" (matchItemWithMetaString over callsign, title
    /// and shapeName); one that isn't, never.
    private static func packageEntryFind(_ term: String, _ row: Node) -> Bool {
        guard let entry = row.packageEntry else { return false }
        switch entry.kind {
        case .file:
            return entry.title.lowercased().contains(term)
        case .mapItem:
            guard entry.item != nil else { return false }
            let pattern = "^(?:" + wildcardRegex("*" + term + "*") + ")$"
            return row.title.lowercased().range(of: pattern, options: .regularExpression) != nil
        }
    }

    /// WildCard.wildcardAsRegex(s, '*'): '*' is any run, "\\*" a literal
    /// '*', and the regex characters are escaped.
    static func wildcardRegex(_ s: String) -> String {
        var regex = "", previous: Character = " "
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            defer { previous = c; i += 1 }
            if previous == "*" && c == "*" { continue }
            if c == "\\", i + 1 < chars.count, chars[i + 1] == "*" {
                regex += "\\*"
                i += 1
                continue
            }
            if c == "*" { regex += ".*"; continue }
            if "*\\[]^$?.{}+|()-:!&".contains(c) { regex += "\\" }
            regex.append(c)
        }
        return regex
    }

    // MARK: - sorting

    static func order(_ sort: Sort) -> (Node, Node) -> Bool {
        switch sort {
        case .alphabetical: alphabetical
        case .distance(let from): { nearer($0, $1, from: from) }
        }
    }

    /// MENU_ITEM_COMP.
    static func alphabetical(_ a: Node, _ b: Node) -> Bool { compare(a, b) < 0 }

    private static func compare(_ a: Node, _ b: Node) -> Int {
        switch (a.order >= 0, b.order >= 0) {
        case (true, true) where a.order != b.order: return a.order - b.order
        case (true, false): return -1
        case (false, true): return 1
        default: break
        }
        let titles = JavaString.compareIgnoringCase(a.title, b.title)
        return titles != 0 ? titles : JavaString.compareIgnoringCase(a.uid, b.uid)
    }

    /// ItemDistanceComparator.
    private static func nearer(_ a: Node, _ b: Node, from: CotPoint) -> Bool {
        switch (a.center, b.center) {
        case let (pa?, pb?):
            let da = Geodesy.distance(lat1: pa.lat, lon1: pa.lon, lat2: from.lat, lon2: from.lon)
            let db = Geodesy.distance(lat1: pb.lat, lon1: pb.lon, lat2: from.lat, lon2: from.lon)
            if da != db { return da < db }
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): break
        }
        return alphabetical(a, b)
    }
}

/// Java's String.compareToIgnoreCase: UTF-16 unit by unit, each folded to
/// upper then lower case.
extension JavaString {
    /// HashingUtils.sha256sum(String): the UTF-8 bytes' SHA-256, lower-case hex.
    static func sha256Hex(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func compareIgnoringCase(_ a: String, _ b: String) -> Int {
        let x = Array(a.utf16), y = Array(b.utf16)
        for (c1, c2) in zip(x, y) where c1 != c2 {
            let u1 = fold(c1, upper: true), u2 = fold(c2, upper: true)
            guard u1 != u2 else { continue }
            let l1 = fold(u1, upper: false), l2 = fold(u2, upper: false)
            if l1 != l2 { return Int(l1) - Int(l2) }
        }
        return x.count - y.count
    }

    /// Character.toUpperCase / toLowerCase on one UTF-16 unit: a unit
    /// whose mapping isn't one unit stays as it is.
    private static func fold(_ unit: UInt16, upper: Bool) -> UInt16 {
        guard let scalar = Unicode.Scalar(unit) else { return unit }
        let mapped = upper ? scalar.properties.uppercaseMapping : scalar.properties.lowercaseMapping
        let units = Array(mapped.utf16)
        return units.count == 1 ? units[0] : unit
    }
}
