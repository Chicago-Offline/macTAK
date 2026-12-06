// RemoteResource.swift — ATAK 5.5's importfiles/resource RemoteResource and
// RemoteResources (G4.1d): a KML network link or a file on a web server,
// kept in tools/import/import_links.xml and shared as CoT b-i-r-r.
//
// As 5.5:
// - a resource is valid with a name, a type and a URL;
// - setType upper-cases ("OTHER" for none); the file's reader doesn't, as
//   Simple sets the field directly;
// - "KML" and "KMZ" are KML (isKML): they refresh as network links;
// - two resources are equal by name, URL, delete-on-exit, refresh and type
//   (what the user edits, and the type);
// - a refresh of none is 0 (getRefreshSeconds);
// - the file is what Simple XML 2.7.1 writes (checked against the jar at
//   the pin): elements in field order, three-space indents, & < > " '
//   escaped, `<version>1</version>` after the resources. Its reader is as
//   strict as Simple's: an unknown element or attribute, a missing name,
//   type, URL or deleteOnExit, an empty name, type or URL, a number that
//   isn't a whole number, or no `<version>` fails the whole file. A
//   boolean is "true" in any case (Boolean.valueOf). Names and URLs keep
//   their spaces.
//
// Not as 5.5: resources are kept in the order they were added, not in a
// HashMap's order; 5.5's Source (internal or external SD) is always
// internal, as a Mac has one atak/ directory.

import CryptoKit
import Foundation
import MacTAKCot

@MainActor
public final class RemoteResource {
    /// CoT type b-i-r-r (bits-imagery-remote-resource), how h-g.
    public static let cotType = "b-i-r-r"
    static let cotHow = "h-g"

    public var name: String?
    public internal(set) var type: String?
    public var url: String?
    public var localPath: String?
    public var md5: String?
    public var deleteOnExit = false
    /// Nil is none: 0 to `refreshSeconds`.
    var refreshSecondsValue: Int64?
    /// Java epoch milliseconds; not kept.
    public var lastRefreshed: Int64 = 0
    public private(set) weak var parent: RemoteResource?
    public private(set) var children: [RemoteResource] = []

    public init(name: String? = nil, type: String? = nil, url: String? = nil) {
        self.name = name
        self.url = url
        if let type { setType(type) }
    }

    /// 5.5's two types: KML has interval refreshing, OTHER basic import.
    public enum Kind: String, Sendable { case kml = "KML", other = "OTHER" }

    // MARK: - children

    public func clearChildren() { children.removeAll() }

    public func addChild(_ child: RemoteResource) {
        children.append(child)
        child.parent = self
    }

    public func removeChild(_ child: RemoteResource) {
        guard let i = children.firstIndex(where: { $0 === child }) else { return }
        children.remove(at: i)
        child.parent = nil
    }

    public var hasChildren: Bool { !children.isEmpty }

    public func findChild(byPath path: String) -> RemoteResource? { children.first { $0.localPath == path } }
    public func findChild(byURL url: String) -> RemoteResource? { children.first { $0.url == url } }

    // MARK: - fields

    public var isKML: Bool { Self.isKML(type) }

    public static func isKML(_ t: String?) -> Bool {
        t == Kind.kml.rawValue || t?.caseInsensitiveCompare("KMZ") == .orderedSame
    }

    /// setType: upper-cased, "OTHER" for none.
    public func setType(_ type: String?) { self.type = type?.uppercased() ?? Kind.other.rawValue }
    public func setType(_ kind: Kind) { setType(kind.rawValue) }

    /// setTypeFromURL: what follows the URL's last '.', sanitised, up to a '?'.
    public func setType(fromURL url: String) {
        let afterDot = url.lastIndex(of: ".").map { String(url[url.index(after: $0)...]) } ?? url
        var ext = FileNames.sanitizeFilename(afterDot)
        if let q = ext.firstIndex(of: "?"), q > ext.startIndex { ext = String(ext[..<q]) }
        setType(ext)
    }

    /// getRefreshSeconds.
    public var refreshSeconds: Int64 {
        get { refreshSecondsValue ?? 0 }
        set { refreshSecondsValue = newValue }
    }

    /// setRefreshSeconds(Float): the whole seconds, 0 for none.
    public func setRefreshSeconds(_ seconds: Float?) {
        refreshSeconds = seconds.map { Self.javaLong($0) } ?? 0
    }

