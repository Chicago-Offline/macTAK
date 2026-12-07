// DataPackageRow.swift — the Data Packages list's rows as the Overlay
// Manager's tree takes them (G4.5c2): a package (5.5's
// MissionPackageHierarchyListItem) and its contents, a map item
// (MissionPackageMapItemHierarchyListItem) or a file
// (MissionPackageFileHierarchyListItem). MacTAKComms' DataPackages builds
// them from the packages it lists; OverlayTree shows them.

import Foundation

/// A package of the Data Packages list.
public struct DataPackageList: Sendable, Equatable {
    /// The manifest's uid, the row's uid.
    public var uid: String
    /// The manifest's name.
    public var title: String
    /// Who sent or saved it.
    public var userName: String
    /// Whether it differs from what was last saved (the modified icon).
    public var modified: Bool
    /// The package file.
    public var path: String
    /// getTotalSize: its files where they are now, and its map items' estimates.
    public var totalSize: Int64
    public var entries: [DataPackageEntry]

    public init(uid: String, title: String, userName: String, modified: Bool, path: String, totalSize: Int64,
                entries: [DataPackageEntry]) {
        self.uid = uid; self.title = title; self.userName = userName; self.modified = modified
        self.path = path; self.totalSize = totalSize; self.entries = entries
    }
}

/// A package's content as its list shows it.
public struct DataPackageEntry: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// A map item, by its uid.
        case mapItem(uid: String)
        /// A file where it is (or would be) on this device; `attachedTo` is
        /// the uid of the map item it is attached to.
        case file(path: String, attachedTo: String?)
    }

    public var kind: Kind
    /// The content's zip entry: it names the content in its package.
    public var manifestUid: String
    /// The row's title.
    public var title: String
    /// A map item that is on the map: what the Overlay Manager lists for it.
    public var item: OverlayItem?
    /// A map item that isn't: where its CoT in the package puts it.
    public var point: CotPoint?
    /// A map item that isn't: its icon from its CoT; a file: its content
    /// type's icon.
    public var icon: String?
    public var iconColor: UInt32?
    /// A file: its size when it is here; nil when it is missing.
    public var fileSize: Int64?
    /// A file's content handler: whether it is shown; nil when no handler
    /// has it (or none has a visibility).
    public var visible: Bool?
    /// A file attached to a map item that is on the map: that item (the
    /// row's MapItemUser, which the filters test).
    public var attachedItem: OverlayItem?

    public init(kind: Kind, manifestUid: String, title: String) {
        self.kind = kind; self.manifestUid = manifestUid; self.title = title
    }

    /// A map item whose item isn't on the map, or a file that isn't here:
    /// "Not Found", and its extract button.
    public var isMissing: Bool {
        switch kind {
        case .mapItem: item == nil
        case .file: fileSize == nil
        }
    }

    public var isFile: Bool { if case .file = kind { true } else { false } }
}
