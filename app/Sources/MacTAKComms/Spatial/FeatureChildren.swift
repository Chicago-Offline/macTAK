// FeatureChildren.swift — a File Overlays row's children as the engine
// gives them (G4.2c), for both stores (the file overlays' and a
// GeoPackage's): FeatureSetRoots.addChildren and addFound's rows, 13 fields
// each.
//
// - a folder: "folder", its name, its uid (getUID), shown "1"/"0", its
//   child count, its descendant count, then empty fields;
// - a feature: "feature", its name, its id, shown "1"/"0" (or "" when the
//   store keeps no visibility per feature), its icon URI ("" for none), its
//   colour (ARGB, a signed int), "1" for a point, its envelope minX, minY,
//   maxX, maxY, a point's altitude HAE ("NaN" for none), and "1" when the
//   store deletes features.
//
// A row is read only while it is open (5.5 reads its children only once
// its list is pushed), and an open folder below it is read too.

import Foundation
import MacTAKCot

enum FeatureChildren {
    static let fields = 13

    /// `row` with its children read when `open` names it (by uid), and its
    /// open folders' too; `read` asks the store for a folder's rows.
    @MainActor
    static func open(_ row: FileOverlayRow, open: Set<String>, from: CotPoint?,
                     read: (FileOverlayRow, CotPoint?) -> [String]) -> FileOverlayRow {
        guard open.contains(row.uid) else { return row }
        var row = row
        row.children = parse(read(row, from), in: row).map { child in
            guard case .folder(let folder) = child else { return child }
            return .folder(Self.open(folder, open: open, from: from, read: read))
        }
        return row
    }

    /// A folder's rows: its folders (rows below `parent`), then its features.
    static func parse(_ flat: [String], in parent: FileOverlayRow) -> [FileOverlayChild] {
        rows(flat).compactMap { f in
            switch f[0] {
            case "folder":
                return .folder(parent.child(f[1], visible: f[3] == "1", childCount: Int(f[4]) ?? 0,
                                            descendantCount: Int(f[5]) ?? 0))
            case "feature":
                return feature(f, store: parent.store, geoPackage: parent.store == .geoPackage ? parent.path : nil)
                    .map { .feature($0) }
            default:
                return nil
            }
        }
    }

    /// A search's rows: features only.
    static func features(_ flat: [String], store: FileOverlayStore, geoPackage: String?) -> [FeatureRow] {
        rows(flat).compactMap { $0[0] == "feature" ? feature($0, store: store, geoPackage: geoPackage) : nil }
    }

    /// The fields of a feature's details after its row (FeatureMetadata).
    static let detailFields = 6

    /// A feature's details as the engine gives them (G4.2c2,
    /// `EngineBridge.featureAt`, `featureDetails`): "geopackage" and its
    /// file's path, or "overlays" and "", then the feature's row, then its
    /// title, HTML, remarks, feature set, source file ("" for none) and
    /// "1" when editable. Nil when short or not a feature.
    static func details(_ flat: [String], clickPoint: CotPoint? = nil) -> FeatureDetails? {
        guard flat.count >= 2 + fields + detailFields, flat[2] == "feature" else { return nil }
        let geoPackage = flat[0] == "geopackage" ? flat[1] : nil
        let row = ArraySlice(Array(flat[2..<2 + fields]))
        guard let feature = feature(row, store: geoPackage == nil ? .overlays : .geoPackage,
                                    geoPackage: geoPackage) else { return nil }
        let m = 2 + fields
        return FeatureDetails(feature: feature, title: flat[m], html: flat[m + 1], remarks: flat[m + 2],
                              featureSet: flat[m + 3], file: flat[m + 4].isEmpty ? nil : flat[m + 4],
                              editable: flat[m + 5] == "1", clickPoint: clickPoint)
    }

    private static func rows(_ flat: [String]) -> [ArraySlice<String>] {
        stride(from: 0, to: flat.count - flat.count % fields, by: fields).map { flat[$0..<$0 + fields] }
            .map { ArraySlice(Array($0)) }
    }

    private static func feature(_ f: ArraySlice<String>, store: FileOverlayStore, geoPackage: String?) -> FeatureRow? {
        guard let fid = Int64(f[2]), let minX = Double(f[7]), let minY = Double(f[8]), let maxX = Double(f[9]),
              let maxY = Double(f[10]) else { return nil }
        let altitude = Double(f[11]).flatMap { $0.isNaN ? nil : $0 }
        return FeatureRow(fid: fid, name: f[1], icon: f[4].isEmpty ? nil : f[4],
                          color: UInt32(bitPattern: Int32(f[5]) ?? -1), isPoint: f[6] == "1",
                          bounds: GeoBounds(south: minY, west: minX, north: maxY, east: maxX), altitude: altitude,
                          visible: f[3].isEmpty ? nil : f[3] == "1", deletable: f[12] == "1", store: store,
                          geoPackage: geoPackage)
    }
}