    /// Java's float-to-long narrowing: toward zero, NaN 0, saturating.
    static func javaLong(_ f: Float) -> Int64 {
        if f.isNaN { return 0 }
        if f >= Float(Int64.max) { return .max }
        if f <= Float(Int64.min) { return .min }
        return Int64(f.rounded(.towardZero))
    }

    public var isValid: Bool { !(name ?? "").isEmpty && !(type ?? "").isEmpty && !(url ?? "").isEmpty }

    /// equals: by what the user edits, and the type.
    public func sameAs(_ c: RemoteResource) -> Bool {
        name == c.name && url == c.url && deleteOnExit == c.deleteOnExit && refreshSeconds == c.refreshSeconds
            && type == c.type
    }

    /// A copy without its parent, its children copied (Parcelable's round trip).
    public func copy() -> RemoteResource {
        let r = RemoteResource(name: name, url: url)
        r.type = type
        r.localPath = localPath
        r.md5 = md5
        r.deleteOnExit = deleteOnExit
        r.refreshSecondsValue = refreshSecondsValue
        r.lastRefreshed = lastRefreshed
        for child in children { r.addChild(child.copy()) }
        return r
    }

    /// toString.
    public var description: String {
        "\(name ?? "null") \(type ?? "null") \(url ?? "null") \(localPath ?? "null") \(refreshSeconds) \(children.count)"
    }

    // MARK: - CoT

    /// toCot: an event carrying the resource for `callsign`, at `point`.
    public func toCot(callsign: String, point: CotPoint?, now: Date = Date(), uid: String = UUID().uuidString)
        -> CotEvent? {
        guard isValid else {
            NSLog("RemoteResource: Unable to convert invalid resource to CoT")
            return nil
        }
        var detail = CotDetail("detail")
        var contact = CotDetail("contact")
        contact["callsign"] = callsign
        detail.add(contact)
        var rr = CotDetail("RemoteResource")
        rr["name"] = name
        rr["url"] = url
        rr["type"] = type
        rr["deleteOnExit"] = String(deleteOnExit)
        rr["refreshSeconds"] = String(refreshSeconds)
        var rrs = CotDetail("RemoteResources")
        rrs.add(rr)
        detail.add(rrs)
        // AccessUtils.setAccessDefault: the event's access is left unset,
        // which xml() writes as undefined
        return CotEvent(uid: uid, type: Self.cotType, time: now, stale: now.addingTimeInterval(3600),
                        how: Self.cotHow, point: point ?? .zero, detail: detail)
    }

    /// fromCoT: nil without RemoteResources/RemoteResource, or when its
    /// refreshSeconds isn't a whole number (Long.parseLong throws).
    public static func fromCot(_ event: CotEvent) -> RemoteResource? {
        guard let rr = event.detail("RemoteResources")?.child("RemoteResource") else {
            NSLog("RemoteResource: Unable to create RemoteResource from CoT without RemoteResource detail")
            return nil
        }
        guard let refresh = rr["refreshSeconds"].flatMap(JavaNumber.parseLong) else { return nil }
        let r = RemoteResource(name: rr["name"], url: rr["url"])
        r.setType(rr["type"])
        r.deleteOnExit = JavaNumber.parseBoolean(rr["deleteOnExit"])
        r.refreshSeconds = refresh
        return r
    }
}

/// Java's number and boolean parsing, as 5.5 meets it.
enum JavaNumber {
    /// Long.parseLong: an optional sign and decimal digits, nothing else.
    static func parseLong(_ s: String) -> Int64? {
        var digits = Substring(s)
        if let first = digits.first, first == "+" || first == "-" { digits = digits.dropFirst() }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int64(s)
    }

    /// Boolean.parseBoolean / valueOf: "true" in any case.
    static func parseBoolean(_ s: String?) -> Bool { s?.lowercased() == "true" }

    /// Float.parseFloat: the value trimmed of spaces and controls (Java's
    /// trim), an optional f/F/d/D suffix.
    static func parseFloat(_ s: String) -> Float? {
        var t = s.trimmingCharacters(in: CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x20)))
        if let last = t.last, "fFdD".contains(last) { t.removeLast() }
        guard !t.isEmpty, !t.contains(where: { $0.isWhitespace }) else { return nil }
        return Float(t)
    }
}

/// RemoteResources: the resources Simple XML keeps in import_links.xml.
@MainActor
public enum RemoteResourcesFile {
    /// ImportManagerView.XML_FILEPATH, under the atak/ directory.
    public static let relativePath = "tools/import/import_links.xml"

