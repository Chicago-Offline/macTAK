// FeatureInspectorView.swift — a feature's details and menu (G4.2c2), the
// Mac's stand-in for ATAK 5.5's feature radial and its
// FeaturesDetailsDropdownReceiver, as G3.9c's are for a point:
//
// - a right-click on a feature of the file overlays or a GeoPackage opens
//   its menu (menus/feature_menu.xml, feature_point_menu.xml): Details,
//   Range & Bearing from Here (the pairing line), Hide (the eye, off when
//   the store keeps no visibility per feature) and, for a line or a shape,
//   Labels;
// - a click on one, or on its row in the Overlay Manager, opens its details
//   beside the map: a Metadata tab (the feature's HTML in a web view with
//   JavaScript off, a KMZ's own files under it) and a Details tab
//   (MapItemDetailsView: name, location, remarks with Raw).
//
// What the actions change is FeatureInspector's (MacTAKComms), which the
// tests drive.

import AppKit
import MacTAKComms
import MacTAKCot
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// The feature menu's actions.
@MainActor
final class FeatureActions: ObservableObject {
    let inspector: FeatureInspector
    let rangeBearing: RangeBearingLines

    init(inspector: FeatureInspector, rangeBearing: RangeBearingLines) {
        self.inspector = inspector
        self.rangeBearing = rangeBearing
    }

    /// showdetails_feature: SHOW_DETAILS.
    func details(_ d: FeatureDetails) { inspector.inspect(d) }

    /// pairingline: the Range & Bearing tool from the feature. 5.5 starts
    /// it at a point's marker, or at a shape's click point (none: the tool
    /// asks for the start).
    func rangeBearing(from d: FeatureDetails) {
        if d.feature.isPoint {
            rangeBearing.beginTool(at: d.feature.center)
        } else if let p = d.clickPoint {
            rangeBearing.beginTool(at: p)
        } else {
            rangeBearing.beginTool()
        }
    }

    /// The feature's right-click menu.
    func menu(for d: FeatureDetails) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ActionItem("Details") { [weak self] in self?.details(d) })
        menu.addItem(ActionItem("Range & Bearing from Here") { [weak self] in self?.rangeBearing(from: d) })
        let hide = ActionItem("Hide") { [weak self] in self?.inspector.hide(d) }
        hide.isEnabled = !d.visibilityNotSupported
        menu.addItem(hide)
        if !d.feature.isPoint {
            let labels = ActionItem("Labels") { [weak self] in self?.inspector.toggleLabel(d) }
            labels.state = inspector.labelShown(d) ? .on : .off
            menu.addItem(labels)
        }
        return menu
    }
}

struct FeatureInspectorView: View {
    @ObservedObject var inspector: FeatureInspector
    @ObservedObject var host: EngineHost
    @EnvironmentObject private var units: UnitPreferences
    @State private var tab = Tab.metadata

    enum Tab: Hashable { case metadata, details }

    var body: some View {
        if let d = inspector.inspected {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text("Metadata").tag(Tab.metadata)
                    Text("Details").tag(Tab.details)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(8)
                switch tab {
                case .metadata:
                    FeatureMetadataView(html: d.html.isEmpty ? "No Metadata" : d.html, file: d.file, host: host)
                case .details:
                    details(d)
                }
            }
        } else {
            Text("No feature selected").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func details(_ d: FeatureDetails) -> some View {
        Form {
            LabeledContent("Name", value: d.title)
            LabeledContent("Location") {
                VStack(alignment: .trailing) {
                    Text(units.position(d.feature.center))
                    Text(units.altitude(d.feature.center))
                }
                .textSelection(.enabled)
            }
            Section {
                if inspector.rawRemarks {
                    Text(d.remarks).textSelection(.enabled)
                } else {
                    Text(Self.rendered(d.remarks)).textSelection(.enabled)
                }
            } header: {
                HStack {
                    Text("Remarks")
                    Spacer()
                    Toggle("Raw", isOn: $inspector.rawRemarks).toggleStyle(.checkbox)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Html.fromHtml(sanitize(remarks)): the remarks as HTML, a <style>
    /// block taken out.
    static func rendered(_ remarks: String) -> AttributedString {
        let clean = sanitize(remarks)
        guard let data = clean.data(using: .utf8),
              let ns = try? NSAttributedString(data: data, options: [
                  .documentType: NSAttributedString.DocumentType.html,
                  .characterEncoding: String.Encoding.utf8.rawValue,
              ], documentAttributes: nil) else { return AttributedString(clean) }
        return AttributedString(ns.string)
    }

    /// MapItemDetailsView.sanitize: the first <style>…</style> removed.
    static func sanitize(_ s: String) -> String {
        guard let start = s.range(of: "<style>"), let end = s.range(of: "</style>") else { return s }
        guard start.lowerBound <= end.lowerBound else { return s }
        return String(s[..<start.lowerBound]) + String(s[end.upperBound...])
    }
}

/// The Metadata tab's web view: 5.5's WebView with JavaScript off, its
/// base `file:///android_asset/`, whose requests it answers from the
/// feature's file as a zip (a KMZ's own images); here a scheme of our own.
struct FeatureMetadataView: NSViewRepresentable {
    static let scheme = "mactak-asset"
    let html: String
    let file: String?
    let host: EngineHost

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.setURLSchemeHandler(context.coordinator, forURLScheme: Self.scheme)
        return WKWebView(frame: .zero, configuration: config)
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.file = file
        context.coordinator.host = host
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        view.loadHTMLString(html, baseURL: URL(string: Self.scheme + ":///"))
    }

    func makeCoordinator() -> Assets { Assets() }

    /// shouldInterceptRequest: a request under the base is the entry of
    /// the feature's file by that path; nothing when it isn't a zip.
    @MainActor
    final class Assets: NSObject, WKURLSchemeHandler {
        var file: String?
        var host: EngineHost?
        var loaded: String?

        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            guard let url = task.request.url, let file, let host,
                  let bytes = host.zipEntry("zip://" + file + "!/" + url.path.drop { $0 == "/" }) else {
                task.didFailWithError(URLError(.fileDoesNotExist))
                return
            }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "text/html"
            task.didReceive(URLResponse(url: url, mimeType: type, expectedContentLength: bytes.count,
                                        textEncodingName: "utf-8"))
            task.didReceive(Data(bytes))
            task.didFinish()
        }

        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { }
    }
}
