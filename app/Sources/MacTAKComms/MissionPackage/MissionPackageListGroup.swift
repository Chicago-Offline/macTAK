// MissionPackageListGroup.swift — ATAK 5.5's com.atakmap.android.
// missionpackage.ui MissionPackageListGroup, MissionPackageListItem and its
// map item and file kinds, MissionPackageManifestAdapter, and
// MissionPackageUtils.getUiPackages (G4.5c): a data package as the Data
// Packages list holds it, its manifest beside the baseline it was loaded or
// last saved as, and its items.
//
// As 5.5:
// - a package is modified when its manifest differs from the baseline
//   (version, path, last saved path, configuration, contents); saving it
//   rebases it;
// - a map item is added as <uid>/<uid>.cot, named after the item's
//   display name, and one already there is replaced (the baseline then
//   goes, so the package counts as modified even if nothing else changed);
// - a file is added as <md5 of its path>/<its name>, with its local path,
//   the uid it is attached to, and what the app's content handler says of
//   it (title, content type, visibility); the package itself, or a file
//   already in it, isn't added;
// - getUiPackages lists the file store's saved packages that are still
//   on disk, from the manifest each was extracted or saved with, under
//   who saved or sent it.
// Not as 5.5: 5.5 adds the package remarks' hashtags to each item; macTAK
// has no hashtags yet.

import CryptoKit
import Foundation

/// What a package's list shows for a map item (MissionPackageListMapItem's
/// type and name).
public struct MapItemDescription: Sendable, Equatable {
    public var type: String
    public var title: String

    public init(type: String, title: String) {
        self.type = type
        self.title = title
    }
}

/// What the app's content handler for a file says of it
/// (URIContentHandler: getTitle, FileContentHandler.getContentType, and
/// Visibility.isVisible when it has the action).
public struct FileContentInfo: Sendable, Equatable {
    public var title: String
    public var contentType: String?
    public var visible: Bool?

    public init(title: String, contentType: String? = nil, visible: Bool? = nil) {
        self.title = title
        self.contentType = contentType
        self.visible = visible
    }
}

/// MissionPackageListItem: MissionPackageListMapItem or
/// MissionPackageListFileItem.
public enum MissionPackageListItem: Sendable, Equatable {
    /// A map item: its type ("unknown" when it isn't on the map) and name
    /// (its uid then).
    case mapItem(type: String, title: String, content: MissionPackageContent)
    /// A file: its name and extension (FileSystemUtils.getExtension, upper
    /// case, without the dot).
    case file(name: String, fileExtension: String, content: MissionPackageContent)

    public var content: MissionPackageContent {
        switch self {
        case .mapItem(_, _, let c), .file(_, _, let c): c
        }
    }
}

public struct MissionPackageListGroup: Sendable, Equatable {
    public private(set) var manifest: MissionPackageManifest
    public private(set) var baseline: MissionPackageManifest
    public private(set) var items: [MissionPackageListItem]
    public var userName: String?

    public init(manifest: MissionPackageManifest, items: [MissionPackageListItem], userName: String?) {
        self.manifest = manifest
        baseline = manifest
        self.items = items
        self.userName = userName
    }

    public var isValid: Bool { manifest.isValid }
    public var isModified: Bool { manifest != baseline }

    /// The manifest edited in place (MissionPackageEditDialog's name and
    /// remarks, a save's last saved path).
    public mutating func update(_ change: (inout MissionPackageManifest) -> Void) { change(&manifest) }

    /// removeItem (removeFile, removeMapItem).
    @discardableResult
    public mutating func removeItem(_ item: MissionPackageListItem) -> Bool {
        guard manifest.removeContent(item.content), let i = items.firstIndex(of: item) else { return false }
        items.remove(at: i)
        return true
    }

    /// addFile(file, uid): the file attached to `uid`, if any.
    @discardableResult
    public mutating func addFile(_ file: URL, uid: String?, env: MissionPackageEnvironment) -> Bool {
        guard let content = MissionPackageManifestAdapter.fileContent(file, uid: uid, env: env) else { return false }
        return addFile(content, file: file)
    }

    /// addFile(content, file).
    @discardableResult
    public mutating func addFile(_ content: MissionPackageContent, file: URL) -> Bool {
        let item = MissionPackageManifestAdapter.fileItem(content, file: file)
        if file.standardizedFileURL.path == URL(fileURLWithPath: manifest.path).standardizedFileURL.path {
            return false                    // the package itself
        }
        if manifest.files.contains(content) { return true }
        let added = manifest.addContent(content)
        if !content.ignore { items.append(item) }
        return added
    }

