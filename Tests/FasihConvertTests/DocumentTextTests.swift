import CoreText
@testable import FasihConvert
import FasihKit
import Foundation
import XCTest

/// The readers, each on a small document of its kind made here.
final class DocumentTextTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-documents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func file(_ name: String, _ data: Data) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func zip(_ name: String, _ entries: [(String, String)]) throws -> URL {
        let url = dir.appendingPathComponent(name)
        let z = try ZipWriter(url: url)
        for (path, text) in entries { try z.addData(Data(text.utf8), as: path) }
        try z.finish()
        return url
    }

    // MARK: - plain text

    let arabic = "السلام عليكم ورحمة الله.\nمرحبا بكم في فصيح."

    func testPlainTextEncodings() throws {
        let utf8 = try file("a.txt", Data(arabic.utf8))
        XCTAssertEqual(try DocumentText.read(utf8), arabic)
        let bom = try file("b.txt", Data([0xEF, 0xBB, 0xBF]) + Data(arabic.utf8))
        XCTAssertEqual(try DocumentText.read(bom), arabic)
        let le = try file("c.txt", Data([0xFF, 0xFE]) + arabic.data(using: .utf16LittleEndian)!)
        XCTAssertEqual(try DocumentText.read(le), arabic)
        let be = try file("d.txt", Data([0xFE, 0xFF]) + arabic.data(using: .utf16BigEndian)!)
        XCTAssertEqual(try DocumentText.read(be), arabic)
        // Windows Arabic: not UTF-8, so read as cp1256
        let cp = try XCTUnwrap(arabic.data(using: DocumentText.windowsArabic))
        XCTAssertNil(String(data: cp, encoding: .utf8))
        XCTAssertEqual(try DocumentText.read(file("e.txt", cp)), arabic)
    }

    func testNormalization() {
        XCTAssertEqual(DocumentText.normalize("  a\r\nb\rc  \t\n\n\n\n\nd\u{00A0}e \n"), "a\nb\nc\n\nd e")
    }

    func testUnknownKinds() throws {
        // text with another extension is read; a binary file is not
        XCTAssertEqual(try DocumentText.read(file("notes.log", Data("hello\nworld".utf8))), "hello\nworld")
        XCTAssertThrowsError(try DocumentText.read(file("x.bin", Data([0x00, 0x01, 0x02, 0xFF])))) {
            XCTAssertEqual($0 as? DocumentText.ReadError, .unsupported)
        }
        XCTAssertThrowsError(try DocumentText.read(file("empty.txt", Data(" \n ".utf8)))) {
            XCTAssertEqual($0 as? DocumentText.ReadError, .noText)
        }
        XCTAssertThrowsError(try DocumentText.read(file("broken.docx", Data("not a zip".utf8)))) {
            XCTAssertEqual($0 as? DocumentText.ReadError, .damaged)
        }
        XCTAssertThrowsError(try DocumentText.read(zip("other.docx", [("hello.txt", "hi")]))) {
            XCTAssertEqual($0 as? DocumentText.ReadError, .damaged)
        }
    }

    // MARK: - Word

    func testDocx() throws {
        let body = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
        xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006">
        <w:body>
        <w:p><w:pPr><w:tabs><w:tab w:val="left" w:pos="720"/></w:tabs></w:pPr>\
        <w:r><w:t>الفصل</w:t></w:r><w:r><w:tab/><w:t xml:space="preserve">الأول </w:t></w:r></w:p>
        <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> TOC \\o "1-3" \\h </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>المحتويات</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>
        <w:p><w:r><w:t>Tom &amp; Jerry &#1575;&#x644;</w:t></w:r><w:del w:id="1"><w:r><w:delText>محذوف</w:delText></w:r></w:del>\
        <w:r><w:br/><w:t>سطر ثان</w:t></w:r></w:p>
        <w:p><w:r><mc:AlternateContent><mc:Choice Requires="wps"><w:drawing><w:txbxContent><w:p><w:r><w:t>مربع نص</w:t></w:r></w:p>\
        </w:txbxContent></w:drawing></mc:Choice><mc:Fallback><w:pict><w:txbxContent><w:p><w:r><w:t>مربع نص</w:t></w:r></w:p>\
        </w:txbxContent></w:pict></mc:Fallback></mc:AlternateContent></w:r></w:p>
        <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:del w:id="2"><w:r><w:delInstrText> PAGE </w:delInstrText></w:r></w:del>\
        <w:r><w:t>النهاية</w:t></w:r><w:r><w:drawing><wp:posOffset>12345</wp:posOffset></w:drawing></w:r></w:p>
        </w:body></w:document>
        """
        let url = try zip("book.docx", [("[Content_Types].xml", "<Types/>"), ("word/document.xml", body)])
        XCTAssertEqual(try DocumentText.read(url), """
        الفصل\tالأول
        المحتويات
        Tom & Jerry ال
        سطر ثان
        مربع نص
        النهاية
        """)
    }

    // MARK: - OpenDocument

    func testOdt() throws {
        let content = """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">
        <office:automatic-styles><style:style style:name="P1">ignored</style:style></office:automatic-styles>
        <office:body><office:text>
        <text:tracked-changes><text:changed-region><text:deletion><text:p>محذوف</text:p></text:deletion></text:changed-region></text:tracked-changes>
        <text:h text:outline-level="1">عنوان</text:h>
        <text:p>كلمة<text:s text:c="3"/>كلمة<text:tab/>بعد<text:line-break/>سطر
          يتابع</text:p>
        <text:p>نص<office:annotation><text:p>تعليق</text:p></office:annotation> و &lt;رمز&gt;</text:p>
        </office:text></office:body></office:document-content>
        """
        let url = try zip("doc.odt", [("mimetype", "application/vnd.oasis.opendocument.text"), ("content.xml", content)])
        XCTAssertEqual(try DocumentText.read(url), "عنوان\nكلمة   كلمة\tبعد\nسطر يتابع\nنص و <رمز>")
    }

    // MARK: - web pages, EPUB, FictionBook, Markdown

    func testHTML() throws {
        let page = """
        <!DOCTYPE html><html><head><title>عنوان الصفحة</title><style>p { color: red; }</style>
        <script>if (a < b) { document.write("<p>no</p>"); }</script></head>
        <body><!-- a comment --><h1>العنوان</h1>
        <p>فقرة
           على سطرين،&nbsp;مع&mdash;رموز &amp; <b>خط</b> <i>مائل</i>.</p>
        <ul><li>أول</li><li>ثان</li></ul><pre>سطر  1
        سطر  2</pre><noscript>لا</noscript>a &lt; b<br>z</body></html>
        """
        let url = try file("page.html", Data(page.utf8))
        XCTAssertEqual(try DocumentText.read(url), """
        العنوان
        فقرة على سطرين، مع—رموز & خط مائل.
        أول
        ثان
        سطر  1
        سطر  2
        a < b
        z
        """)
        // a head that is never closed ends at the body
        XCTAssertEqual(DocumentText.normalize(DocumentText.html("<html><head><title>x</title><body><p>نص</p></body>")), "نص")
    }

    func testEPUB() throws {
        let container = """
        <?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """
        let opf = """
        <?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0">
        <manifest>
        <item id="c1" href="Text/one.xhtml" media-type="application/xhtml+xml"/>
        <item href="Text/two%20b.xhtml#start" id="c2" media-type="application/xhtml+xml"/>
        <item id="css" href="style.css" media-type="text/css"/>
        </manifest>
        <spine><itemref idref="c2"/><itemref idref="c1"/><itemref idref="missing"/></spine></package>
        """
        let one = """
        <?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>One</title></head>
        <body><h2>الفصل الأول</h2><p>نص الفصل&#160;الأول.</p></body></html>
        """
        let two = "<html><body><h2>المقدمة</h2><p>قبل كل شيء.</p></body></html>"
        let url = try zip("book.epub", [("mimetype", "application/epub+zip"), ("META-INF/container.xml", container),
                                        ("OEBPS/content.opf", opf), ("OEBPS/Text/one.xhtml", one),
                                        ("OEBPS/Text/two b.xhtml", two), ("OEBPS/style.css", "p {}")])
        XCTAssertEqual(try DocumentText.read(url), "المقدمة\nقبل كل شيء.\n\nالفصل الأول\nنص الفصل الأول.")
        XCTAssertEqual(DocumentText.resolve("../Text/./a.xhtml", against: "OEBPS/Misc"), "OEBPS/Text/a.xhtml")
    }

    func testFB2() throws {
        let xml = """
        <?xml version="1.0" encoding="windows-1256"?>
        <FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0">
        <description><title-info><genre>prose</genre><author><first-name>كاتب</first-name></author></title-info></description>
        <body><title><p>العنوان</p></title><section><p>الفقرة الأولى.</p><empty-line/><p>الثانية
        تتابع.</p><poem><stanza><v>بيت شعر</v></stanza></poem></section></body>
        <binary id="cover.jpg" content-type="image/jpeg">AAAA</binary></FictionBook>
        """
        let data = try XCTUnwrap(xml.data(using: DocumentText.windowsArabic))
        XCTAssertEqual(try DocumentText.read(file("book.fb2", data)), "العنوان\nالفقرة الأولى.\nالثانية تتابع.\nبيت شعر")
    }

    func testMarkdown() throws {
        let md = """
        # العنوان
        نص **غامق** و _مائل_ و `رمز`.
        ![صورة](a.png) [رابط](https://example.com)
        > اقتباس
        - بند أول
          * بند ثان
        """
        XCTAssertEqual(try DocumentText.read(file("notes.md", Data(md.utf8))), """
        العنوان
        نص غامق و مائل و رمز.
         رابط
        اقتباس
        بند أول
          بند ثان
        """)
    }

    // MARK: - RTF and PDF

    func testRTF() throws {
        // Windows Arabic bytes (\'hh in code page 1256), \uN with its fallback, a field's result without its code
        let rtf = #"""
        {\rtf1\ansi\ansicpg1256\deff0{\fonttbl{\f0\fnil\fcharset178 Arial;}}{\info{\title Ignored}}
        \f0\'c7\'e1\'d3\'e1\'c7\'e3 \u1593?\u1604?\u1610?\u1603?\u1605?\par
        {\field{\*\fldinst{HYPERLINK "https://example.com"}}{\fldrslt{link}}} done\par
        Line\tab Tab\par\pard {\*\generator Riched20;}\\ \{x\}}
        """#
        XCTAssertEqual(try DocumentText.read(file("doc.rtf", Data(rtf.utf8))), "السلام عليكم\nlink done\nLine\tTab\n\\ {x}")
        // WordPad on a Western Windows: the document's code page is 1252, the Arabic font's 1256
        let wordpad = #"{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0\fnil\fcharset0 Calibri;}{\f1\fnil\fcharset178 Arial;}}"#
            + #"\f0 Caf\'e9 \f1\'e3\'d1\'cd\'c8\'c7\f0  end\par}"#
        XCTAssertEqual(try DocumentText.read(file("wordpad.rtf", Data(wordpad.utf8))), "Café مرحبا end")
        XCTAssertThrowsError(try DocumentText.read(file("fake.rtf", Data("plain".utf8))))
    }

    func testPDF() throws {
        let url = dir.appendingPathComponent("doc.pdf")
        let line = "This is a long line of text that fills the width of the page in this document,"
        let pages = [
            [line, line, "and the paragraph ends here.", "", "A new paragraph starts with a hyphen-", "ated word, and goes on to the next page", "12"],
            [line, "and ends on the second page.", "- 13 -"],
        ]
        try Self.makePDF(pages, at: url)
        XCTAssertEqual(try DocumentText.read(url), """
        \(line) \(line) and the paragraph ends here.
        A new paragraph starts with a hyphenated word, and goes on to the next page \(line) and ends on the second page.
        """)
    }

    func testPDFParagraphs() {
        XCTAssertEqual(PDFParagraphs.join(["a long line of the page\nended.\n\nnext"]), "a long line of the page ended.\nnext")
        XCTAssertTrue(PDFParagraphs.isPageNumber("١٢"))
        XCTAssertFalse(PDFParagraphs.isPageNumber("2024 was a year"))
    }

    /// A PDF with one line of text per entry, as a PDF holds them.
    static func makePDF(_ pages: [[String]], at url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        for lines in pages {
            ctx.beginPDFPage(nil)
            var y = 740.0
            for text in lines {
                if !text.isEmpty {
                    let s = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                    let ct = CTLineCreateWithAttributedString(s)
                    ctx.textPosition = CGPoint(x: 40, y: y)
                    CTLineDraw(ct, ctx)
                }
                y -= 30
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    #if os(macOS)
    func testOldWordOnMac() throws {
        let attributed = NSAttributedString(string: "مرحبا\nWorld")
        let data = try attributed.data(from: NSRange(location: 0, length: attributed.length),
                                       documentAttributes: [.documentType: NSAttributedString.DocumentType.docFormat])
        XCTAssertEqual(try DocumentText.read(file("old.doc", data)), "مرحبا\nWorld")
    }
    #endif

    func testExtensions() {
        for e in ["txt", "docx", "odt", "rtf", "html", "md", "epub", "fb2", "pdf"] {
            XCTAssertTrue(DocumentText.fileExtensions.contains(e), e)
        }
    }
}
