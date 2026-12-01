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

/// One root folder of one file in the store (a FeatureSetHierarchyListItem).
public struct FileOverlayRow: Sendable, Equatable {
    /// The file.
    public var path: String
    /// The root folder: the first folder of its feature sets' names.
    public var folder: String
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

    public init(path: String, folder: String, visible: Bool, childCount: Int, descendantCount: Int,
                bounds: GeoBounds?, store: FileOverlayStore = .overlays) {
        self.path = path; self.folder = folder; self.visible = visible
        self.childCount = childCount; self.descendantCount = descendantCount; self.bounds = bounds
        self.store = store
    }

    /// FeatureSetHierarchyListItem.getTitle: after the last '/' of the
    /// folder, the '/' kept (a root folder has none).
    public var title: String {
        guard let slash = folder.lastIndex(of: "/") else { return folder }
        return String(folder[slash...])
    }

    /// Unique in the tree: the file and its folder.
    public var uid: String { path + "#" + folder }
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
