import FasihKit
import Foundation
import PDFKit
#if os(macOS)
import AppKit
#endif

/// The text of a book or document for Convert to Audio (Fasih 2.2's `book_text`): plain text (UTF-8, UTF-16 or Windows
/// Arabic), Word (.docx), OpenDocument (.odt), EPUB, FictionBook (.fb2), web pages, Markdown, RTF and PDF, and on Mac
/// old Word files (.doc). The system's readers are used for PDF (PDFKit) and old Word files; the others are read here,
/// the same way on iPhone, iPad and Mac. Paragraphs come out on lines of their own, with at most one empty line
/// between them.
public enum DocumentText {
    /// Why a document could not be read.
    public enum ReadError: Error, Equatable {
        /// Not a kind of file Fasih reads.
        case unsupported
        /// Damaged, or not what its name says.
        case damaged
        /// A PDF locked with a password.
        case locked
        /// Nothing in it to read (a scanned PDF, an empty file).
        case noText
    }

    /// The file name extensions read, lowercase.
    public static var fileExtensions: [String] {
        var e = ["txt", "text", "md", "markdown", "csv", "docx", "odt", "epub", "fb2", "html", "htm", "xhtml", "rtf", "pdf"]
        #if os(macOS)
        e.append("doc")
        #endif
        return e
    }

    /// The text of the file at `url`, ready to be cut into pieces.
    public static func read(_ url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        let text: String
        do {
            switch ext {
            case "docx": text = try docx(ZipArchive(url: url))
            case "odt": text = try odt(ZipArchive(url: url))
            case "epub": text = try epub(ZipArchive(url: url))
            case "fb2": text = fb2(try Data(contentsOf: url))
            case "html", "htm", "xhtml": text = html(decode(try Data(contentsOf: url)))
            case "rtf": text = try rtf(Data(contentsOf: url))
            case "md", "markdown": text = markdown(decode(try Data(contentsOf: url)))
            case "pdf": text = try pdf(url)
            #if os(macOS)
            case "doc": text = try attributed(Data(contentsOf: url), type: .docFormat)
            #endif
            default:
                let data = try Data(contentsOf: url)
                guard isText(data) else { throw ReadError.unsupported }
                text = decode(data)
            }
        } catch is ZipArchive.ZipError {
            throw ReadError.damaged
        }
        let tidy = normalize(text)
        guard !tidy.isEmpty else { throw ReadError.noText }
        return tidy
    }

    /// `read`'s last step: Windows and old Mac line ends, no-break spaces, spaces at line ends, and at most one empty
    /// line in a row.
    public static func normalize(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{FFFC}", with: "")
        t = t.replacingOccurrences(of: "[ \\t]+\\n", with: "\n", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - plain text

    /// `_decode`: UTF-8 (with or without its mark), UTF-16 with a byte order mark, else Windows Arabic (cp1256).
    public static func decode(_ raw: Data) -> String {
        if raw.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: raw.dropFirst(3), as: UTF8.self) }
        if raw.starts(with: [0xFF, 0xFE]), let s = String(data: raw.dropFirst(2), encoding: .utf16LittleEndian) { return s }
        if raw.starts(with: [0xFE, 0xFF]), let s = String(data: raw.dropFirst(2), encoding: .utf16BigEndian) { return s }
        if let s = String(data: raw, encoding: .utf8) { return s }
        if let s = String(data: raw, encoding: windowsArabic) { return s }
        return String(decoding: raw, as: UTF8.self)
    }

