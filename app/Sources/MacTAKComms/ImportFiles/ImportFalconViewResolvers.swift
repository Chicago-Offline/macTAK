// ImportFalconViewResolvers.swift — ATAK 5.5's gov.tak.api.importfiles.
// ImportDRWResolver and ImportLPTResolver (G4.3): FalconView's drawing and
// local points files, Microsoft Access databases, sorted into overlays/ and
// imported as content type "DRW" or "LPT", MIME application/x-msaccess (the
// FalconView content sources' importers).
//
// - ImportDRWResolver: a ".drw" whose table "Main" has a row.
// - ImportLPTResolver: a ".lpt" whose table "Points" has a row.
//
// The engine opens the database (5.5's MsAccessDatabaseFactory, over
// mdbtools: `msAccessHasRows`); with no engine, nothing matches. 5.5 names
// the LPT resolver "GPX File" (R.string.gpx_file, not lpt_file), and so
// does ImportResolvers.

import Foundation

/// Whether the Access database at `path` opens and `select * from <table>`
/// gives a row.
public typealias MsAccessHasRows = @Sendable (_ path: String, _ table: String) -> Bool

public final class ImportDRWResolver: ImportResolver, @unchecked Sendable {
    public static let contentTypeDRW = "DRW"
    /// FalconViewSpatialDb.MIME_TYPE, the LPT's too.
    public static let mimeTypeMsAccess = "application/x-msaccess"

    private let msAccessHasRows: MsAccessHasRows?

    override public var contentType: String { Self.contentTypeDRW }
    override public var mimeType: String { Self.mimeTypeMsAccess }

    public init(displayName: String, destinationDir: URL?, msAccessHasRows: MsAccessHasRows?) {
        self.msAccessHasRows = msAccessHasRows
        super.init(ext: ".drw", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        // it is a .drw, now lets see if it has DRW shapes
        return msAccessHasRows?(file.path, "Main") ?? false
    }
}

public final class ImportLPTResolver: ImportResolver, @unchecked Sendable {
    public static let contentTypeLPT = "LPT"

    private let msAccessHasRows: MsAccessHasRows?

    override public var contentType: String { Self.contentTypeLPT }
    override public var mimeType: String { ImportDRWResolver.mimeTypeMsAccess }

    public init(displayName: String, destinationDir: URL?, msAccessHasRows: MsAccessHasRows?) {
        self.msAccessHasRows = msAccessHasRows
        super.init(ext: ".lpt", destinationDir: destinationDir, displayName: displayName)
    }

    override public func match(_ file: URL) -> Bool {
        guard super.match(file) else { return false }
        // it is a .lpt, now lets see if it has LPT points
        return msAccessHasRows?(file.path, "Points") ?? false
    }
}
