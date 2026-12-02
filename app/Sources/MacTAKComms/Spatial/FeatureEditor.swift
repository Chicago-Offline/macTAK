// FeatureEditor.swift — a feature's style editor (G4.2c3), as ATAK 5.5's
// FeatureEditDropdownReceiver opens its FeatureEditDetailsView on the file
// overlays' store:
//
// - for one feature (`show(title, fid)`): the details' edit button
//   (FeaturesDetailsDropdownReceiver.editStyle, on the file overlays' store
//   whatever store the feature is in, as 5.5's XXX says) and a feature
//   row's edit button;
// - for a folder row's feature sets (`show(title, fsids)`): its edit
//   button, refused with a toast above 500 features;
// - for Multi-Select's Edit Features (FeatureEditListUserSelect): the
//   checked lists, rows and features, titled "Edit Features".
//
// It doesn't open when the store can't say what it edits, with 5.5's toast
// ("Unable to edit this feature", "... feature set"). Open, it shows the
// controls its features' styles have (Image for an icon, Line Thickness for
// a stroke, Opacity for a fill; the colour always), and each change goes to
// every feature at once, on the engine's update thread
// (mactak.render.FeatureEdits). The engine draws the result; the Overlay
// Manager rebuilds when the store says it changed.
//
// 5.5's ColorPalette, as the editor opens it (alpha shown, no stroke/fill
// choice), is ColorPaletteState; its icon pages are `iconPages`.

import Combine
import Foundation
import MacTAKCot

/// What the style editor edits.
public enum FeatureEditTarget: Sendable, Equatable {
    /// A feature of the file overlays' store, by id (setItem).
    case feature(Int64)
    /// A folder row's edit button: its own feature set, or the ones below
    /// it when it has none (setItems).
    case row(FileOverlayRow)
    /// A folder row checked in Multi-Select (getFeatureQueryParams).
    case folder(FileOverlayRow)
    /// A content source's list checked in Multi-Select: its type.
    case type(String)

    /// The engine's spec items (OverlayStore.editRequests).
    var spec: [String] {
        switch self {
        case .feature(let fid): return ["feature", String(fid)]
        case .row(let r): return ["row", r.path, String(r.trail.count)] + r.trail
        case .folder(let r): return ["folder", r.path, String(r.trail.count)] + r.trail
        case .type(let t): return ["type", t]
        }
    }
}

/// An open editor, as FeatureEditDetailsView shows it.
public struct FeatureEditState: Sendable, Equatable {
    public var id: Int
    public var title: String
    /// The controls the features' styles have: an icon, a stroke, a fill.
    public var showsImage, showsThickness, showsOpacity: Bool
    /// The colour button's colour (ARGB; drawn opaque).
    public var buttonColor: UInt32
    /// The image button's icon ("" for none).
    public var iconUri: String
    /// The thickness bar, 0-100 (width 1 + bar / 10), and the opacity bar, 0-255.
    public var thickness: Int
    public var opacity: Int
    /// The colour the palette opens on (_getColor).
    public var paletteColor: UInt32

    /// FeatureEdits.Session.state's fields, after the id.
    static func parse(_ f: [String], id: Int, title: String) -> FeatureEditState? {
        guard f.count >= 6, let flags = Int(f[0]), let button = UInt32(f[1]), let thick = Int(f[3]),
              let opacity = Int(f[4]), let palette = UInt32(f[5]) else { return nil }
        return FeatureEditState(id: id, title: title, showsImage: flags & 1 != 0, showsThickness: flags & 2 != 0,
                                showsOpacity: flags & 4 != 0, buttonColor: button, iconUri: f[2],
                                thickness: thick, opacity: opacity, paletteColor: palette)
    }
}

@MainActor
public final class FeatureEditor: ObservableObject {
    /// The editor showing; nil when none is.
    @Published public private(set) var editing: FeatureEditState?
    /// The last toast, and a count so the same words show again.
    @Published public private(set) var toast: String?
    @Published public private(set) var toasts = 0

