// FakeOverlayEngine.swift — the engine's file overlays' store, as the tests
// see it: the calls made, and what the store says back.

import Foundation
@testable import MacTAKComms

@MainActor
final class FakeOverlayEngine: OverlayEngine {
    /// The store's files; nil until it opens.
    var stored: [(path: String, type: String)]?
    /// OverlayStore.roots' rows, eight fields each.
    var roots: [String] = []
    /// What overlayResults hands out next.
    var results: [(kind: String, path: String, ok: Bool)] = []
    var added: [(path: String, hint: String)] = []
    var imported: [(path: String, hint: String, hide: Bool)] = []
    var removed: [String] = []
    var visibility: [(path: String, trail: [String]?, visible: Bool)] = []
    /// overlayChildren's rows, by the folder's file and trail.
    var children: [String: [String]] = [:]
    /// The folders read, and where from.
    var read: [(trail: [String], from: (lat: Double, lon: Double)?)] = []
    /// findOverlayFeatures' rows, and what each search asked.
    var found: [String] = []
    var searches: [(type: String, terms: String)] = []
    var featureVisibility: [(fid: Int64, visible: Bool)] = []
    var deletedFeatures: [Int64] = []
    /// The box each overlayRoots call asked about.
    var boxes: [(west: Double, south: Double, east: Double, north: Double)?] = []

    func addOverlay(path: String, hint: String) { added.append((path, hint)) }
    func importOverlay(path: String, hint: String, hide: Bool) { imported.append((path, hint, hide)) }
    func removeOverlay(path: String) { removed.append(path) }
    func setOverlayVisible(path: String, trail: [String]?, visible: Bool) { visibility.append((path, trail, visible)) }
    func overlays() -> [(path: String, type: String)]? { stored }

    func overlayRoots(box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? {
        boxes.append(box)
        return stored == nil ? nil : roots
    }

    func overlayResults() -> [(kind: String, path: String, ok: Bool)] {
        defer { results = [] }
        return results
    }

    func overlayChildren(path: String, trail: [String], from: (lat: Double, lon: Double)?) -> [String]? {
        read.append((trail, from))
        return stored == nil ? nil : children[path + "#" + trail.joined(separator: "/")] ?? []
    }

    func findOverlayFeatures(type: String, terms: String,
                             box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? {
        searches.append((type, terms))
        return stored == nil ? nil : found
    }

    func setOverlayFeatureVisible(fid: Int64, visible: Bool) { featureVisibility.append((fid, visible)) }
    func deleteOverlayFeature(fid: Int64) { deletedFeatures.append(fid) }
    /// A feature's details by "GEOPACKAGE#fid" ("" for the file overlays' store).
    var details: [String: [String]] = [:]
    var detailsAsked: [(geoPackage: String?, fid: Int64)] = []
    var labels: [(geoPackage: String?, fid: Int64, visible: Bool)] = []
    func featureDetails(geoPackage: String?, fid: Int64) -> [String]? {
        detailsAsked.append((geoPackage, fid))
        return details[(geoPackage ?? "") + "#\(fid)"]
    }
    func setFeatureLabelVisible(geoPackage: String?, fid: Int64, visible: Bool) {
        labels.append((geoPackage, fid, visible))
    }

    /// The style editors opened (their specs), what featureEditOpen answers
    /// (id and state; empty: can't open), the changes and the closes.
    var editsOpened: [[String]] = []
    var editOpenAnswer: [String] = []
    var editChanges: [(id: Int, what: String, value: String)] = []
    /// What featureEditChange answers (the state after); nil echoes the open state.
    var editChangeAnswer: [String]?
    var editsClosed: [Int] = []
    func featureEditOpen(spec: [String]) -> [String] {
        editsOpened.append(spec)
        return editOpenAnswer
    }
    func featureEditChange(id: Int, what: String, value: String) -> [String] {
        editChanges.append((id, what, value))
        return editChangeAnswer ?? Array(editOpenAnswer.dropFirst())
    }
    func featureEditClose(id: Int) { editsClosed.append(id) }

    /// EngineBridge.featureAt's answer for a feature row, its details after it.
    static func details(_ row: [String], geoPackage: String? = nil, title: String = "Pier",
                        html: String = "<b>pier</b>", remarks: String = "pier", set: String = "described",
                        file: String = "/o/a.kmz", editable: Bool = true) -> [String] {
        [geoPackage == nil ? "overlays" : "geopackage", geoPackage ?? ""] + row
            + [title, html, remarks, set, file, editable ? "1" : "0"]
    }

    /// One children row for a folder: "folder", name, uid, shown, counts.
    static func folder(_ name: String, uid: String = "1", shown: Bool = true, child: Int = 1,
                       descendant: Int = 1) -> [String] {
        ["folder", name, uid, shown ? "1" : "0", "\(child)", "\(descendant)"] + Array(repeating: "", count: 7)
    }

    /// One children or search row for a feature.
    static func feature(_ name: String, fid: Int64, shown: String = "1", icon: String = "", color: Int32 = -1,
                        point: Bool = true, bounds: (Double, Double, Double, Double) = (-122.445, 37.795, -122.445, 37.795),
                        altitude: String = "NaN", deletable: Bool = true) -> [String] {
        ["feature", name, "\(fid)", shown, icon, "\(color)", point ? "1" : "0", "\(bounds.0)", "\(bounds.1)",
         "\(bounds.2)", "\(bounds.3)", altitude, deletable ? "1" : "0"]
    }
    /// One roots row: path, type, folder, shown, counts, bounds, in view.
    static func row(_ path: String, _ type: String, _ folder: String, shown: Bool = true, child: Int = 1,
                    descendant: Int = 1, bounds: String = "-122.446,37.795,-122.444,37.795",
                    inView: Bool = true) -> [String] {
        [path, type, folder, shown ? "1" : "0", "\(child)", "\(descendant)", bounds, inView ? "1" : "0"]
    }
}
