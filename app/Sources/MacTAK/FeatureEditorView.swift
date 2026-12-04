// FeatureEditorView.swift — a feature's style editor (G4.2c3), ATAK 5.5's
// FeatureEditDetailsView (layout edit_feature_view) beside the map, where
// 5.5 shows its drop-down:
//
// - the title, then Image (the icon; its button opens the Iconset dialog),
//   Line Thickness (Thin to Thick) and Color: with its Opacity bar, each
//   shown when the features' styles have an icon, a stroke or a fill (the
//   colour always);
// - each move of a bar, and each colour or icon chosen, goes to every
//   feature at once (FeatureEditor, MacTAKComms);
// - the colour button opens 5.5's ColorPalette ("Select A Color"): a grid
//   colour is chosen as it is; the Opacity bar, and Custom's R, G and B,
//   change the preview, which is chosen by clicking it;
// - the Iconset dialog pages through Markers, Mission and Spot Map (the
//   page kept), and a click on an icon chooses it.
//
// The toasts 5.5 shows when the editor can't open (FeatureEditToast) show
// over the map.

import AppKit
import MacTAKComms
import MacTAKCot
import SwiftUI

struct FeatureEditorView: View {
    @ObservedObject var editor: FeatureEditor
    @ObservedObject var host: EngineHost
    @State private var palette: ColorPaletteState?
    @State private var choosingIcon = false
    /// The drawable chosen in the dialog, which the image button shows (5.5
    /// sets the drawable itself, a selector's default image too).
    @State private var chosen: String?

    /// @color/heading_yellow.
    private static let headingYellow = Color(.sRGB, red: 1, green: 0xCC / 255.0, blue: 0, opacity: 1)

    var body: some View {
        if let e = editor.editing {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(e.title).font(.headline).lineLimit(2)
                    Spacer()
                    Button("Done") { editor.close() }
                }
                if e.showsImage { image(e) }
                if e.showsThickness { thickness(e) }
                color(e)
                Spacer()
            }
            .padding(10)
            .onChange(of: e.id) { chosen = nil }
            .sheet(isPresented: $choosingIcon) {
                IconsetDialog(editor: editor, host: host) { name in
                    chosen = name
                    choosingIcon = false
                    editor.setIcon(FeatureEditor.iconUri(name))
                }
            }
        }
    }

    private func image(_ e: FeatureEditState) -> some View {
        HStack {
            Text("Image").foregroundStyle(Self.headingYellow)
            Button { choosingIcon = true } label: {
                Group {
                    if let chosen, let png = host.drawable(chosen), let img = NSImage(data: Data(png)) {
                        Image(nsImage: img).resizable().interpolation(.high)
                    } else if !e.iconUri.isEmpty, let img = IconCache.shared.image(e.iconUri, host: host) {
                        Image(nsImage: img).resizable().interpolation(.high)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 22, height: 22)
                .padding(4)
            }
        }
    }

    private func thickness(_ e: FeatureEditState) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Line Thickness").foregroundStyle(Self.headingYellow)
            HStack {
                Text("Thin").font(.caption)
                Spacer()
                Text("Thick").font(.caption)
            }
            Slider(value: Binding(get: { Double(e.thickness) },
                                  set: { editor.setThickness(Int($0.rounded())) }),
                   in: 0...100, step: 1)
        }
    }

    private func color(_ e: FeatureEditState) -> some View {
        HStack {
            Text("Color:").foregroundStyle(Self.headingYellow)
            Button { palette = ColorPaletteState(color: e.paletteColor) } label: {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(argb: e.buttonColor | 0xFF00_0000))
                    .frame(width: 28, height: 20)
            }
            .popover(isPresented: Binding(get: { palette != nil }, set: { if !$0 { palette = nil } })) {
                ColorPaletteView(state: Binding(get: { palette ?? ColorPaletteState(color: e.paletteColor) },
                                                set: { palette = $0 })) { chosen in
                    palette = nil
                    editor.setColor(chosen)
                }
            }
            if e.showsOpacity {
                Slider(value: Binding(get: { Double(e.opacity) },
                                      set: { editor.setOpacity(Int($0.rounded())) }),
                       in: 0...255, step: 1)
            }
        }
    }
}

