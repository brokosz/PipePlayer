import Foundation

/// Writes a tune's title, composer or type back into its own file — the
/// one line or tag that holds it, leaving everything else byte for byte
/// as it was, so the file still opens the same in whatever made it.
///
/// - BWW/BMW: the `"…",(T,…)`, `(M,…)` and `(Y,…)` header lines.
/// - ABC: the `T:`, `C:` and `R:` header fields.
/// - MusicXML (and the score inside an `.mxl`): `<work-title>` or
///   `<movement-title>`, `<creator type="composer">`, and — there being no
///   standard place for a tune type — PipePlayer's own
///   `<miscellaneous-field name="tune-type">`, which other apps ignore.
///   Title and composer text printed on the page (`<credit-words>`) that
///   matches the old value is updated too, so MuseScore shows the new one.
///
/// A nil or empty value removes the composer or type.
package enum TuneMetadataEditor {
    package enum Field { case title, composer, type }

    package enum EditError: LocalizedError {
        case unsupported(String)
        case badCharacters
        case emptyTitle
        case severalTunes
        case unreadable
        case zipFailed

        package var errorDescription: String? {
            switch self {
            case .unsupported(let ext): return "Can't edit “.\(ext)” files."
            case .badCharacters: return "That can't contain quotation marks or line breaks."
            case .emptyTitle: return "A tune needs a title."
            case .severalTunes: return "This ABC file holds more than one tune, so PipePlayer won't edit it."
            case .unreadable: return "Couldn't read the file to change it."
            case .zipFailed: return "Couldn't update the compressed MusicXML file."
            }
        }
    }

    /// Changes `field` in the file at `url`. `old` is what the file shows
    /// now, used to find matching MusicXML credit text.
    package static func set(_ field: Field, to value: String?, old: String?, in url: URL) throws {
        let value = value?.trimmingCharacters(in: .whitespaces)
        let cleaned = (value?.isEmpty ?? true) ? nil : value
        if field == .title, cleaned == nil { throw EditError.emptyTitle }
        if let cleaned, cleaned.contains(where: { $0.isNewline }) { throw EditError.badCharacters }

        let ext = url.pathExtension.lowercased()
        switch ext {
        case "bww", "bmw":
            if cleaned?.contains("\"") == true { throw EditError.badCharacters }
            try rewriteText(at: url) { try bww($0, field: field, value: cleaned) }
        case "abc":
            try rewriteText(at: url) { try abc($0, field: field, value: cleaned) }
        case "musicxml", "xml":
            try rewriteText(at: url) { musicXML($0, field: field, value: cleaned, old: old) }
        case "mxl":
            try rewriteMXL(at: url) { musicXML($0, field: field, value: cleaned, old: old) }
        default:
            throw EditError.unsupported(ext)
        }
    }

    /// An ABC file can be a whole book of tunes, which can't be edited.
    package static func holdsSeveralTunes(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "abc", let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return false }
        return holdsSeveralTunes(Lines(text))
    }

    private static func holdsSeveralTunes(_ lines: Lines) -> Bool { lines.filter { $0.hasPrefix("X:") }.count > 1 }

    // MARK: - BWW / BMW

    package static func bww(_ text: String, field: Field, value: String?) throws -> String {
        let kind: String
        switch field {
        case .title: kind = "T"
        case .composer: kind = "M"
        case .type: kind = "Y"
        }
        var lines = Lines(text)
        let tagged = lines.firstIndex { $0.hasPrefix("\"") && $0.contains("\",(\(kind),") }
        if let index = tagged {
            if let value {
                let line = lines[index]
                let close = line.range(of: "\",(\(kind),")!
                lines[index] = "\"\(value)" + line[close.lowerBound...]
            } else {
                lines.remove(at: index)
            }
            return lines.joined()
        }
        // A plain old BMW file names its title in the first bare quoted line.
        if field == .title, let value, let index = lines.firstIndex(where: { $0.hasPrefix("\"") && !$0.contains("\",(") }) {
            let line = lines[index]
            let rest = line.dropFirst().firstIndex(of: "\"").map { line[$0...] } ?? "\""
            lines[index] = "\"\(value)" + rest
            return lines.joined()
        }
        guard let value else { return text }
        // Missing: added among the header lines, after the title (and the
        // type, for a composer), in the style Bagpipe Reader writes.
        let style: String
        switch field {
        case .title: style = "(T,L,0,0,Times New Roman,16,700,0,0,18,0,0,0)"
        case .type: style = "(Y,C,0,0,Times New Roman,14,400,0,0,18,0,0,0)"
        case .composer: style = "(M,R,0,0,Times New Roman,14,400,0,0,18,0,0,0)"
        }
        let after = field == .composer
            ? (lines.lastIndex { $0.contains("\",(Y,") } ?? lines.lastIndex { $0.contains("\",(T,") })
            : (field == .type ? lines.lastIndex { $0.contains("\",(T,") } : nil)
        let at = after.map { $0 + 1 }
            ?? lines.firstIndex { $0.hasPrefix("\"") || $0.hasPrefix("&") }
            ?? lines.count
        lines.insert("\"\(value)\",\(style)", at: at)
        return lines.joined()
    }

    // MARK: - ABC

    package static func abc(_ text: String, field: Field, value: String?) throws -> String {
        var lines = Lines(text)
        guard !holdsSeveralTunes(lines) else { throw EditError.severalTunes }
        let headerEnd = lines.firstIndex { $0.hasPrefix("K:") } ?? lines.count
        let key: String
        switch field {
        case .title: key = "T:"
        case .composer: key = "C:"
        case .type: key = "R:"
        }
        let header = 0..<headerEnd
        // The parser takes the first T: but the last C: and R:.
        let existing = field == .title
            ? header.first { lines[$0].hasPrefix(key) }
            : header.last { lines[$0].hasPrefix(key) }
        if let index = existing {
            if let value {
                let spaced = lines[index].dropFirst(2).first == " "
                lines[index] = key + (spaced ? " " : "") + value
            } else {
                lines.remove(at: index)
            }
            return lines.joined()
        }
        guard let value else { return text }
        let at = header.last { lines[$0].hasPrefix("T:") }.map { $0 + 1 }
            ?? header.first { lines[$0].hasPrefix("X:") }.map { $0 + 1 }
            ?? 0
        lines.insert(key + value, at: at)
        return lines.joined()
    }

    // MARK: - MusicXML

    package static func musicXML(_ xml: String, field: Field, value: String?, old: String?) -> String {
        var xml = xml
        switch field {
        case .title:
            guard let value else { return xml }
            let hadWorkTitle = replaceElement("work-title", in: &xml, with: value)
            let movementMatches = old.map { elementText("movement-title", in: xml) == escape($0) } ?? false
            if !hadWorkTitle || movementMatches {
                if !replaceElement("movement-title", in: &xml, with: value), !hadWorkTitle {
                    insert("<movement-title>\(escape(value))</movement-title>", afterTitleIn: &xml)
                }
            }
        case .composer:
            let pattern = #"<creator\b[^>]*type="composer"[^>]*>[^<]*</creator>"#
            if let range = xml.range(of: pattern, options: .regularExpression) {
                if let value {
                    let element = String(xml[range])
                    let open = element[...element.firstIndex(of: ">")!]
                    xml.replaceSubrange(range, with: "\(open)\(escape(value))</creator>")
                } else {
                    removeElement(range, in: &xml)
                }
            } else if let value {
                insertIntoIdentification("<creator type=\"composer\">\(escape(value))</creator>", first: true, in: &xml)
            }
        case .type:
            let pattern = #"<miscellaneous-field\b[^>]*name="tune-type"[^>]*>[^<]*</miscellaneous-field>"#
            if let range = xml.range(of: pattern, options: .regularExpression) {
                if let value {
                    xml.replaceSubrange(range, with: "<miscellaneous-field name=\"tune-type\">\(escape(value))</miscellaneous-field>")
                } else {
                    removeElement(range, in: &xml)
                }
            } else if let value {
                let field = "<miscellaneous-field name=\"tune-type\">\(escape(value))</miscellaneous-field>"
                if let open = xml.range(of: #"<miscellaneous>"#) {
                    xml.insert(contentsOf: field, at: open.upperBound)
                } else {
                    insertIntoIdentification("<miscellaneous>\(field)</miscellaneous>", first: false, in: &xml)
                }
            }
        }
        // What's printed on the page, when it said the old value.
        if field != .type, let old, !old.isEmpty {
            let pattern = #"(<credit-words\b[^>]*>)"# + NSRegularExpression.escapedPattern(for: escape(old)) + "(</credit-words>)"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let template = NSRegularExpression.escapedTemplate(for: escape(value ?? ""))
                xml = regex.stringByReplacingMatches(in: xml, range: NSRange(xml.startIndex..., in: xml), withTemplate: "$1\(template)$2")
            }
        }
        return xml
    }

    /// Replaces the first `<name>…</name>`'s text; false if there isn't one.
    private static func replaceElement(_ name: String, in xml: inout String, with value: String) -> Bool {
        guard let range = xml.range(of: "<\(name)>[^<]*</\(name)>", options: .regularExpression) else { return false }
        xml.replaceSubrange(range, with: "<\(name)>\(escape(value))</\(name)>")
        return true
    }

    private static func elementText(_ name: String, in xml: String) -> String? {
        guard let range = xml.range(of: "<\(name)>[^<]*</\(name)>", options: .regularExpression) else { return nil }
        return String(xml[range].dropFirst(name.count + 2).dropLast(name.count + 3))
    }

    /// Removes an element along with the indentation and line it sat on.
    private static func removeElement(_ range: Range<String.Index>, in xml: inout String) {
        var lower = range.lowerBound
        while lower > xml.startIndex, xml[xml.index(before: lower)] == " " || xml[xml.index(before: lower)] == "\t" {
            lower = xml.index(before: lower)
        }
        var upper = range.upperBound
        if lower == xml.startIndex || xml[xml.index(before: lower)].isNewline, upper < xml.endIndex, xml[upper].isNewline {
            upper = xml.index(after: upper)
        }
        xml.removeSubrange(lower..<upper)
    }

    /// Adds to `<identification>` — first (where `<creator>` goes) or last
    /// (where `<miscellaneous>` goes) — creating it in its place if needed.
    private static func insertIntoIdentification(_ element: String, first: Bool, in xml: inout String) {
        if first, let open = xml.range(of: #"<identification>"#) {
            xml.insert(contentsOf: element, at: open.upperBound)
        } else if !first, let close = xml.range(of: #"</identification>"#) {
            xml.insert(contentsOf: element, at: close.lowerBound)
        } else {
            insert("<identification>\(element)</identification>", afterTitleIn: &xml)
        }
    }

    /// Inserts where the score's header elements go: after `<work>`,
    /// `<movement-number>` and `<movement-title>`, else straight after the
    /// root element's opening tag.
    private static func insert(_ element: String, afterTitleIn xml: inout String) {
        for close in ["</movement-title>", "</movement-number>", "</work>"] {
            if let range = xml.range(of: close) {
                xml.insert(contentsOf: element, at: range.upperBound)
                return
            }
        }
        if let root = xml.range(of: #"<score-(partwise|timewise)\b[^>]*>"#, options: .regularExpression) {
            xml.insert(contentsOf: element, at: root.upperBound)
        }
    }

    package static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Files

    private static func rewriteText(at url: URL, _ change: (String) throws -> String) throws {
        let data = try Data(contentsOf: url)
        let changed = try rewrite(data, change)
        guard changed != data else { return }
        try changed.write(to: url, options: .atomic)
    }

    /// Reads text as the loader does (UTF-8, else Latin-1), edits it, and
    /// returns it in the same encoding.
    private static func rewrite(_ data: Data, _ change: (String) throws -> String) throws -> Data {
        let encoding: String.Encoding
        let text: String
        if let utf8 = String(data: data, encoding: .utf8) {
            (text, encoding) = (utf8, .utf8)
        } else if let latin1 = String(data: data, encoding: .isoLatin1) {
            (text, encoding) = (latin1, .isoLatin1)
        } else {
            throw EditError.unreadable
        }
        let changed = try change(text)
        guard changed != text else { return data }
        guard let out = changed.data(using: encoding) else { throw EditError.badCharacters }
        return out
    }

    /// Edits the score inside an `.mxl` and updates just that entry, on a
    /// copy that then replaces the original.
    private static func rewriteMXL(at url: URL, _ change: (String) -> String) throws {
        let changed: Data
        do {
            let archive = try ZipArchive(data: Data(contentsOf: url))
            let path = try MXLArchiveReader.scorePath(in: archive)
            let score = try archive.contents(of: path)
            let edited = try rewrite(score, change)
            guard edited != score else { return }
            changed = try archive.replacing(path, with: edited)
        } catch is ZipArchive.ZipError {
            throw EditError.zipFailed
        } catch is MXLArchiveReaderError {
            throw EditError.unreadable
        }
        let fm = FileManager.default
        let copy = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mxl")
        defer { try? fm.removeItem(at: copy) }
        try changed.write(to: copy)
        _ = try fm.replaceItemAt(url, withItemAt: copy)
    }
}

