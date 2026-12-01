// ImportManager.swift — ATAK 5.5's Import Manager (G4.1c,
// importfiles/ui/ImportManagerView), reached from File › Import… as 5.5's
// Import tool is from its tool menu:
//
// - "Select Import Type": Local File, KML Link, HTTP URL and Choose App….
//   5.5 offers Gallery between Local SD and KML Link (G4.7b, with the JPEG
//   resolver). KML Link and HTTP URL open the add dialog for a KML network
//   link or a remote file (AddEditResource, G4.1d);
// - Local File is 5.5's Local SD (ImportManagerFileBrowser), renamed for a
//   Mac, where there is no SD card (owner, 2026-11-30): "Select Files to
//   Import", files and folders, several at once, those with 5.5's import
//   extensions shown (ImportFilesTask.getSupportedExtensions), starting
//   where the last import was (getStartDirectory: "defaultDirectory",
//   else "lastDirectory");
// - "Suggested Import Strategy": Copy, Move or Use In Place, asked every
//   time. 5.5 builds a "remember this choice" box but never shows it
//   (`//d.setCustomView(cb)`), so nothing ever remembers the choice;
// - Choose App… (ACTION_GET_CONTENT, "file/*", several allowed) is
//   Android's other file pickers; on a Mac, the open panel, any file. Its
//   result is onReceive's: no strategy prompt, so the file is moved, and
//   no zoom (FlagValidateExt, FlagPromptOverwrite,
//   FlagPromptOnMultipleMatch, FlagShowNotificationsDuringImport). 5.5
//   reads only the result's one URI (getData), which Android leaves empty
//   when several files are picked, so a pick of several imports nothing;
// - each Local File file is an ImportFileTask with the strategy and FlagValidateExt,
//   FlagPromptOverwrite, FlagPromptOnMultipleMatch,
//   FlagShowNotificationsDuringImport and FlagZoomToFile. Its prompts are
//   5.5's: "Select Desired Import Method for <name>" (one button per
//   resolver) and "Overwrite Existing Import?" ("Overwrite: <name>?", OK or
//   Cancel). A failure shows "Import Cancelled" with its reason, one line
//   per failure while the alert is up.

