// G4.2c3: a feature's style editor (FeatureEditor) as 5.5's
// FeatureEditDropdownReceiver opens it: what it asks the engine's store
// for, the toasts when it can't, the 500-feature limit on a row's button,
// each change going to the open editor, Multi-Select's Edit Features over
// the Overlay Manager's rows, 5.5's ColorPalette and the icon dialog's
// pages. The store's side, and the map, are dev/g4/test/feature-edit.sh's.

import MacTAKCot
@testable import MacTAKComms
import XCTest

@MainActor
final class FeatureEditorTests: XCTestCase {
    private var engine: FakeOverlayEngine!
    private var files: FileOverlays!
    private var settings: UserDefaults!
    private var suite: String!
    private var editor: FeatureEditor!
    private var dir: URL!

    /// An open editor's answer: id 1, then a stroke (flags 2), red, no
    /// icon, thickness 70, opacity 255, palette red.
    private let opened = ["1", "2", String(UInt32(0xFFFF_0000)), "", "70", "255", String(UInt32(0xFFFF_0000))]

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("feature-edit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("overlays"), withIntermediateDirectories: true)
        engine = FakeOverlayEngine()
        engine.stored = []
        files = FileOverlays(atakDir: dir, importers: ImporterManager())
        files.scanWhenReady(engine)
        suite = "feature-edit-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)
        editor = FeatureEditor(overlays: files, settings: settings)
    }