/// A text file's lines, each keeping its own line ending, so joining them
/// back gives the file exactly — CRLF, LF or a missing final newline. An
/// inserted line takes the file's ending.
private struct Lines {
    private var items: [(text: String, ending: String)]
    private let newline: String

    init(_ text: String) {
        // Swift reads "\r\n" as one Character, so each ending is one.
        var items: [(String, String)] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            if let end = rest.firstIndex(where: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
                items.append((String(rest[..<end]), String(rest[end])))
                rest = rest[rest.index(after: end)...]
            } else {
                items.append((String(rest), ""))
                rest = ""
            }
        }
        self.items = items
        newline = text.contains("\r\n") ? "\r\n" : "\n"
    }

    var count: Int { items.count }

    subscript(index: Int) -> String {
        get { items[index].text }
        set { items[index].text = newValue }
    }

    func firstIndex(where predicate: (String) -> Bool) -> Int? { items.firstIndex { predicate($0.text) } }
    func lastIndex(where predicate: (String) -> Bool) -> Int? { items.lastIndex { predicate($0.text) } }
    func filter(_ predicate: (String) -> Bool) -> [String] { items.map(\.text).filter(predicate) }

    mutating func remove(at index: Int) { items.remove(at: index) }

    mutating func insert(_ line: String, at index: Int) {
        // A last line with no ending needs one before something follows it.
        if index == items.count, let last = items.indices.last, items[last].ending.isEmpty {
            items[last].ending = newline
        }
        items.insert((line, newline), at: index)
    }

    func joined() -> String { items.map { $0.text + $0.ending }.joined() }
}
