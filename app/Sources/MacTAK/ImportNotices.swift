// ImportNotices.swift — 5.5's NotificationUtil for the import notices
// (G4.1c), as macOS notifications: "Starting Import", "Finished Import"
// (a click goes to the file, 5.5's ZOOM_TO_FILE_ACTION), "Failed Import",
// "Error processing file". A notice posted again under its id replaces
// the one shown, as 5.5's do. Android's notice colours have no place in
// a macOS notification.
//
// Notifications need the app bundle: run from `swift run` (no bundle) a
// notice goes to the log instead.

import AppKit
import MacTAKComms
import UserNotifications

@MainActor
final class ImportNotices: NSObject, ImportNotifier, UNUserNotificationCenterDelegate {
    /// Goes to a file's overlay (FileOverlays.goTo).
    var zoomTo: ((String) -> Void)?
    /// Opens the Overlay Manager at Network Resources (G4.1d).
    var openNetworkResources: (() -> Void)?
    private var asked = false
    private nonisolated static let zoomKey = "zoomTo", openKey = "openNetworkResources"

    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }

    override init() {
        super.init()
        center?.delegate = self
    }

    func postOpeningNetworkResources(id: String, title: String, message: String?, tone: NoticeTone) {
        post(id: id, title: title, message: message, userInfo: [Self.openKey: true])
    }

    func post(id: String, title: String, message: String?, tone: NoticeTone, zoomTo: String?) {
        post(id: id, title: title, message: message, userInfo: zoomTo.map { [Self.zoomKey: $0] } ?? [:])
    }

    private func post(id: String, title: String, message: String?, userInfo: [String: Any]) {
        guard let center else {
            NSLog("macTAK notice: \(title)\(message.map { ": " + $0 } ?? "")")
            return
        }
        if !asked {
            asked = true
            center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                if !granted { NSLog("macTAK: notices not allowed\(error.map { ": \($0)" } ?? "")") }
            }
        }
        let content = UNMutableNotificationContent()
        content.title = title
        if let message { content.body = message }
        content.userInfo = userInfo
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // shown while the app is in front, as 5.5's are
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let path = info[Self.zoomKey] as? String, open = info[Self.openKey] as? Bool ?? false
        Task { @MainActor [weak self] in
            if let path { self?.zoomTo?(path) }
            if open { self?.openNetworkResources?() }
        }
        completionHandler()
    }
}