    override func tearDown() async throws {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    private func row(_ folder: String = "Roads", descendant: Int = 3) -> FileOverlayRow {
        FileOverlayRow(path: "/o/a.kml", folder: folder, visible: true, childCount: 1, descendantCount: descendant,
                       bounds: nil)
    }

    // MARK: - opening

    func testAFeatureOpensOnItsIdWithItsStylesControls() throws {
        engine.editOpenAnswer = opened
        editor.edit(feature: 7, title: "Pier")
        XCTAssertEqual(engine.editsOpened, [["feature", "7"]])
        let e = try XCTUnwrap(editor.editing)
        XCTAssertEqual(e.id, 1)
        XCTAssertEqual(e.title, "Pier")
        XCTAssertFalse(e.showsImage)
        XCTAssertTrue(e.showsThickness, "a stroke: Line Thickness")
        XCTAssertFalse(e.showsOpacity)
        XCTAssertEqual(e.buttonColor, 0xFFFF_0000)
        XCTAssertEqual(e.thickness, 70)
        XCTAssertEqual(e.opacity, 255)
        XCTAssertEqual(e.paletteColor, 0xFFFF_0000)
        XCTAssertNil(editor.toast)
    }

    func testARowsButtonOpensOnItsFolder() throws {
        engine.editOpenAnswer = opened
        let inner = row("Trails").child("Mud", visible: true, childCount: 1, descendantCount: 1)
        editor.edit(row: inner, title: inner.title)
        XCTAssertEqual(engine.editsOpened, [["row", "/o/a.kml", "2", "Trails", "Mud"]])
        XCTAssertEqual(editor.editing?.title, "Mud")
    }

    func testARowOverFiveHundredFeaturesIsRefusedWithAToast() {
        engine.editOpenAnswer = opened
        editor.edit(row: row(descendant: 501), title: "Roads")
        XCTAssertTrue(engine.editsOpened.isEmpty, "not asked")
        XCTAssertNil(editor.editing)
        XCTAssertEqual(editor.toast, "Bulk editing of more than 500 features is not supported.")
        editor.edit(row: row(descendant: 500), title: "Roads")
        XCTAssertNotNil(editor.editing, "500 is allowed")
    }

    func testWhatCantOpenToasts() {
        engine.editOpenAnswer = []
        editor.edit(feature: 7, title: "Pier")
        XCTAssertNil(editor.editing)
        XCTAssertEqual(editor.toast, "Unable to edit this feature")
        let before = editor.toasts
        editor.edit(row: row(), title: "Roads")
        XCTAssertEqual(editor.toast, "Unable to edit this feature set")
        editor.edit(selection: [.type("kml")])
        XCTAssertEqual(editor.toast, "Unable to edit this feature set")
        XCTAssertEqual(editor.toasts, before + 2, "each toast shows, the same words again too")
    }

    func testEditFeaturesSendsEachCheckedRowAndIsTitled() {
        engine.editOpenAnswer = opened
        editor.edit(selection: [.type("kml"), .folder(row()), .feature(3)])
        XCTAssertEqual(engine.editsOpened, [["type", "kml", "folder", "/o/a.kml", "1", "Roads", "feature", "3"]])
        XCTAssertEqual(editor.editing?.title, "Edit Features")
    }

    func testEditFeaturesWithNothingCheckedOpensNothing() {
        editor.edit(selection: [])
        XCTAssertTrue(engine.editsOpened.isEmpty)
        XCTAssertNil(editor.toast)
    }

    // MARK: - changing

    func testEachChangeGoesToTheOpenEditorAndShowsItsState() throws {
        engine.editOpenAnswer = opened
        editor.edit(feature: 7, title: "Pier")
        engine.editChangeAnswer = ["2", String(UInt32(0xFF00_FFFF)), "", "100", "255", String(UInt32(0xFF00_FFFF))]
        editor.setThickness(100)
        editor.setOpacity(128)
        editor.setColor(0xFF00_FFFF)
        editor.setIcon(FeatureEditor.iconUri("hostile"))
        XCTAssertEqual(engine.editChanges.map(\.id), [1, 1, 1, 1])
        XCTAssertEqual(engine.editChanges.map(\.what), ["thickness", "opacity", "color", "icon"])
        XCTAssertEqual(engine.editChanges.map(\.value),
                       ["100", "128", "4278255615", "android.resource://com.atakmap.app.civ/hostile"])
        let e = try XCTUnwrap(editor.editing)
        XCTAssertEqual(e.thickness, 100)
        XCTAssertEqual(e.buttonColor, 0xFF00_FFFF)
        XCTAssertEqual(e.title, "Pier", "the title stays")
    }

    func testNothingChangesWithNoEditorOpen() {
        editor.setThickness(10)
        XCTAssertTrue(engine.editChanges.isEmpty)
    }

    func testOpeningAnotherClosesTheFirstAndCloseClosesInTheEngine() {
        engine.editOpenAnswer = opened
        editor.edit(feature: 7, title: "Pier")
        engine.editOpenAnswer = ["2"] + opened.dropFirst()
        editor.edit(feature: 8, title: "Notice")
        XCTAssertEqual(engine.editsClosed, [1])
        XCTAssertEqual(editor.editing?.id, 2)
        editor.close()
        XCTAssertEqual(engine.editsClosed, [1, 2])
        XCTAssertNil(editor.editing)
    }

    // MARK: - the Overlay Manager's rows

    /// File Overlays with a KML list (a file whose root is open onto a
    /// folder and a feature) and a GeoPackage list (one row), a KML row's
    /// list type MVT's too.
    private func tree() -> [OverlayTree.Node] {
        var root = row("Roads", descendant: 2)
        let inner = root.child("Mud", visible: true, childCount: 0, descendantCount: 0)
        let road = FeatureRow(fid: 3, name: "Red road", icon: nil, color: 0xFFFF_0000, isPoint: false,
                              bounds: GeoBounds(south: 0, west: 0, north: 1, east: 1), visible: true, deletable: true)
        root.children = [.folder(inner), .feature(road)]
        let gpkg = FileOverlayRow(path: "/o/z.gpkg", folder: "zones", visible: true, childCount: 1, descendantCount: 1,
                                  bounds: nil, store: .geoPackage)
        let mvt = FileOverlayRow(path: "/o/t.mbtiles", folder: "tiles", visible: true, childCount: 1,
                                 descendantCount: 1, bounds: nil)
        return OverlayTree.build([], files: [
            FileOverlayList(type: "kml", title: "KML", icon: nil, rows: [root]),
            FileOverlayList(type: SpatialDbContentSource.mvt.type, title: "MVT", icon: nil, rows: [mvt]),
        ], geoPackages: [FileOverlayList(type: "gpkg", title: "z.gpkg", icon: nil, rows: [gpkg], geoPackage: "/o/z.gpkg")])
    }

    private func node(_ titles: [String], in nodes: [OverlayTree.Node]) -> OverlayTree.Node? {
        guard let first = titles.first, let n = nodes.first(where: { $0.title == first }) else { return nil }
        return titles.count == 1 ? n : node(Array(titles.dropFirst()), in: n.children ?? [])
    }

    private func ids(_ n: OverlayTree.Node) -> Set<String> {
        Set([n.id]).union((n.children ?? []).flatMap(ids))
    }

    func testEditFeaturesTakesFileOverlaysAndTheFileStoresRowsNotAGeoPackages() throws {
        let top = tree()
        for path in [["File Overlays"], ["File Overlays", "KML"], ["File Overlays", "KML", "Roads"],
                     ["File Overlays", "KML", "Roads", "Mud"], ["File Overlays", "KML", "Roads", "Red road"]] {
            XCTAssertTrue(FeatureEditor.accepts(try XCTUnwrap(node(path, in: top))), "\(path)")
        }
        for path in [["File Overlays", "Geopackage"], ["File Overlays", "Geopackage", "z.gpkg"],
                     ["File Overlays", "Geopackage", "z.gpkg", "zones"]] {
            XCTAssertFalse(FeatureEditor.accepts(try XCTUnwrap(node(path, in: top))), "\(path)")
        }
    }

    func testEditFeaturesEditsTheHighestCheckedRows() throws {
        let top = tree()
        let parent = try XCTUnwrap(node(["File Overlays"], in: top))
        XCTAssertEqual(FeatureEditor.targets(in: top, checked: ids(parent)), [.type("kml"), .type("MVT")],
                       "File Overlays checked: its source lists, not the Geopackage parent")
        let roads = try XCTUnwrap(node(["File Overlays", "KML", "Roads"], in: top))
        XCTAssertEqual(FeatureEditor.targets(in: top, checked: ids(roads)), [.folder(try XCTUnwrap(roads.file))],
                       "a row checked whole: the row, not its folder and feature too")
        let mud = try XCTUnwrap(node(["File Overlays", "KML", "Roads", "Mud"], in: top))
        let red = try XCTUnwrap(node(["File Overlays", "KML", "Roads", "Red road"], in: top))
        XCTAssertEqual(FeatureEditor.targets(in: top, checked: [mud.id, red.id]),
                       [.folder(try XCTUnwrap(mud.file)), .feature(3)],
                       "rows checked one by one stay so, the row above them isn't checked")
        let gpkg = try XCTUnwrap(node(["File Overlays", "Geopackage", "z.gpkg", "zones"], in: top))
        XCTAssertEqual(FeatureEditor.targets(in: top, checked: [gpkg.id]), [], "a GeoPackage's row edits nothing")
    }

    func testTheEditButtonIsOnTheFileStoresRowsAndFeaturesNotMVTsOrAGeoPackages() throws {
        let top = tree()
        XCTAssertTrue(FeatureEditor.hasEditButton(try XCTUnwrap(node(["File Overlays", "KML", "Roads"], in: top))))
        XCTAssertTrue(FeatureEditor.hasEditButton(try XCTUnwrap(node(["File Overlays", "KML", "Roads", "Mud"], in: top))),
                      "a folder below keeps its list's type")
        XCTAssertTrue(FeatureEditor.hasEditButton(
            try XCTUnwrap(node(["File Overlays", "KML", "Roads", "Red road"], in: top))))
        XCTAssertFalse(FeatureEditor.hasEditButton(try XCTUnwrap(node(["File Overlays", "MVT", "tiles"], in: top))))
        XCTAssertFalse(FeatureEditor.hasEditButton(
            try XCTUnwrap(node(["File Overlays", "Geopackage", "z.gpkg", "zones"], in: top))))
        XCTAssertFalse(FeatureEditor.hasEditButton(try XCTUnwrap(node(["File Overlays", "KML"], in: top))),
                       "a source list has none (Edit Features only)")
    }

    // MARK: - the palette and the icon dialog

    func testThePaletteOpensWithBothColoursAndTheAlphaBarAtTheColoursAlpha() {
        let p = ColorPaletteState(color: 0x80FF_FFFF)
        XCTAssertEqual(p.stroke, 0x80FF_FFFF)
        XCTAssertEqual(p.fill, 0x80FF_FFFF)
        XCTAssertEqual(p.alpha, 0x80)
        XCTAssertEqual(p.color, 0x80FF_FFFF, "the custom dialog opens on it")
        XCTAssertEqual(ColorPaletteState.colors.count, 15)
    }

    func testAGridColourIsChosenAsItIsTheAlphaBarAside() {
        var p = ColorPaletteState(color: 0xFFFF_FFFF)
        p.setAlpha(0x40)
        XCTAssertEqual(p.picked(0xFF00_FF00), 0xFF00_FF00, "the listener gets the grid's colour, opaque")
    }

    func testTheAlphaBarAndCustomColourChangeThePreviewWhichIsChosenByClickingIt() {
        var p = ColorPaletteState(color: 0xFFFF_0000)
        p.setAlpha(0x40)
        XCTAssertEqual(p.previewColor, 0x40FF_0000)
        XCTAssertEqual(p.stroke, 0x40FF_0000, "the stroke takes the alpha too")
        p.custom(0xFF00_00FF)
        XCTAssertEqual(p.previewColor, 0x4000_00FF, "a custom colour at the alpha bar's alpha")
        XCTAssertEqual(p.color, 0x4000_00FF)
    }

    func testTheIconDialogsPagesAndThePageKept() {
        XCTAssertEqual(FeatureEditor.iconPages.map(\.name), ["Markers", "Mission", "Spot Map"])
        XCTAssertEqual(FeatureEditor.iconPages[0].icons, ["unknown", "neutral", "hostile", "friendly"])
        XCTAssertEqual(FeatureEditor.iconPages[2].icons.count, 11)
        XCTAssertEqual(editor.iconPage, 0)
        editor.turnIconPage(-1)
        XCTAssertEqual(editor.iconPage, 2, "wraps to the last")
        editor.turnIconPage(1)
        XCTAssertEqual(editor.iconPage, 0, "and back to the first")
        editor.iconPage = 1
        XCTAssertEqual(settings.integer(forKey: "feature.editor.iconset.page"), 1, "kept as 5.5 keeps it")
        XCTAssertEqual(FeatureEditor.iconUri("enter_location_spot_red"),
                       "android.resource://com.atakmap.app.civ/enter_location_spot_red")
    }
}
