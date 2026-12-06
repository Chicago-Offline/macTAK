// MissionPackageBuilder.swift — ATAK 5.5's com.atakmap.android.
// missionpackage.file MissionPackageBuilder, file.task CompressionTask and
// MissionPackageFileIO.save (G4.5c): a data package written from its
// manifest.
//
// As 5.5:
// - the zip is written beside the package as <path>.new.tmp, then
//   replaces it; an existing package is first copied to <path>.orig.tmp,
//   to copy from it the CoT of an item no longer on the map
//   (<uid>/<uid>.cot);
// - MANIFEST/manifest.xml comes first, as sent (toXml(false): no local
//   paths), with the comment "Created by ATAK. Mission Package version 2";
// - then each content in the manifest's order, ignored ones too: a map
//   item as its CoT now (CotEventFactory.createCotEvent) under its zip
//   entry, a file from its local path; a content that can't be written
//   is skipped with a warning (a missing file, the package itself, an item
//   gone), and an entry name already written isn't written again;
// - a build that fails leaves the package as it was;
// - saving (CompressMissionPackage) puts the package in the file store
//   before building it, so the data package watcher leaves it alone, then
//   records who saved it (this callsign), its name, size, time, sha256
//   and its manifest with local paths (toXml(true));
// - a rename's old file is deleted first (MissionPackageFileIO.save).
// Not as 5.5: 5.5 copies a zip file to a tmp directory on the same root
// before adding it (an Android storage quirk); here it is read where it is.

import Foundation
import UniformTypeIdentifiers

public struct MissionPackageBuilder {
    public let manifest: MissionPackageManifest
    /// createCotEvent(deepFindItem(uid)): nil when the item isn't on the map.
    let exportCot: (String) -> String?
    /// What couldn't go in.
    public private(set) var warnings: [String] = []
    private var entries: Set<String> = []
    private var existing: ZipArchive?

    public init(manifest: MissionPackageManifest, exportCot: @escaping (String) -> String?) {
        self.manifest = manifest
        self.exportCot = exportCot
    }

    /// build: the package's path once written, nil when it couldn't be.
    public mutating func build() -> String? {
        entries = []
        let path = manifest.path
        let file = URL(fileURLWithPath: path)
        let origTmp = URL(fileURLWithPath: path + ".orig.tmp")
        let newTmp = URL(fileURLWithPath: path + ".new.tmp")
        defer {
            existing = nil
            try? FileManager.default.removeItem(at: newTmp)
            try? FileManager.default.removeItem(at: origTmp)
        }
        do {
            if FileManager.default.fileExists(atPath: path) {
                try? FileManager.default.removeItem(at: origTmp)
                try FileManager.default.copyItem(at: file, to: origTmp)
                existing = ImportResolver.zipArchive(origTmp)
                if existing == nil { NSLog("MissionPackageBuilder: Failed to open temp copy for reading: \(origTmp.path)") }
            }
            let zip = try ZipFileWriter(writingTo: newTmp)
            do {
                try Self.addManifest(zip, manifest)
                for content in manifest.contents { addContent(content, to: zip) }
                try zip.finish()
            } catch {
                zip.abandon()
                throw error
            }
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: newTmp, to: file)
        } catch {
            NSLog("MissionPackageBuilder: failed to create zip file: \(error)")
            return nil
        }
        for warning in warnings { NSLog("MissionPackageBuilder: \(warning)") }
        return path
    }

    /// AddManifest: the manifest as sent, and the zip's comment.
    static func addManifest(_ zip: ZipFileWriter, _ manifest: MissionPackageManifest) throws {
        let xml = manifest.toXml(local: false)
        guard !xml.isEmpty else { throw ZipError("Failed to serialize manifest") }
        zip.comment = "Created by ATAK. Mission Package version \(manifest.version)"
        try zip.add(MissionPackageManifest.manifestXML, Data(xml.utf8))
    }

    private mutating func addContent(_ content: MissionPackageContent, to zip: ZipFileWriter) {
        guard content.isValid else {
            warnings.append("Skipping, Zip Error for Content: \(content.manifestUid)")
            return
        }
        if content.isCoT { addCoTContent(content, to: zip) } else { addFileContent(content, to: zip) }
    }

    private mutating func addFileContent(_ content: MissionPackageContent, to zip: ZipFileWriter) {
        var isDirectory: ObjCBool = false
        guard let path = content.parameters[MissionPackageContent.parameterLocalPath],
              FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            warnings.append("Skipping, file path does not exist: \(content.manifestUid)")
            return
        }
        if URL(fileURLWithPath: path).standardizedFileURL.path == URL(fileURLWithPath: manifest.path).standardizedFileURL.path {
            warnings.append("Skipping, cannot add Mission Package to itself: \(content.manifestUid)")
            return
        }
        guard entries.insert(content.manifestUid).inserted else { return }
        do {
            try zip.add(content.manifestUid, contentsOf: URL(fileURLWithPath: path))
        } catch {
            warnings.append("Skipping, Zip Error for File: \(content.manifestUid)")
        }
    }

    private mutating func addCoTContent(_ content: MissionPackageContent, to zip: ZipFileWriter) {
        guard let uid = content.parameters[MissionPackageContent.parameterUID] else {
            if content.parameters.has(MissionPackageContent.parameterLocalPath) {
                addFileContent(content, to: zip)
            } else {
                warnings.append("Skipping missing UID: \(content.manifestUid)")
            }
            return
        }
        guard let xml = exportCot(uid) else {
            // gone from the map: as it was in the package being replaced
            let name = uid + "/" + uid + ".cot"
            if let existing, let entry = existing.entry(named: name) {
                do {
                    try zip.add(name, existing.contents(of: entry, limit: MissionPackageExtractorFactory.entryLimit))
                } catch {
                    warnings.append("Failed to copy entry: \(uid)")
                }
                return
            }
            warnings.append("Failed to find MapItem: \(uid)")
            return
        }
        guard !xml.isEmpty else {
            warnings.append("Failed to serialize CoT Event: \(uid)")
            return
        }
        guard entries.insert(content.manifestUid).inserted else { return }
        do {
            try zip.add(content.manifestUid, Data(xml.utf8))
        } catch {
            warnings.append("Skipping, Zip Error for CoT Entry: \(uid)")
        }
    }
}

