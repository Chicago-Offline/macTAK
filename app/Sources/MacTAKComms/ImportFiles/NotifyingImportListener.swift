// NotifyingImportListener.swift — ATAK 5.5's com.atakmap.android.
// importexport.NotifyingImportListener (G4.1c): when a resolver has sorted
// a file with SHOW_NOTIFICATIONS, "Finished Import: <the original's name>"
// is posted, and a tap on it zooms to the sorted file
// (ZOOM_TO_FILE_ACTION). ImportResolvers attaches it to every resolver.

import Foundation

public final class NotifyingImportListener: ImportListener, @unchecked Sendable {
    private weak var notifier: (any ImportNotifier)?

    @MainActor
    public init(notifier: any ImportNotifier) {
        self.notifier = notifier
    }

    public func onFileImported(src: URL, dst: URL, flags: Set<ImportResolver.SortFlag>) {
        guard flags.contains(.showNotifications) else { return }
        let id = "file-imported-" + UUID().uuidString
        Task { @MainActor [weak self] in
            self?.notifier?.post(id: id, title: "Finished Import: \(src.lastPathComponent)", message: nil,
                                 tone: .blue, zoomTo: dst.path)
        }
    }
}