    /// addMapItems.
    public mutating func addMapItems(_ uids: [String], env: MissionPackageEnvironment) {
        var invalidate = false
        for uid in uids {
            guard let item = MissionPackageManifestAdapter.mapItem(uid, env: env) else { continue }
            if let i = items.firstIndex(where: {
                if case .mapItem = $0 { return $0.content.parameters[MissionPackageContent.parameterUID] == uid }
                return false
            }), manifest.removeContent(items[i].content) {
                invalidate = true
                items.remove(at: i)
            }
            if !item.content.ignore { items.append(item) }
            manifest.addContent(item.content)
        }
        if invalidate { self.invalidate() }
    }

    /// rebase: the manifest as it is now is the baseline (once saved).
    public mutating func rebase() { baseline = manifest }

    /// invalidate: a baseline no manifest equals, so it counts as modified.
    /// As 5.5, which passes the package's path where a directory goes.
    public mutating func invalidate() {
        baseline = MissionPackageManifest(name: manifest.name, uid: manifest.uid ?? "", dir: manifest.path)
    }

    /// isSaved: the file store has it.
    public func isSaved(in files: FileInfoStore) -> Bool {
        files.fileInfo(for: URL(fileURLWithPath: manifest.path)) != nil
    }
}

public enum MissionPackageManifestAdapter {
    /// UIDContentToUI(UIDToContent(uid)); nil for an empty uid.
    static func mapItem(_ uid: String, env: MissionPackageEnvironment) -> MissionPackageListItem? {
        MissionPackageContent.mapItem(uid).flatMap { mapItem($0, env: env) }
    }

    /// UIDContentToUI: the content named after its item, or "unknown" and
    /// its uid when the item isn't on the map; nil without a uid.
    static func mapItem(_ content: MissionPackageContent, env: MissionPackageEnvironment) -> MissionPackageListItem? {
        guard content.isValid, let uid = content.parameters[MissionPackageContent.parameterUID] else { return nil }
        guard let found = env.describeMapItem?(uid) else {
            return .mapItem(type: "unknown", title: uid, content: content)
        }
        var named = content
        named.parameters.set(MissionPackageContent.parameterName, found.title)
        return .mapItem(type: found.type, title: found.title, content: named)
    }

    /// FileToContent: nil unless `file` is a file.
    public static func fileContent(_ file: URL, uid: String?, env: MissionPackageEnvironment) -> MissionPackageContent? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }
        let path = file.standardizedFileURL.path
        var content = MissionPackageContent(md5(path) + "/" + file.lastPathComponent)
        content.parameters.set(MissionPackageContent.parameterLocalPath, path)
        if let uid, !uid.isEmpty { content.parameters.set(MissionPackageContent.parameterUID, uid) }
        if let handled = env.fileContent?(file) {
            content.parameters.set(MissionPackageContent.parameterName, handled.title)
            if let type = handled.contentType, !type.isEmpty {
                content.parameters.set(MissionPackageContent.parameterContentType, type)
            }
            if let visible = handled.visible {
                content.parameters.set(MissionPackageContent.parameterVisible, String(visible))
            }
        }
        return content
    }

    /// FileContentToUI.
    static func fileItem(_ content: MissionPackageContent, file: URL) -> MissionPackageListItem {
        .file(name: file.lastPathComponent, fileExtension: file.pathExtension.uppercased(), content: content)
    }

    /// adapt: the package's map items and files not ignored, as its list
    /// shows them; nil for an invalid manifest. A map item's name is set on
    /// the manifest's own content too: 5.5's list item holds that content,
    /// so the two stay equal and the item can be removed from it (G4.5c2).
    public static func adapt(_ manifest: MissionPackageManifest, userName: String?,
                             env: MissionPackageEnvironment) -> MissionPackageListGroup? {
        guard manifest.isValid else { return nil }
        var manifest = manifest
        var items: [MissionPackageListItem] = []
        for content in manifest.mapItems {
            guard let item = mapItem(content, env: env) else { continue }
            if let i = manifest.contents.firstIndex(of: content) { manifest.contents[i] = item.content }
            items.append(item)
        }
        for content in manifest.files {
            guard let path = content.parameters[MissionPackageContent.parameterLocalPath] else { continue }
            // 5.5 sanitizes the path, which keeps one under its storage
            // roots; the stored paths here are absolute, so taken as they are
            items.append(fileItem(content, file: URL(fileURLWithPath: path)))
        }
        return MissionPackageListGroup(manifest: manifest, items: items, userName: userName)
    }

    /// MissionPackageUtils.getUiPackages: the saved packages still on disk.
    public static func uiPackages(env: MissionPackageEnvironment) -> [MissionPackageListGroup] {
        env.files.allFiles().compactMap { info in
            let file = URL(fileURLWithPath: info.destinationPath).appendingPathComponent(info.fileName)
            guard FileManager.default.fileExists(atPath: file.path),
                  let xml = info.fileMetadata,
                  let manifest = MissionPackageManifest.fromXml(xml, path: file.path), manifest.isValid
            else { return nil }
            return adapt(manifest, userName: info.userName, env: env)
        }
    }

    /// HashingUtils.md5sum: lower-case hex.
    static func md5(_ s: String) -> String {
        Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
