// GPXRouteCallback.swift — ATAK 5.5's com.atakmap.android.importfiles.
// callbacks.GPXRouteCallback (G4.2a), which the callback registry gives
// ImportGPXResolver and its subclasses: a sorted GPX file goes to
// RouteMapReceiver's ROUTE_IMPORT with the notification's source URI as
// "filename", which runs ImportRouteTask(new File(sanitized filename),
// displayResults false).
//
// What that does in 5.5, ported as it is:
// - the source URI is Uri.fromFile(src).toString(), "file:///…" with the
//   path percent-encoded, and sanitizeWithSpacesAndSlashes drops the '%'s;
// - onPreExecute toasts "Importing GPX Route: <name>", the name from that
//   string;
// - new File("file:///…") is the relative path "file:/…", which isn't the
//   file, so RouteGpxIO.read fails ("Unable to read GPX file") and, with
//   displayResults off, nothing else is shown. No route is made.
//
// The older ImportGPXRouteSort passed the file's path, and its routes were
// made; the kernel resolvers' callback passes the URI. RouteGpxIO's
// conversion is never reached on this path, so it isn't ported here.

import Foundation

public final class GPXRouteCallback: FileSortedListener, @unchecked Sendable {
    /// Toast.LENGTH_LONG.
    private let toast: @Sendable (String) -> Void

    public init(toast: @escaping @Sendable (String) -> Void) {
        self.toast = toast
    }

    public func onFileSorted(_ n: ImportResolver.FileSortedNotification) {
        // Uri.fromFile(src).toString(), as 5.5 builds the notification
        let filename = URL(string: n.srcUri).map { Self.androidFileUri($0.path) } ?? n.srcUri
        ImportRouteTask(path: FileNames.sanitizeWithSpacesAndSlashes(filename), toast: toast).execute()
    }

    /// Uri.fromFile(file).toString(): "file://" and the path, every byte
    /// but letters, digits, "_-!.~'()*" and "/" percent-encoded (Uri.encode
    /// with "/" allowed).
    static func androidFileUri(_ path: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-!.~'()*/".utf8)
        var out = "file://"
        for byte in path.utf8 {
            if allowed.contains(byte) {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }
}

/// The part of RouteMapReceiver.ImportRouteTask a GPX callback reaches.
struct ImportRouteTask {
    /// The java.io.File path it was given.
    let path: String
    let toast: @Sendable (String) -> Void

    /// KML_CONTENT_TYPE for .kml and .kmz, GPX_CONTENT_TYPE for .gpx, by
    /// the absolute path; else none ("null" in the toast).
    var contentType: String? {
        let absolute = file.path
        if absolute.hasSuffix(".kml") || absolute.hasSuffix(".kmz") { return "KML" }
        if absolute.hasSuffix(".gpx") { return "GPX" }
        return nil
    }

    /// new File(path): duplicate separators collapsed, a trailing one
    /// dropped, and a relative path taken from the working directory.
    var file: URL {
        var normal = path.replacingOccurrences(of: "/+", with: "/", options: .regularExpression)
        if normal.count > 1 && normal.hasSuffix("/") { normal.removeLast() }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        return normal.hasPrefix("/") ? URL(fileURLWithPath: normal) : URL(fileURLWithPath: normal, relativeTo: cwd)
    }

    func execute() {
        let name = file.lastPathComponent
        toast("Importing \(contentType ?? "null") Route: \(name)")
        // doInBackground: only GPX reaches here from the resolvers. Its read
        // opens `file`, which for a file: URI string is never the file; with
        // displayResults off, the error is all, as onPostExecute has it.
        guard contentType?.caseInsensitiveCompare("GPX") == .orderedSame else {
            NSLog("ImportRouteTask: Unsupported Import Format")
            return
        }
        guard FileManager.default.isReadableFile(atPath: file.path) else {
            NSLog("RouteGpxIO: Unable to read file: \(file.path)")
            return
        }
        NSLog("ImportRouteTask: \(file.path) exists, but RouteGpxIO's conversion isn't ported (G4.2a)")
    }
}
