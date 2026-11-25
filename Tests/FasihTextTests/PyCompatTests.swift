import XCTest
@testable import FasihTextSupport

final class PyCompatTests: XCTestCase {
    func testWordClassExcludesHarakat() {
        // Python: \w does not match U+064E (fatha); ICU's would
        XCTAssertNil(re("\\w").fullmatch("\u{064E}"))
        XCTAssertNotNil(re("\\w").fullmatch("ب"))
        // \b between a letter and a following haraka: Python sees a boundary there
        XCTAssertEqual(re("\\b").finditer("بَ").count, 2)
    }

    func testCodePointPositions() {
        let m = re("ك").search("مَكتب")!
        XCTAssertEqual(m.start(), 2)
        XCTAssertEqual(m.end(), 3)
        let e = re("x").search("😀x")!
        XCTAssertEqual(e.start(), 1)
    }

    func testTemplates() {
        XCTAssertEqual(re("(a)(b)").sub("\\2\\1", "ab ab"), "ba ba")
        XCTAssertEqual(re("(?P<x>a)").sub("[\\g<x>]", "a"), "[a]")
        XCTAssertEqual(re("a").sub("$", "a"), "$")
        XCTAssertEqual(re("(a)|(b)").sub("<\\2>", "ab"), "<><b>")
    }

    func testClassLiterals() {
        XCTAssertNotNil(re("[[]").search("["))
        XCTAssertNotNil(re("[&]").search("&"))
        XCTAssertNotNil(re("a{").search("a{"))
        XCTAssertNotNil(re("x{2}").fullmatch("xx"))
        XCTAssertNotNil(re("[^]a]").fullmatch("b"))
        XCTAssertNotNil(re("[]a]").fullmatch("]"))
    }

    func testFullmatchBacktracks() {
        XCTAssertNotNil(re("a|ab").fullmatch("ab"))
    }

    func testSplitAndStrip() {
        XCTAssertEqual(re("(,)").split("a,b"), ["a", ",", "b"])
        XCTAssertEqual("  بَ ".pyStrip, "بَ")
        XCTAssertEqual("مَكتب".pyLen, 5)
        XCTAssertEqual("مَكتب".py(1, 3), "\u{064E}ك")
        XCTAssertEqual("a b  c".pySplit, ["a", "b", "c"])
        XCTAssertEqual("a,,b".pySplit(","), ["a", "", "b"])
    }

    func testDotIsUnixLines() {
        XCTAssertNotNil(re("a.b").search("a\u{2028}b"))
        XCTAssertNil(re("a.b").search("a\nb"))
    }
}
