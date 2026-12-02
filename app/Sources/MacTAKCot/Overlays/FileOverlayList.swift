// FileOverlayList.swift — the Overlay Manager's File Overlays (G4.1c), as
// ATAK 5.5 lists the file overlays' store: one list per content source
// (FeatureDataStoreMapOverlay, its feature-set type its filter), and under
// it a row per root folder of each file (FeatureDataStoreHierarchyListItem's
// roots, FeatureSetHierarchyListItem rows). The store reads them for the
// tree (FileOverlays, MacTAKComms); OverlayTree places them under the File
// Overlays parent.
//
// A GeoPackage (G4.2b) has a store of its own: one list per file
// (GeoPackageMapOverlay), its rows that file's root folders, under the
// "Geopackage" parent (GeoPackageImporter, MacTAKComms).
//
// A row opens (G4.2c) onto its children, as FeatureSetHierarchyListItem's
// getChildAt gives them: the folders below it (rows themselves, the next
// folder of the feature sets' names), then the features of its own feature
// set (FeatureHierarchyListItem, a FeatureRow). The store reads a row's
// children only while it is open.

import Foundation

/// A file's bounds, as FileOverlayContentHandler keeps them.
public struct GeoBounds: Sendable, Equatable {
    public var south, west, north, east: Double

    public init(south: Double, west: Double, north: Double, east: Double) {
        self.south = south; self.west = west; self.north = north; self.east = east
    }

    /// Its corners, for a fit (ATAKUtilities.scaleToFit).
    public var corners: [CotPoint] {
        [CotPoint(lat: north, lon: west), CotPoint(lat: north, lon: east),
         CotPoint(lat: south, lon: east), CotPoint(lat: south, lon: west)]
    }
}

/// Which store a File Overlays row is in.
public enum FileOverlayStore: Sendable, Equatable {
    /// The file overlays' store, Databases/spatial2.sqlite (WktMapComponent).
    case overlays
    /// The file's own GeoPackage store (GeoPackageImporter, G4.2b).
    case geoPackage
}

/// One folder of one file in the store (a FeatureSetHierarchyListItem): a
/// root folder, or one below it.
public struct FileOverlayRow: Sendable, Equatable {
    /// The file.
    public var path: String
    /// The folder's name: a root's is the first folder of its feature sets'
    /// names.
    public var folder: String
    /// The folders from the root down to this one (a root's is its own name).
    public var trail: [String]
    /// Whether any of its features is shown (isVisible).
    public var visible: Bool
    /// getChildCount: its folders below and its own features.
    public var childCount: Int
    /// getDescendantCount: every feature in it.
    public var descendantCount: Int
    /// The file's bounds, nil with no geometry (then there is no GoTo).
    public var bounds: GeoBounds?
    /// The store it is in.
    public var store: FileOverlayStore
    /// Its folders, then its features, in 5.5's order; nil while it is
    /// closed (not read).
    public var children: [FileOverlayChild]?

    public init(path: String, folder: String, trail: [String]? = nil, visible: Bool, childCount: Int,
                descendantCount: Int, bounds: GeoBounds?, store: FileOverlayStore = .overlays,
                children: [FileOverlayChild]? = nil) {
        self.path = path; self.folder = folder; self.trail = trail ?? [folder]; self.visible = visible
        self.childCount = childCount; self.descendantCount = descendantCount; self.bounds = bounds
        self.store = store; self.children = children
    }

    /// FeatureSetHierarchyListItem.getTitle: after the last '/' of the
    /// folder, the '/' kept (a root folder has none).
    public var title: String {
        guard let slash = folder.lastIndex(of: "/") else { return folder }
        return String(folder[slash...])
    }

    /// Unique in the tree: the file and its folders from the root.
    public var uid: String { path + "#" + trail.joined(separator: "/") }

    /// A folder below it, its counts as the store gives them.
    public func child(_ folder: String, visible: Bool, childCount: Int, descendantCount: Int) -> FileOverlayRow {
        FileOverlayRow(path: path, folder: folder, trail: trail + [folder], visible: visible, childCount: childCount,
                       descendantCount: descendantCount, bounds: bounds, store: store)
    }
}

/// What an open row holds.
public enum FileOverlayChild: Sendable, Equatable {
    /// A folder below it (createChildSet).
    case folder(FileOverlayRow)
    /// A feature of its own feature set.
    case feature(FeatureRow)
}