    static let windowsArabic = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)))

    /// Whether a file of an unknown kind looks like text: a byte order mark, or no NUL in its first 4 KB.
    static func isText(_ data: Data) -> Bool {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return true }
        return !data.prefix(4096).contains(0)
    }

    // MARK: - word processors

    /// Word (.docx): the text of `word/document.xml`, paragraph by paragraph. Only the text of runs counts (`w:t`), so
    /// the codes of Word's fields (TOC, PAGEREF, HYPERLINK: `w:instrText`) and deleted text (`w:delText`,
    /// `w:delInstrText`) are left out, as are text moved away in tracked changes and the old-style copy of text boxes
    /// (`mc:Fallback`), which repeats the text.
    static func docx(_ zip: ZipArchive) throws -> String {
        guard let xml = try zip.contents(ofPath: "word/document.xml") else { throw ReadError.damaged }
        var m = MarkupText()
        m.collapse = false
        m.blocks = ["w:p"]
        m.textOnlyIn = ["w:t"]
        // w:tabs holds a paragraph's tab stops (w:tab elements too), not tab characters
        m.skipped = ["w:instrText", "w:delText", "w:delInstrText", "w:moveFrom", "mc:Fallback", "w:tabs"]
        m.tabs = ["w:tab", "w:ptab"]
        m.breaks = ["w:br", "w:cr"]
        return m.text(String(decoding: xml, as: UTF8.self))
    }

    /// OpenDocument (.odt): `content.xml`, paragraphs and headings, without comments or tracked deletions.
    static func odt(_ zip: ZipArchive) throws -> String {
        guard let xml = try zip.contents(ofPath: "content.xml") else { throw ReadError.damaged }
        var m = MarkupText()
        m.blocks = ["text:p", "text:h"]
        m.skipped = ["office:annotation", "text:tracked-changes", "office:automatic-styles", "office:font-face-decls"]
        m.tabs = ["text:tab"]
        m.breaks = ["text:line-break"]
        m.spaces = ("text:s", "text:c")
        return m.text(String(decoding: xml, as: UTF8.self))
    }

    /// RTF (`RTFText`): Unicode characters, the code page of the document or of the font (Windows Arabic), and fields'
    /// results without their codes.
    static func rtf(_ data: Data) throws -> String {
        guard data.starts(with: Array("{\\rtf".utf8)) else { throw ReadError.damaged }
        return RTFText.text(data)
    }

    #if os(macOS)
    /// An old Word file (.doc), by the system's reader on Mac.
    static func attributed(_ data: Data, type: NSAttributedString.DocumentType) throws -> String {
        do {
            return try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil).string
        } catch {
            throw ReadError.damaged
        }
    }
    #endif

    // MARK: - web pages and books

    /// A web page or an e-book chapter (`html_text`): paragraphs and other blocks on lines of their own, scripts,
    /// styles and the head left out, white space as a browser shows it.
    public static func html(_ source: String) -> String {
        var m = MarkupText()
        m.ignoreCase = true
        m.blockStarts = true
        m.blocks = ["p", "div", "li", "h1", "h2", "h3", "h4", "h5", "h6", "tr", "blockquote", "section", "article", "title",
                    "dt", "dd", "pre", "table", "ul", "ol", "figcaption", "header", "footer", "aside", "nav", "main",
                    "figure", "caption", "td", "th", "address", "dl", "body"]
        m.breaks = ["br", "hr"]
        m.skipped = ["head", "noscript", "template", "svg", "math"]
        m.raw = ["script", "style"]
        m.resets = ["body"]
        m.preformatted = ["pre", "textarea"]
        return m.text(source)
    }

    /// EPUB: the chapters in the order of the book's spine (`epub_text`), a blank line between them.
    static func epub(_ zip: ZipArchive) throws -> String {
        guard let container = try zip.contents(ofPath: "META-INF/container.xml"),
              let opfPath = MarkupText.tags("rootfile", in: String(decoding: container, as: UTF8.self)).first?["full-path"],
              let opfData = try zip.contents(ofPath: opfPath) else { throw ReadError.damaged }
        let opf = String(decoding: opfData, as: UTF8.self)
        let base = (opfPath as NSString).deletingLastPathComponent
        var hrefs: [String: String] = [:]
        for item in MarkupText.tags("item", in: opf) {
            if let id = item["id"], let href = item["href"] { hrefs[id] = href }
        }
        var parts: [String] = []
        for ref in MarkupText.tags("itemref", in: opf) {
            guard let id = ref["idref"], let href = hrefs[id] else { continue }
            let file = String(href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            let path = resolve(file.removingPercentEncoding ?? file, against: base)
            guard let data = try zip.contents(ofPath: path) else { continue }
            parts.append(html(decode(data)))
        }
        return parts.joined(separator: "\n\n")
    }

    /// A path inside an archive, relative to `base`, with `.` and `..` resolved (`posixpath.normpath`).
    static func resolve(_ path: String, against base: String) -> String {
        var parts: [Substring] = path.hasPrefix("/") ? [] : base.split(separator: "/")
        for p in path.split(separator: "/") {
            if p == "." || p.isEmpty { continue }
            if p == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(p)
        }
        return parts.joined(separator: "/")
    }

    /// FictionBook (.fb2): the body's paragraphs, titles and verses, in the encoding its XML declaration names; the
    /// pictures and the description (genres, ids, the program that made it) are left out.
    static func fb2(_ raw: Data) -> String {
        var source: String?
        let head = String(decoding: raw.prefix(200), as: UTF8.self)
        if let r = head.range(of: #"encoding=["']([^"']+)["']"#, options: .regularExpression) {
            let name = head[r].dropFirst("encoding=".count + 1).dropLast()
            let cf = CFStringConvertIANACharSetNameToEncoding(String(name) as CFString)
            if cf != kCFStringEncodingInvalidId {
                source = String(data: raw, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf)))
            }
        }
        var m = MarkupText()
        m.blocks = ["p", "title", "subtitle", "v", "stanza", "epigraph", "text-author", "section", "cite", "poem"]
        m.skipped = ["binary", "description"]
        return m.text(source ?? decode(raw))
    }

    /// Markdown (Fasih 2.2's rules): headings' marks, pictures and links' addresses, emphasis marks; also quotes'
    /// marks and list bullets, which would be read as symbols.
    static func markdown(_ source: String) -> String {
        var t = source
        let rules: [(String, String)] = [
            (#"(?m)^[ \t]{0,3}#{1,6}[ \t]*"#, ""),
            (#"(?m)^[ \t]{0,3}>[ \t]?"#, ""),
            (#"(?m)^([ \t]*)[-+*][ \t]+"#, "$1"),
            (#"!\[[^\]]*\]\([^)]*\)"#, ""),
            (#"\[([^\]]*)\]\([^)]*\)"#, "$1"),
            (#"[*_`]{1,3}"#, ""),
        ]
        for (pattern, template) in rules {
            t = t.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return t
    }

    // MARK: - PDF

    /// A PDF's text, page by page, by PDFKit. A PDF keeps lines, not paragraphs: lines are joined into paragraphs again
    /// (`PDFParagraphs`), so a pause comes at the end of a paragraph, not of every line.
    static func pdf(_ url: URL) throws -> String {
        guard let doc = PDFDocument(url: url) else { throw ReadError.damaged }
        if doc.isLocked { throw ReadError.locked }
        var pages: [String] = []
        for i in 0..<doc.pageCount {
            autoreleasepool {
                if let s = doc.page(at: i)?.string { pages.append(s) }
            }
        }
        return PDFParagraphs.join(pages)
    }
}

/// A PDF's lines joined into paragraphs: a line goes on with the next one unless it ends a sentence and is clearly
/// shorter than the page's lines, or an empty line follows; a word hyphenated at a line's end is joined again, a
/// paragraph goes on across a page break unless it ended a sentence, and page numbers (a page's first or last line,
/// digits alone) are left out.
enum PDFParagraphs {
    static func join(_ pages: [String]) -> String {
        var paragraphs: [String] = []
        var cur = ""
        func endsSentence(_ s: String) -> Bool { s.last.map { ".!?؟:\"”»)".contains($0) } ?? false }
        for page in pages {
            var lines = page.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            // empty lines at a page's edges are no paragraph breaks; page numbers are dropped
            while lines.first?.isEmpty == true { lines.removeFirst() }
            while lines.last?.isEmpty == true { lines.removeLast() }
            if let first = lines.first, isPageNumber(first) { lines.removeFirst() }
            if let last = lines.last, isPageNumber(last) { lines.removeLast() }
            let lengths = lines.filter { !$0.isEmpty }.map(\.count).sorted()
            // the length of a full line: the page's longer lines
            let full = lengths.isEmpty ? 0 : lengths[lengths.count * 3 / 4]
            for line in lines {
                if line.isEmpty {
                    if !cur.isEmpty { paragraphs.append(cur); cur = "" }
                    continue
                }
                if cur.isEmpty {
                    cur = line
                } else if cur.hasSuffix("-"), let last = cur.dropLast().last, last.isLetter, line.first?.isLowercase == true {
                    cur = String(cur.dropLast()) + line
                } else {
                    cur += " " + line
                }
                if Double(line.count) < Double(full) * 0.8, endsSentence(line) {
                    paragraphs.append(cur)
                    cur = ""
                }
            }
            if !cur.isEmpty, endsSentence(cur) {
                paragraphs.append(cur)
                cur = ""
            }
        }
        if !cur.isEmpty { paragraphs.append(cur) }
        return paragraphs.joined(separator: "\n")
    }

    /// "12", "- 12 -", "١٢": a page number alone on its line.
    static func isPageNumber(_ line: String) -> Bool {
        let core = line.trimmingCharacters(in: CharacterSet(charactersIn: "-–— ."))
        return !core.isEmpty && core.count <= 5 && core.allSatisfy(\.isNumber)
    }
}