    private let overlays: FileOverlays?
    private let settings: UserDefaults

    /// FeatureSetHierarchyListItem's limit for its edit button.
    public static let bulkLimit = 500
    static let bulkLimitMessage = "Bulk editing of more than 500 features is not supported."
    static let unableFeature = "Unable to edit this feature"
    static let unableFeatureSet = "Unable to edit this feature set"
    /// FeatureEditListUserSelect.getTitle.
    public static let editFeaturesTitle = "Edit Features"
    /// The icon dialog's page, kept as 5.5 keeps it.
    static let iconsetPageKey = "feature.editor.iconset.page"

    public init(overlays: FileOverlays?, settings: UserDefaults) {
        self.overlays = overlays
        self.settings = settings
    }

    /// The details' and a feature row's edit button: one feature.
    public func edit(feature fid: Int64, title: String) {
        open([.feature(fid)], title: title, unable: Self.unableFeature)
    }

    /// A folder row's edit button; refused above `bulkLimit` features.
    public func edit(row: FileOverlayRow, title: String) {
        if row.descendantCount > Self.bulkLimit {
            show(toast: Self.bulkLimitMessage)
            return
        }
        open([.row(row)], title: title, unable: Self.unableFeatureSet)
    }

    /// Multi-Select's Edit Features: nothing opens with nothing to edit.
    public func edit(selection: [FeatureEditTarget]) {
        guard !selection.isEmpty else { return }
        open(selection, title: Self.editFeaturesTitle, unable: Self.unableFeatureSet)
    }

    private func open(_ targets: [FeatureEditTarget], title: String, unable: String) {
        let answer = overlays?.editOpen(targets.flatMap(\.spec)) ?? []
        guard let id = answer.first.flatMap(Int.init),
              let state = FeatureEditState.parse(Array(answer.dropFirst()), id: id, title: title) else {
            show(toast: unable)
            return
        }
        close()
        editing = state
    }

    /// The thickness bar moved (0-100).
    public func setThickness(_ value: Int) { change("thickness", String(value)) }

    /// The opacity bar moved (0-255).
    public func setOpacity(_ value: Int) { change("opacity", String(value)) }

    /// The palette chose a colour (ARGB).
    public func setColor(_ argb: UInt32) { change("color", String(argb)) }

    /// The icon dialog chose an icon.
    public func setIcon(_ uri: String) { change("icon", uri) }

    private func change(_ what: String, _ value: String) {
        guard let e = editing, let overlays else { return }
        guard let state = FeatureEditState.parse(overlays.editChange(e.id, what: what, value: value),
                                                 id: e.id, title: e.title) else { return }
        editing = state
    }

    /// The editor closed; its changes still going finish.
    public func close() {
        guard let e = editing else { return }
        overlays?.editClose(e.id)
        editing = nil
    }

    private func show(toast: String) {
        self.toast = toast
        toasts += 1
    }

    // MARK: - the Overlay Manager's rows

    /// Whether Edit Features takes a row (FeatureEditListUserSelect.accept):
    /// File Overlays, and what has the FeatureEdit action, a source list, a
    /// folder row and a feature of the file overlays' store, which edits
    /// styles (a GeoPackage's store doesn't).
    public static func accepts(_ node: OverlayTree.Node) -> Bool {
        node.uid == OverlayTree.fileOverlaysID || node.fileSource != nil || node.file?.store == .overlays
            || node.feature?.store == .overlays
    }

    /// What Edit Features edits of the rows `checked` (by node id): the
    /// highest checked rows, not the rows below them (5.5 keeps the highest
    /// checked path); File Overlays checked is its source lists, as checking
    /// all of its list does.
    public static func targets(in rows: [OverlayTree.Node], checked: Set<String>) -> [FeatureEditTarget] {
        var out: [FeatureEditTarget] = []
        func walk(_ nodes: [OverlayTree.Node]) {
            for n in nodes {
                if checked.contains(n.id), accepts(n) {
                    if n.uid == OverlayTree.fileOverlaysID {
                        out += (n.children ?? []).compactMap { c in c.fileSource.map { .type($0) } }
                    } else if let t = target(n) {
                        out.append(t)
                    }
                } else {
                    walk(n.children ?? [])
                }
            }
        }
        walk(rows)
        return out
    }

