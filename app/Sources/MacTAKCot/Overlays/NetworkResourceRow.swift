// NetworkResourceRow.swift — one row of the Overlay Manager's Network
// Resources (G4.1d), as ATAK 5.5's RemoteResourceListItem shows a remote
// resource: NetworkResources (MacTAKComms) builds them, OverlayTree lists
// them.

import Foundation

/// One Network Resources row (RemoteResourceListItem).
public struct NetworkResourceRow: Sendable, Equatable {
    public var name: String?
    public var url: String?
    public var type: String?
    public var valid: Bool
    /// Its file is on the disk: the green status, else red.
    public var downloaded: Bool
    /// Its file and its children's, for the eye.
    public var paths: [String]
    /// Whether any of those overlays is shown; nil when none is in the
    /// store (no eye).
    public var visible: Bool?
    public var children: [NetworkResourceRow]

    public init(name: String?, url: String?, type: String?, valid: Bool, downloaded: Bool, paths: [String],
                visible: Bool? = nil, children: [NetworkResourceRow]) {
        self.name = name; self.url = url; self.type = type; self.valid = valid
        self.downloaded = downloaded; self.paths = paths; self.visible = visible; self.children = children
    }

    /// getTitle: the name, "Network Resource" when invalid.
    public var title: String { valid ? (name ?? "") : "Network Resource" }

    /// getDescription: the type ("OTHER" for none), with the sub-links.
    public var description: String {
        let t = type ?? "OTHER"
        return children.isEmpty ? t : "\(t) (\(children.count) sub-links)"
    }

    /// getUID: the URL.
    public var uid: String { url ?? "" }
}
