// FeatureInspector.swift — a feature's details and its menu's actions
// (G4.2c2), as ATAK 5.5 has them for a feature of the file overlays or a
// GeoPackage:
//
// - FeaturesDetailsDropdownReceiver's SHOW_DETAILS: the feature a click on
//   the map found (FeatureDataStoreDeepMapItemQuery), or a row opened in the
//   Overlay Manager, shown beside the map;
// - TOGGLE_VISIBILITY, the menu's eye: the feature hidden in its store
//   (off when its store keeps no visibility per feature, a GeoPackage's);
// - LABEL_TOGGLE, a line's or shape's menu: its label on the map, kept for
//   the session as 5.5 keeps it on the feature's cached map item.
//
// The menu's Range & Bearing from Here is the app's (RangeBearingLines).

import Combine
import Foundation
import MacTAKCot

@MainActor
public final class FeatureInspector: ObservableObject {
    /// The feature the details show; nil when closed.
    @Published public private(set) var inspected: FeatureDetails?
    /// The features whose labels are on (`labels_on`), by `FeatureDetails.key`.
    @Published public private(set) var labelsOn: Set<String> = []

    private let overlays: FileOverlays?
    private let settings: UserDefaults
    /// MapItemDetailsView's preference: the remarks as written, not as HTML.
    static let rawRemarksKey = "mapItemRawRemarks"

    public init(overlays: FileOverlays?, settings: UserDefaults) {
        self.overlays = overlays
        self.settings = settings
    }

    /// The Details tab's Raw box, kept as 5.5 keeps it.
    public var rawRemarks: Bool {
        get { settings.bool(forKey: Self.rawRemarksKey) }
        set {
            objectWillChange.send()
            settings.set(newValue, forKey: Self.rawRemarksKey)
        }
    }

    /// SHOW_DETAILS for a feature found on the map; nil closes.
    public func inspect(_ details: FeatureDetails?) { inspected = details }

    /// SHOW_DETAILS for a feature's row: its details as a click would find
    /// them (no click point).
    public func inspect(row: FeatureRow) { inspected = overlays?.details(of: row) }

    /// TOGGLE_VISIBILITY: hides the feature in its store; nothing when the
    /// store keeps no visibility per feature.
    public func hide(_ details: FeatureDetails) {
        guard !details.visibilityNotSupported else { return }
        overlays?.setVisible(feature: details.feature, false)
        if inspected?.key == details.key { inspected?.feature.visible = false }
    }

    /// Whether the feature's label is on (the menu's label button selected).
    public func labelShown(_ details: FeatureDetails) -> Bool { labelsOn.contains(details.key) }

    /// LABEL_TOGGLE: the feature's label on, or off again.
    public func toggleLabel(_ details: FeatureDetails) {
        let on = !labelsOn.contains(details.key)
        if on { labelsOn.insert(details.key) } else { labelsOn.remove(details.key) }
        overlays?.setLabelVisible(feature: details.feature, on)
    }
}
