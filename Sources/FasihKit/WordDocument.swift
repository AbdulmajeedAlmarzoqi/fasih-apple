import Foundation

/// The text of a Word (.docx) file, as the add-on's Diacritize window reads it (`_read_text_file` in
/// globalPlugins/fasihVoices.py): paragraphs as lines, tabs as tabs, no markup.
public enum WordDocument {
    /// The deleted text of tracked changes, and the codes of Word's fields (TOC, PAGEREF, PAGE, HYPERLINK...): not the
    /// document's text (Fasih 2.2, upstream 7079e59; a table of contents was read as "TOC \o 1-3 \h", and page numbers
    /// as "PAGE"). Only a field's result is text.
    static let notText = try! NSRegularExpression(pattern: #"<w:(delText|delInstrText|instrText)\b[^>]*>.*?</w:\1>"#,
                                                  options: [.dotMatchesLineSeparators])

    /// The text of a .docx file's word/document.xml.
    public static func text(contentsOf url: URL) throws -> String {
        guard let xmlData = try ZipArchive(url: url).contents(ofPath: "word/document.xml") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return text(ofDocumentXML: String(decoding: xmlData, as: UTF8.self))
    }

    /// The text of word/document.xml.
    public static func text(ofDocumentXML input: String) -> String {
        var xml = notText.stringByReplacingMatches(in: input, range: NSRange(input.startIndex..., in: input), withTemplate: "")
        xml = xml.replacingOccurrences(of: "</w:p>", with: "\n")
        xml = xml.replacingOccurrences(of: "<w:tab/>", with: "\t")
        xml = xml.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return unescapeXML(xml)
    }

    /// XML's character references and the five named entities.
    public static func unescapeXML(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
        // numeric references
        let rx = try! NSRegularExpression(pattern: "&#(x?)([0-9A-Fa-f]+);")
        let ns = out as NSString
        var result = ""
        var last = 0
        for m in rx.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let hex = ns.substring(with: m.range(at: 1)) == "x"
            let num = ns.substring(with: m.range(at: 2))
            if let v = UInt32(num, radix: hex ? 16 : 10), let sc = Unicode.Scalar(v) { result.unicodeScalars.append(sc) }
            last = NSMaxRange(m.range)
        }
        result += ns.substring(from: last)
        out = result.replacingOccurrences(of: "&amp;", with: "&")
        return out
    }
}
