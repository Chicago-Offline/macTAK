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
    var visibility: [(path: String, root: String?, visible: Bool)] = []
    /// The box each overlayRoots call asked about.
    var boxes: [(west: Double, south: Double, east: Double, north: Double)?] = []

    func addOverlay(path: String, hint: String) { added.append((path, hint)) }
    func importOverlay(path: String, hint: String, hide: Bool) { imported.append((path, hint, hide)) }
    func removeOverlay(path: String) { removed.append(path) }
    func setOverlayVisible(path: String, root: String?, visible: Bool) { visibility.append((path, root, visible)) }
    func overlays() -> [(path: String, type: String)]? { stored }

    func overlayRoots(box: (west: Double, south: Double, east: Double, north: Double)?) -> [String]? {
        boxes.append(box)
        return stored == nil ? nil : roots
    }

    func overlayResults() -> [(kind: String, path: String, ok: Bool)] {
        defer { results = [] }
        return results
    }

    /// One roots row: path, type, folder, shown, counts, bounds, in view.
    static func row(_ path: String, _ type: String, _ folder: String, shown: Bool = true, child: Int = 1,
                    descendant: Int = 1, bounds: String = "-122.446,37.795,-122.444,37.795",
                    inView: Bool = true) -> [String] {
        [path, type, folder, shown ? "1" : "0", "\(child)", "\(descendant)", bounds, inView ? "1" : "0"]
    }
}