    /// load: the file's resources, each child hooked to its parent; nil
    /// when it can't be read as Simple reads it.
    public static func load(_ file: URL) -> [RemoteResource]? {
        guard let data = try? Data(contentsOf: file) else {
            NSLog("RemoteResources: Failed to load resources: \(file.path)")
            return nil
        }
        return parse(data)
    }

    /// The resources in `data`, or nil.
    public static func parse(_ data: Data) -> [RemoteResource]? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), reader.error == nil, let root = reader.root else { return nil }
        return root.resources()
    }

    /// save: the resources as Simple writes them; false when it can't.
    @discardableResult
    public static func save(_ resources: [RemoteResource], to file: URL) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(xml(resources).utf8).write(to: file, options: .atomic)
            return true
        } catch {
            NSLog("RemoteResources: Failed to save resources: \(file.path): \(error)")
            return false
        }
    }

    /// The file's text.
    public static func xml(_ resources: [RemoteResource]) -> String {
        var out = "<remoteResources>"
        for r in resources { write(r, element: "RemoteResource", depth: 1, to: &out) }
        out += "\n   <version>1</version>\n</remoteResources>"
        return out
    }

    private static func write(_ r: RemoteResource, element: String, depth: Int, to out: inout String) {
        let pad = String(repeating: "   ", count: depth), inner = pad + "   "
        out += "\n" + pad + "<\(element)>"
        func field(_ name: String, _ value: String?) {
            guard let value else { return }
            out += "\n" + inner + "<\(name)>\(escape(value))</\(name)>"
        }
        field("name", r.name)
        field("type", r.type)
        field("url", r.url)
        field("localPath", r.localPath)
        field("md5", r.md5)
        field("deleteOnExit", String(r.deleteOnExit))
        field("refreshSeconds", r.refreshSecondsValue.map(String.init))
        for child in r.children { write(child, element: "ChildResource", depth: depth + 1, to: &out) }
        out += "\n" + pad + "</\(element)>"
    }

    /// Simple's escaping of text.
    static func escape(_ s: String) -> String {
        var out = ""
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: out.append(c)
            }
        }
        return out
    }

    /// One element as read: its children, or its text.
    private final class Node {
        let name: String
        var children: [Node] = []
        var text = ""
        init(_ name: String) { self.name = name }

        /// The root's resources, as Simple binds them; nil on any mismatch.
        @MainActor func resources() -> [RemoteResource]? {
            guard children.contains(where: { $0.name == "version" }) else { return nil }
            var out: [RemoteResource] = []
            for child in children {
                switch child.name {
                case "version": guard JavaNumber.parseLong(child.text) != nil else { return nil }
                case "RemoteResource": guard let r = child.resource() else { return nil }; out.append(r)
                default: return nil
                }
            }
            return out
        }

        @MainActor func resource() -> RemoteResource? {
            let r = RemoteResource()
            var seen = Set<String>()
            for child in children {
                if child.name != "ChildResource" {
                    guard seen.insert(child.name).inserted, child.children.isEmpty else { return nil }
                }
                switch child.name {
                case "name": guard !child.text.isEmpty else { return nil }; r.name = child.text
                case "type": guard !child.text.isEmpty else { return nil }; r.type = child.text
                case "url": guard !child.text.isEmpty else { return nil }; r.url = child.text
                case "localPath": r.localPath = child.text
                case "md5": r.md5 = child.text
                case "deleteOnExit": r.deleteOnExit = JavaNumber.parseBoolean(child.text)
                case "refreshSeconds":
                    guard let v = JavaNumber.parseLong(child.text) else { return nil }
                    r.refreshSeconds = v
                case "ChildResource":
                    guard let c = child.resource() else { return nil }
                    r.addChild(c)
                default: return nil
                }
            }
            guard seen.isSuperset(of: ["name", "type", "url", "deleteOnExit"]) else { return nil }
            return r
        }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var root: Node?
        var stack: [Node] = []
        var error: String?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            // Simple fails on an attribute the class doesn't declare
            if !attributes.isEmpty { error = "attribute on \(name)" }
            let node = Node(name)
            if let parent = stack.last { parent.children.append(node) } else { root = node }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            stack.removeLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, foundCDATA block: Data) {
            stack.last?.text += String(decoding: block, as: UTF8.self)
        }
    }
}

/// FileSystemUtils' name helpers, as 5.5's remote import uses them.
enum FileNames {
    /// REGEX_BAD_FILENAME_CHARS: anything but these.
    private static let bad = try! NSRegularExpression(pattern: "[^-_. ',%$#:@+=&\\p{L}\\p{N}()\\]\\[]")