import AppKit
import MacTAKComms
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ImportManager: ObservableObject {
    /// "Import Cancelled"'s lines (showAlertUnknown), while it is up.
    @Published var cancelled: [String] = []

    private let resolvers: ImportResolvers?
    private let settings: UserDefaults
    /// The add dialog for KML Link and HTTP URL (G4.1d).
    weak var resourcesUI: NetworkResourcesUI?

    /// ImportFilesTask's static extension list, less the video and imagery
    /// suffixes 5.5 adds from its video and imagery types (G4.7).
    static let supportedExtensions = [
        "dpk", "zip", "kml", "kmz", "lpt", "drw", "xml", "txt", "pref", "cot", "sqlite", "shp", "gml", "gpx",
        "geojson", "mvt", "jpg", "jpeg", "png", "csv", "inf", "infz", "apk",
    ]

    init(resolvers: ImportResolvers?, settings: UserDefaults) {
        self.resolvers = resolvers
        self.settings = settings
    }

    /// showDialog: "Select Import Type".
    func showDialog() {
        let alert = NSAlert()
        alert.messageText = "Select Import Type"
        for title in ["Local File", "KML Link", "HTTP URL", "Choose App…", "Cancel"] { alert.addButton(withTitle: title) }
        switch alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue {
        case 0: importLocalFile()
        case 1: resourcesUI?.editResource(nil, kind: .kml, forceUpdate: false)
        case 2: resourcesUI?.editResource(nil, kind: .other, forceUpdate: false)
        case 3: chooseApp()
        default: break
        }
    }

    /// Choose App…: any file, then onReceive's import of the one picked.
    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        guard panel.urls.count == 1, let file = panel.urls.first else {
            NSLog("ImportManager: Skipping result, no data")
            return
        }
        run([file], flags: [.validateExt, .promptOverwrite, .promptOnMultipleMatch, .showNotificationsDuringImport])
    }

    /// importLocalFile: the file browser, then the strategy.
    private func importLocalFile() {
        let panel = NSOpenPanel()
        panel.title = "Select Files to Import"
        panel.message = "Select Files to Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Self.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.directoryURL = startDirectory
        guard panel.runModal() == .OK else { return }
        // 5.5 toasts "No Files Were Selected to Import!" on an empty OK; the
        // open panel has no empty OK
        let files = panel.urls
        guard !files.isEmpty else { return }
        if let dir = panel.directoryURL { settings.set(dir.path, forKey: "lastDirectory") }
        promptImportAction(files)
    }

    /// ATAKUtilities.getStartDirectory.
    private var startDirectory: URL {
        if let d = settings.string(forKey: "defaultDirectory"), !d.isEmpty, FileManager.default.fileExists(atPath: d) {
            return URL(fileURLWithPath: d)
        }
        return URL(fileURLWithPath: settings.string(forKey: "lastDirectory") ?? NSHomeDirectory())
    }

    /// promptImportAction: Copy, Move or Use In Place, for every file.
    private func promptImportAction(_ files: [URL]) {
        let alert = NSAlert()
        alert.messageText = "Suggested Import Strategy"
        alert.informativeText = "Choose how to handle the selected file(s): copy/move to the ATAK directory, "
            + "or use in place. Some options may not be available for certain file types."
        for title in ["Copy", "Move", "Use In Place", "Cancel"] { alert.addButton(withTitle: title) }
        let strategy: ImportFileTask.Flags
        switch alert.runModal() {
        case .alertFirstButtonReturn: strategy = .copyFile
        case .alertSecondButtonReturn: strategy = []    // move: no flag (5.5's comment in ImportFileTask)
        case .alertThirdButtonReturn: strategy = .importInPlace
        default: return
        }
        importAction(files, strategy: strategy)
    }

    /// importAction: one ImportFileTask per file.
    private func importAction(_ files: [URL], strategy: ImportFileTask.Flags) {
        run(files, flags: strategy.union([.validateExt, .promptOverwrite, .promptOnMultipleMatch,
                                          .showNotificationsDuringImport, .zoomToFile]))
    }

    /// An ImportFileTask with `flags` for each file, with 5.5's prompts.
    private func run(_ files: [URL], flags: ImportFileTask.Flags) {
        guard let resolvers else { return }
        let task = ImportFileTask(
            resolvers: resolvers,
            flags: flags,
            choose: { file, candidates in
                await MainActor.run { Self.chooseResolver(file, candidates.map(\.displayableName)) }
            },
            confirmOverwrite: { destination in
                await MainActor.run { Self.confirmOverwrite(destination) }
            })
        for file in files {
            NSLog("ImportManager: Importing file: \(file.path)")
            Task.detached(priority: .userInitiated) {
                let result = await task.run(file.path)
                await MainActor.run { [weak self] in self?.finished(result) }
            }
        }
    }

    /// onPostExecute: a failure's reason, under "Import Cancelled".
    private func finished(_ result: ImportFileTask.Result) {
        guard !result.isSuccess else { return }
        let error = result.error ?? ""
        cancelled.append(error.isEmpty ? "Failed to import file, error unknown" : error)
    }

    /// promptForUserOrder's dialog: the resolver's index, or nil to cancel.
    private static func chooseResolver(_ file: URL, _ names: [String]) -> Int? {
        let alert = NSAlert()
        alert.messageText = "Select Desired Import Method for \(file.lastPathComponent)"
        for name in names { alert.addButton(withTitle: name) }
        alert.addButton(withTitle: "Cancel")
        let pick = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return pick < names.count ? pick : nil
    }

    /// promptForOverwrite.
    private static func confirmOverwrite(_ destination: URL) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Overwrite Existing Import?"
        alert.informativeText = "Overwrite: \(destination.lastPathComponent)?"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// showAlertUnknown's "Import Cancelled", over the map window.
struct ImportCancelledAlert: ViewModifier {
    @ObservedObject var manager: ImportManager

    func body(content: Content) -> some View {
        content.alert("Import Cancelled", isPresented: Binding(get: { !manager.cancelled.isEmpty },
                                                               set: { if !$0 { manager.cancelled = [] } })) {
            Button("OK") { manager.cancelled = [] }
        } message: {
            Text(manager.cancelled.joined(separator: "\n"))
        }
    }
}