    private static func target(_ n: OverlayTree.Node) -> FeatureEditTarget? {
        if let type = n.fileSource { return .type(type) }
        if let row = n.file { return .folder(row) }
        if let f = n.feature { return .feature(f.fid) }
        return nil
    }

    /// Whether a row has the edit button: a feature's, or a folder's whose
    /// list isn't MVT's, where the store edits styles.
    public static func hasEditButton(_ node: OverlayTree.Node) -> Bool {
        if let row = node.file {
            return row.store == .overlays && node.contentType != nil
                && node.contentType != SpatialDbContentSource.mvt.type
        }
        return node.feature?.store == .overlays
    }

    // MARK: - the icon dialog

    /// One page of the icon dialog.
    public struct IconPage: Sendable, Equatable {
        public var name: String
        /// The drawables, by name.
        public var icons: [String]
    }

    /// FeatureEditDetailsView's resource pages, in order. A user icon
    /// set's groups follow them in 5.5; macTAK has none until G4.6.
    public static let iconPages: [IconPage] = [
        IconPage(name: "Markers", icons: ["unknown", "neutral", "hostile", "friendly"]),
        IconPage(name: "Mission", icons: ["green_flag", "sensor", "ic_menu_binos"]),
        IconPage(name: "Spot Map", icons: ["white", "yellow", "orange", "brown", "red", "magenta", "blue",
                                           "cyan", "green", "grey", "black"].map { "enter_location_spot_" + $0 }),
    ]

    /// The page the dialog opens on.
    public var iconPage: Int {
        get { settings.integer(forKey: Self.iconsetPageKey) }
        set {
            objectWillChange.send()
            settings.set(newValue, forKey: Self.iconsetPageKey)
        }
    }

    /// navViewPager: the page `offset` from the current one, wrapping.
    public func turnIconPage(_ offset: Int) {
        let count = Self.iconPages.count
        var page = iconPage + offset
        if page < 0 { page = count - 1 } else if page >= count { page = 0 }
        iconPage = page
    }

    /// ResourceIconAdapter's click: the drawable's resource URI.
    public static func iconUri(_ drawable: String) -> String { OverlayTree.drawable(drawable) }
}

/// 5.5's ColorPalette as the style editor opens it: the colour grid, the
/// alpha bar (shown), the custom colour and the preview, stroke and fill
/// "both" (setColor gives them one colour), with no stroke/fill choice.
public struct ColorPaletteState: Sendable, Equatable {
    public private(set) var stroke: UInt32
    public private(set) var fill: UInt32
    /// The alpha bar, 0-255.
    public private(set) var alpha: Int

    /// ColorPalette.colorArray.
    public static let colors = PointColors.palette

    /// setColor: both colours, and the alpha bar at the fill's alpha.
    public init(color: UInt32) {
        stroke = color
        fill = color
        alpha = Int(color >> 24)
    }

    /// A grid colour: the listener gets it as it is (opaque).
    public func picked(_ color: UInt32) -> UInt32 { color }

    /// The alpha bar moved: both colours take it.
    public mutating func setAlpha(_ value: Int) {
        alpha = max(0, min(255, value))
        select(stroke)
    }

    /// The custom colour dialog's OK: its colour, at the alpha bar's alpha.
    public mutating func custom(_ color: UInt32) { select(color) }

    /// The preview's click: the listener gets the fill colour.
    public var previewColor: UInt32 { fill }

    /// getColor: what the custom dialog opens on.
    public var color: UInt32 { stroke }

    /// selectColor without the listener, setting both.
    private mutating func select(_ color: UInt32) {
        let rgb = color & 0x00FF_FFFF
        fill = rgb | UInt32(alpha) << 24
        stroke = rgb | UInt32(alpha) << 24
    }
}