/// 5.5's ColorPalette, as the style editor opens it (color_palette).
struct ColorPaletteView: View {
    @Binding var state: ColorPaletteState
    let choose: (UInt32) -> Void
    @State private var custom = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Select A Color").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 5), spacing: 6) {
                ForEach(ColorPaletteState.colors, id: \.self) { argb in
                    Button { choose(state.picked(argb)) } label: {
                        RoundedRectangle(cornerRadius: 3).fill(Color(argb: argb))
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary, lineWidth: 0.5))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Button { choose(state.previewColor) } label: {
                    RoundedRectangle(cornerRadius: 3).fill(Color(argb: state.previewColor))
                        .background(Checkerboard())
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary, lineWidth: 0.5))
                        .frame(width: 60, height: 28)
                }
                .buttonStyle(.plain)
                .help("Choose this colour")
                Button("Custom") { custom = true }
            }
            HStack {
                Text("Opacity")
                Slider(value: Binding(get: { Double(state.alpha) }, set: { state.setAlpha(Int($0.rounded())) }),
                       in: 0...255, step: 1)
            }
        }
        .padding(12)
        .frame(width: 220)
        .sheet(isPresented: $custom) {
            CustomColorDialog(initial: state.color) { color in
                custom = false
                if let color { state.custom(color) }
            }
        }
    }
}

/// 5.5's ColorPicker in the "Choose Custom Color" dialog: R, G and B (no A).
struct CustomColorDialog: View {
    let initial: UInt32
    let done: (UInt32?) -> Void
    @State private var r = 0.0
    @State private var g = 0.0
    @State private var b = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose Custom Color").font(.headline)
            channel("R", $r)
            channel("G", $g)
            channel("B", $b)
            RoundedRectangle(cornerRadius: 3).fill(Color(argb: 0xFF00_0000 | rgb)).frame(height: 24)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                // getColor: the alpha it opened with, hidden
                Button("OK") { done(initial & 0xFF00_0000 | rgb) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 280)
        .onAppear {
            r = Double(initial >> 16 & 0xFF); g = Double(initial >> 8 & 0xFF); b = Double(initial & 0xFF)
        }
    }

    private var rgb: UInt32 { UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b) }

    private func channel(_ name: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(name).frame(width: 14)
            Slider(value: value, in: 0...255, step: 1)
        }
    }
}

/// The Iconset dialog (edit_feature_point_dialog): a page per icon set, its
/// name chosen or stepped through, and its icons.
struct IconsetDialog: View {
    @ObservedObject var editor: FeatureEditor
    @ObservedObject var host: EngineHost
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let pages = FeatureEditor.iconPages
        let page = min(max(editor.iconPage, 0), pages.count - 1)
        VStack(spacing: 10) {
            Text("Iconset").font(.headline)
            HStack {
                Button { editor.turnIconPage(-1) } label: { Image(systemName: "chevron.left") }
                Picker("", selection: Binding(get: { page }, set: { editor.iconPage = $0 })) {
                    ForEach(pages.indices, id: \.self) { Text(pages[$0].name).tag($0) }
                }
                .labelsHidden()
                Button { editor.turnIconPage(1) } label: { Image(systemName: "chevron.right") }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 8), count: 5), spacing: 8) {
                ForEach(pages[page].icons, id: \.self) { name in
                    Button { choose(name) } label: {
                        Group {
                            if let png = host.drawable(name), let img = NSImage(data: Data(png)) {
                                Image(nsImage: img).resizable().interpolation(.high).scaledToFit()
                            } else {
                                Image(systemName: "questionmark.square.dashed")
                            }
                        }
                        .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}

/// The editor's toasts (Toast.LENGTH_LONG) over the map.
struct FeatureEditToast: View {
    @ObservedObject var editor: FeatureEditor
    @State private var shown: String?

    /// Toast.LENGTH_LONG.
    private static let seconds = 3.5

    var body: some View {
        Group {
            if let shown {
                Text(shown)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 48)
            }
        }
        .task(id: editor.toasts) {
            guard editor.toasts > 0 else { return }
            shown = editor.toast
            try? await Task.sleep(for: .seconds(Self.seconds))   // cancelled: a newer toast replaced it
            if !Task.isCancelled { shown = nil }
        }
    }
}

/// A checkerboard under a colour with alpha, as 5.5's preview has.
private struct Checkerboard: View {
    var body: some View {
        Canvas { ctx, size in
            let cell: CGFloat = 6
            for y in stride(from: 0, to: size.height, by: cell) {
                for x in stride(from: 0, to: size.width, by: cell) where Int(x / cell + y / cell) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(.gray.opacity(0.4)))
                }
            }
        }
    }
}