/// CompressionTask, as MissionPackageFileIO.save runs it (persisted).
public struct CompressionTask {
    public let manifest: MissionPackageManifest

    /// CompressMissionPackage: in the store first, built, then the store
    /// updated. The package's path once written, nil when it couldn't be.
    static func compress(_ manifest: MissionPackageManifest, env: MissionPackageEnvironment,
                         callsign: String) -> String? {
        let localXml = manifest.toXml(local: true)
        let file = URL(fileURLWithPath: manifest.path)
        if env.files.fileInfo(for: file) == nil {
            env.files.insertOrReplace(FileInfo(file: file, userName: "", userLabel: nil,
                                               contentType: UTType(filenameExtension: file.pathExtension.lowercased())?
                                                   .preferredMIMEType,
                                               fileMetadata: localXml))
        }
        var builder = MissionPackageBuilder(manifest: manifest) { env.exportCot?($0) }
        let built = builder.build()
        if FileManager.default.fileExists(atPath: file.path), var info = env.files.fileInfo(for: file) {
            info.userName = callsign
            info.userLabel = manifest.name
            info.fileMetadata = localXml
            info.readFile()
            env.files.insertOrReplace(info)
            NSLog("CompressionTask: Package exported: \(manifest.path)")
        }
        return built
    }
}

extension MissionPackageFileIO {
    /// save(contents, callback): a rename's old file deleted, then the
    /// package built and stored, off the caller's thread. "Failed to create
    /// Package: <path>" is toasted when no file came of it;
    /// `completion` gets whether it was built. Returns the manifest with
    /// its last saved path now its path (5.5 sets it on the caller's).
    @discardableResult
    public func save(_ manifest: MissionPackageManifest,
                     completion: (@Sendable (Bool) -> Void)? = nil) -> MissionPackageManifest {
        if let last = manifest.lastSavedPath, last != manifest.path,
           FileManager.default.fileExists(atPath: last) {
            NSLog("MissionPackageFileIO: Deleting previous Package: \(last)")
            try? FileManager.default.removeItem(atPath: last)
        }
        let env = self.env, callsign = self.callsign, toast = self.toast
        DispatchQueue.global(qos: .userInitiated).async {
            let built = CompressionTask.compress(manifest, env: env, callsign: callsign()) != nil
            if !FileManager.default.fileExists(atPath: manifest.path) {
                NSLog("CompressionTask: Failed to create Package: \(manifest.path)")
                toast?("Failed to create Package: \(manifest.path)")
            }
            completion?(built)
        }
        var saved = manifest
        saved.lastSavedPath = manifest.path
        return saved
    }
}
