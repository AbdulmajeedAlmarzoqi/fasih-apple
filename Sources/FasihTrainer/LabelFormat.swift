import FasihTextSupport
import Foundation

/// The fields of the language's full-context labels, from its labelling.xml <format> (the original's
/// scripts/labels.py field_layout and make_parser): each field with the text on its left and right.
public struct LabelFormat: Sendable {
    public struct Field: Sendable, Equatable {
        public var name: String
        public var left: String
        public var right: String
    }

    public let fields: [Field]
    private let parser: PyRegex

    public init(labelling: URL) throws {
        let items = try FormatItems.read(labelling)
        var fields: [Field] = []
        for (i, item) in items.enumerated() {
            guard case .feature(let name) = item else { continue }
            var left = "", right = ""
            if i > 0, case .text(let t) = items[i - 1] { left = t }
            if i + 1 < items.count, case .text(let t) = items[i + 1] { right = t }
            fields.append(Field(name: name, left: left, right: right))
        }
        self.init(fields: fields)
    }

    /// The fields as a voice's layout.txt lists them (name, left and right text, tab-separated).
    public init(layout: URL) throws {
        let fields = try String(contentsOf: layout, encoding: .utf8).split(separator: "\n").compactMap { line -> Field? in
            guard !line.pyStrip().isEmpty else { return nil }
            let t = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) + ["", "", ""]
            return Field(name: t[0], left: t[1], right: t[2])
        }
        self.init(fields: fields)
    }

    public init(fields: [Field]) {
        self.fields = fields
        var pattern = "^"
        for f in fields {
            if pattern == "^" && !f.left.isEmpty { pattern += NSRegularExpression.escapedPattern(for: f.left) }
            pattern += "(.*?)"
            if !f.right.isEmpty { pattern += NSRegularExpression.escapedPattern(for: f.right) }
        }
        parser = PyRegex(pattern + "$")
    }

    public func index(of name: String) -> Int? { fields.firstIndex { $0.name == name } }

    /// The values of every field of a label, in field order.
    public func parse(_ label: String) -> [String]? {
        guard let m = parser.match(label) else { return nil }
        return (1...fields.count).map { m.group($0) ?? "" }
    }

    /// read_lab: (start, end, label) per line; start and end are nil when the line has only the label.
    public static func readLab(_ url: URL) throws -> [(start: Int?, end: Int?, label: String)] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { line in
            let p = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
            guard let last = p.last else { return nil }
            if p.count >= 3 { return (Int(p[0]), Int(p[1]), String(last)) }
            return (nil, nil, String(last))
        }
    }
}

/// The <format> element's text and features in document order, stripped as ElementTree's .text/.tail.strip().
private enum FormatItem { case text(String), feature(String) }

private final class FormatItems: NSObject, XMLParserDelegate {
    var items: [FormatItem] = []
    var inFormat = false, depth = 0
    var pending = ""

    static func read(_ url: URL) throws -> [FormatItem] {
        let reader = FormatItems()
        guard let p = XMLParser(contentsOf: url) else { throw CocoaError(.fileReadCorruptFile) }
        p.delegate = reader
        guard p.parse() else { throw p.parserError ?? CocoaError(.fileReadCorruptFile) }
        return reader.items
    }

    func flush() {
        let t = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { items.append(.text(t)) }
        pending = ""
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "format" && !inFormat { inFormat = true; depth = 0; pending = ""; return }
        guard inFormat else { return }
        depth += 1
        if depth == 1 {
            flush()
            items.append(.feature(attributes["name"] ?? ""))
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard inFormat else { return }
        if depth == 0 && name == "format" { flush(); inFormat = false; return }
        depth -= 1
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inFormat && depth == 0 { pending += string }
    }
}
