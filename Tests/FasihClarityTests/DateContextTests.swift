import FasihClarity
import XCTest

/// _gen_day in Fasih 3.2. Only the complete preceding word determines case.
final class DateContextTests: XCTestCase {
    func testDateContextAcrossScriptsAndHarakat() {
        for (text, expected) in [
            ("بِتَارِيخِ 25/3/2026", "بِتَارِيخِ الخامس والعشرين من مارس ألفين وستة وعشرين"),
            ("وَفِي 25-3-1446هـ", "وَفِي الخامس والعشرين من ربيع الأول ألف وأربعمئة وستة وأربعين هجري"),
            ("30 مايو 2026", "الثلاثون من مايو ألفين وستة وعشرين"),
            ("موعدنا يوم 25/3/2026", "موعدنا يوم الخامس والعشرين من مارس ألفين وستة وعشرين"),
            ("بيفِي 25/3/2026", "بيفِي الخامس والعشرون من مارس ألفين وستة وعشرين"),
            ("موعدنا في: 25/3/2026", "موعدنا في: الخامس والعشرون من مارس ألفين وستة وعشرين"),
            ("👋 في 25/3/2026", "👋 في الخامس والعشرين من مارس ألفين وستة وعشرين"),
        ] {
            XCTAssertEqual(ArabicTextNormalizer.normalize(text), expected)
        }
    }

    func testEachDateUsesItsOwnPrecedingWord() {
        let list = String(repeating: "في 25/3/2026، 25/3/2026؛ ", count: 500)
        let output = ArabicTextNormalizer.normalize(list)
        XCTAssertEqual(output.components(separatedBy: "الخامس والعشرين من مارس").count, 501)
        XCTAssertEqual(output.components(separatedBy: "الخامس والعشرون من مارس").count, 501)
    }
}