    /// isAcceptableInFilename: the character on its own isn't one of
    /// REGEX_BAD_FILENAME_CHARS (G4.5c2's NAME_FILTER).
    static func isAcceptableInFilename(_ c: Character) -> Bool {
        let s = String(c)
        return bad.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) == nil
    }

    /// sanitizeFilename (sanitizeWithSpaces): trimmed, bad characters and
    /// ".." removed; a name starting with '/' (not in 5.5's whitelist of
    /// Android roots) is emptied.
    static func sanitizeFilename(_ s: String) -> String {
        guard !s.isEmpty else { return s }
        let trimmed = s.trimmingCharacters(in: CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x20)))
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        let kept = bad.stringByReplacingMatches(in: trimmed, range: range, withTemplate: "")
            .replacingOccurrences(of: "..", with: "")
        return kept.hasPrefix("/") ? "" : kept
    }

    /// sanitizeWithSpacesAndSlashes's characters: '/' kept, '%' not.
    private static let badInPath = try! NSRegularExpression(pattern: "[^-_./ $#:@+=&',\\p{L}\\p{N}()\\]\\[]")

    /// sanitizeWithSpacesAndSlashes: trimmed, characters outside its set
    /// and ".." removed; a path starting with '/' (not in 5.5's whitelist
    /// of Android roots) is emptied.
    static func sanitizeWithSpacesAndSlashes(_ s: String) -> String {
        guard !s.isEmpty else { return s }
        let trimmed = s.trimmingCharacters(in: CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x20)))
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        let kept = badInPath.stringByReplacingMatches(in: trimmed, range: range, withTemplate: "")
            .replacingOccurrences(of: "..", with: "")
        return kept.hasPrefix("/") ? "" : kept
    }

    /// sanitizeURL: spaces, '#' and brackets percent-encoded.
    static func sanitizeURL(_ url: String) -> String {
        guard !url.isEmpty else { return url }
        return url.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "#", with: "%23")
            .replacingOccurrences(of: "[", with: "%5B").replacingOccurrences(of: "]", with: "%5D")
    }

    /// stripExtension: up to the last '.', when it isn't the first character.
    static func stripExtension(_ path: String) -> String {
        guard let dot = path.lastIndex(of: "."), dot > path.startIndex else { return path }
        return String(path[..<dot])
    }

    /// checkExtension: the name ends in ".ext", in any case.
    static func checkExtension(_ file: URL, _ ext: String) -> Bool {
        let e = ext.hasPrefix(".") ? ext : "." + ext
        return file.lastPathComponent.lowercased().hasSuffix(e.lowercased())
    }

    /// ATAKUtilities.getNonDuplicateName: `newName`, or with the first free
    /// number in `format` ('#' the number; the first duplicate is the name).
    static func nonDuplicateName(_ newName: String, among names: [String], format: String) -> String {
        var format = format
        if format.isEmpty || !format.contains("#") { format = " (#)" }
        let fStart = String(format[..<format.firstIndex(of: "#")!])
        let fEnd = String(format[format.index(after: format.lastIndex(of: "#")!)...])
        var maxNum = 1
        var dupes = Set<Int>()
        for name in names where name.hasPrefix(newName) {
            if name == newName {
                dupes.insert(1)
                continue
            }
            let diff = String(name.dropFirst(newName.count))
            guard diff.hasPrefix(fStart), diff.hasSuffix(fEnd), diff.count >= fStart.count + fEnd.count,
                  let v = Int32(diff.dropFirst(fStart.count).dropLast(fEnd.count)) else { continue }
            dupes.insert(Int(v))
            maxNum = max(maxNum, Int(v))
        }
        for i in 1...(maxNum + 1) where !dupes.contains(i) {
            return i > 1 ? newName + fStart + String(i) + fEnd : newName
        }
        return newName
    }

    /// UUID.nameUUIDFromBytes: a version 3 (MD5) UUID of the bytes.
    static func nameUUID(_ bytes: Data) -> String {
        var md5 = Array(Insecure.MD5.hash(data: bytes))
        md5[6] = (md5[6] & 0x0F) | 0x30
        md5[8] = (md5[8] & 0x3F) | 0x80
        let hex = md5.map { String(format: "%02x", $0) }.joined()
        let c = Array(hex)
        return [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(c[$0]) }.joined(separator: "-")
    }
}
