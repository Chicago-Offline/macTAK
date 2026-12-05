// ImportMVTResolvers.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportMVTResolver (G4.4b): Mapbox Vector Tiles, sorted into overlays/ and
// imported as content type "MVT", MIME application/vnd.mapbox-vector-tile
// (MvtSpatialDb's importer). GetKernelSorters has it twice, for ".mvt" and
// ".mbtiles", both named "Mapbox Vector Tiles" (R.string.mvt_file).
//
// A file matches when its name has the extension and the engine parses it
// as feature content with the hint "MVT" (5.5's FeatureDataSourceContentFactory.
// parse; `featureContentParses`). Neither 5.5 nor macTAK registers a provider
// by that name, so neither resolver ever matches: a vector .mbtiles falls
// through to ImportLayersResolver, as in 5.5, which G4.7a ports
// (dev/g4/NOTES.md §G4.4b as built). With no engine, nothing matches.

import Foundation

/// Whether the engine parses the file at `path` as feature content with
/// the provider hint `hint`.
public typealias FeatureContentParses = @Sendable (_ path: String, _ hint: String) -> Bool

public final class ImportMVTResolver: ImportResolver, @unchecked Sendable {
    public static let contentTypeMVT = "MVT"
    public static let mimeTypeMVT = "application/vnd.mapbox-vector-tile"
    /// MvtSpatialDb.getProviderHint.
    public static let providerHint = "MVT"

    private let featureContentParses: FeatureContentParses?

    override public var contentType: String { Self.contentTypeMVT }
    override public var mimeType: String { Self.mimeTypeMVT }

    /// 5.5's two constructors in one: ".mvt" unless `ext` says otherwise.
    public init(ext: String = ".mvt", displayName: String, destinationDir: URL?,
                featureContentParses: FeatureContentParses?) {
        self.featureContentParses = featureContentParses
        super.init(ext: ext, destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        return featureContentParses?(file.path, Self.providerHint) ?? false
    }
}