/// One feature (FeatureHierarchyListItem): a row with no children.
public struct FeatureRow: Sendable, Equatable {
    /// Its id in its store.
    public var fid: Int64
    /// getTitle: the feature's name ("" with none).
    public var name: String
    /// iconUriFromStyle: the style's icon, or 5.5's generic, polyline or
    /// shape drawable; nil for none.
    public var icon: String?
    /// colorFromStyle: the style's colour, opaque (ARGB).
    public var color: UInt32
    /// Whether the geometry is a point.
    public var isPoint: Bool
    /// The geometry's envelope.
    public var bounds: GeoBounds
    /// A point's altitude HAE (getAltitude), nil for none.
    public var altitude: Double?
    /// Whether it is shown; nil when its store keeps no visibility per
    /// feature (no Visibility action: a GeoPackage's).
    public var visible: Bool?
    /// Whether its store deletes features (the Delete action).
    public var deletable: Bool
    /// The store it is in, and the GeoPackage for a GeoPackage's.
    public var store: FileOverlayStore
    public var geoPackage: String?

    public init(fid: Int64, name: String, icon: String?, color: UInt32, isPoint: Bool, bounds: GeoBounds,
                altitude: Double? = nil, visible: Bool? = nil, deletable: Bool = false,
                store: FileOverlayStore = .overlays, geoPackage: String? = nil) {
        self.fid = fid; self.name = name; self.icon = icon; self.color = color; self.isPoint = isPoint
        self.bounds = bounds; self.altitude = altitude; self.visible = visible; self.deletable = deletable
        self.store = store; self.geoPackage = geoPackage
    }

    /// getUID: the feature's id.
    public var uid: String { String(fid) }

    /// getPoint: the envelope's centre, at the altitude.
    public var center: CotPoint {
        CotPoint(lat: (bounds.north + bounds.south) / 2, lon: (bounds.west + bounds.east) / 2,
                 hae: altitude ?? CotPoint.unknown)
    }
}

/// A feature as its details show it (G4.2c2): the map item 5.5's
/// `FeatureDataStoreDeepMapItemQuery.featureToMapItem` makes for a click
/// on it, which `FeaturesDetailsDropdownReceiver` shows.
public struct FeatureDetails: Sendable, Equatable {
    /// Its row: id, name, icon, geometry, eye, store.
    public var feature: FeatureRow
    /// The title: its name, else its name attribute, else "[Unnamed]".
    public var title: String
    /// The Metadata tab's HTML (`attributesToMetadata`: the "html"
    /// attribute, or a table of every attribute); empty with no attributes,
    /// which the tab shows as "No Metadata".
    public var html: String
    /// The Details tab's remarks.
    public var remarks: String
    /// Its feature set's name.
    public var featureSet: String
    /// The file it came from (`Utils.getSourceFile`); nil when its store
    /// doesn't say (a GeoPackage's).
    public var file: String?
    /// Whether it can be edited (its feature set isn't MVT's).
    public var editable: Bool
    /// Where the click that found it landed (`setClickPoint`); nil when it
    /// was opened from its row.
    public var clickPoint: CotPoint?

    public init(feature: FeatureRow, title: String, html: String, remarks: String, featureSet: String,
                file: String?, editable: Bool, clickPoint: CotPoint? = nil) {
        self.feature = feature; self.title = title; self.html = html; self.remarks = remarks
        self.featureSet = featureSet; self.file = file; self.editable = editable; self.clickPoint = clickPoint
    }

    /// `visibilityNotSupported`: its store keeps no visibility per feature,
    /// so the menu's eye is off.
    public var visibilityNotSupported: Bool { feature.visible == nil }

    /// One per feature across the stores.
    public var key: String { (feature.geoPackage ?? "") + "#" + feature.uid }
}

/// One content source's list (FeatureDataStoreMapOverlay.ListItem), or one
/// GeoPackage's (GeoPackageMapOverlay's, the same class).
public struct FileOverlayList: Sendable, Equatable {
    /// The source's type, the feature sets' type it lists.
    public var type: String
    /// getName: the source's group name ("KML", "Shapefile", ...), or the
    /// GeoPackage's file name.
    public var title: String
    public var icon: String?
    public var rows: [FileOverlayRow]
    /// The GeoPackage the list is, nil for a content source's list.
    public var geoPackage: String?

    public init(type: String, title: String, icon: String?, rows: [FileOverlayRow], geoPackage: String? = nil) {
        self.type = type; self.title = title; self.icon = icon; self.rows = rows; self.geoPackage = geoPackage
    }
}
