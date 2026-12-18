import XCTest
import FasihTextSupport
@testable import FasihText

/// Fasih 2.2's German, Norwegian and Turkish front ends: the cases of the original's tests/test_more_langs.py, the
/// goldens made from its scripts/{de,nb,tr}_prep.py (Tools/golden/make_goldens.sh), and the driver's `_other_prep`.
final class MoreLanguagesTests: XCTestCase {
    func check(_ fn: (String) -> String, _ cases: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (src, want) in cases {
            let got = fn(src)
            XCTAssertTrue(Golden.same(got, want), "\(src): got «\(got)», want «\(want)»", file: file, line: line)
        }
    }

    // MARK: - tests/test_more_langs.py

    /// German: numbers, years, ordinals with their endings, dates, times, money, decimals, abbreviations.
    func testGerman() {
        check(DePrep.prepare, [
            ("21", "ein und zwanzig"), ("1.250", "ein tausend zwei hundert fünfzig"), ("1999", "neunzehn hundert neun und neunzig"),
            ("2026", "zwei tausend sechs und zwanzig"), ("am 3. Oktober", "am dritten Oktober"), ("der 1. Mai", "der erste Mai"),
            ("zum 7. Mal", "zum siebten Mal"), ("der 20. Juni", "der zwanzigste Juni"), ("um 14:30 Uhr", "um vierzehn Uhr dreißig"),
            ("3,50 €", "drei Euro fünfzig"), ("3,5", "drei Komma fünf"), ("5 %", "fünf Prozent"), ("z.B.", "zum Beispiel"),
            ("1 Million", "eine Million"), ("3000000", "drei Millionen"),
            // 2.23 (932ab75): a decimal written with a point; a group of three after it stays a thousands dot
            ("Das wiegt 1.5 kg.", "Das wiegt eins Komma fünf Kilogramm."),
            ("Das kostet 1.250 Euro.", "Das kostet ein tausend zwei hundert fünfzig Euro."),
        ])
    }

    func testNorwegian() {
        check(NbPrep.prepare, [
            ("21", "tjueen"), ("105", "hundre og fem"), ("1999", "nitten nittini"), ("2026", "to tusen og tjueseks"),
            ("17. mai", "syttende mai"), ("kl. 14.30", "klokka fjorten tretti"), ("3,50 kr", "tre kroner og femti øre"),
            ("1 250", "tusen to hundre og femti"), ("f.eks.", "for eksempel"), ("5 %", "fem prosent"),
        ])
    }

    /// Turkish: numbers, ordinals by vowel harmony, a suffix after a number, percent before the number.
    func testTurkish() {
        check(TrPrep.prepare, [
            ("21", "yirmi bir"), ("1.250", "bin iki yüz elli"), ("3. sınıf", "üçüncü sınıf"), ("21. yüzyıl", "yirmi birinci yüzyıl"),
            ("2. kat", "ikinci kat"), ("6. gün", "altıncı gün"), ("2023'te", "iki bin yirmi üçte"), ("%50", "yüzde elli"),
            ("3,5", "üç virgül beş"), ("14:30", "on dört otuz"), ("12.10.2026", "on iki Ekim iki bin yirmi altı"),
        ])
    }

    // MARK: - the Python modules' own output (goldens)

    func testGoldens() throws {
        try Golden.check("de_prep.prepare.driver", DePrep.prepare)
        try Golden.check("nb_prep.prepare.driver", NbPrep.prepare)
        try Golden.check("tr_prep.prepare.driver", TrPrep.prepare)
        // 2.23: ordinals, thousands and decimals beside sentence ends
        try Golden.check("de_prep.prepare.driver.v223", DePrep.prepare)
        try Golden.check("nb_prep.prepare.driver.v223", NbPrep.prepare)
        try Golden.check("tr_prep.prepare.driver.v223", TrPrep.prepare)
        // 2.23's audit: German decimals written with a point, beside thousands dots and dates
        try Golden.check("de_prep.prepare.driver.v223_audit", DePrep.prepare)
    }

    // MARK: - where the Python raises: the text is spoken unchanged

    /// Numbers no Python list index reaches: Norwegian from 2,000 thousand millions, Turkish from a thousand thousand
    /// millions; and any number of more than 4,300 digits (int()'s limit). German numbers of any size are words.
    func testWhereThePythonRaises() throws {
        XCTAssertThrowsError(try NbPrep.prepareChecked("2 000 000 000 000"))
        XCTAssertEqual(NbPrep.prepare("Det er 2 000 000 000 000."), "Det er 2 000 000 000 000.")
        XCTAssertEqual(try NbPrep.prepareChecked("1 999 999 999 999"),
                       "nitten hundre og nittini milliarder ni hundre og nittini millioner ni hundre og nittini tusen ni hundre og nittini")
        XCTAssertThrowsError(try TrPrep.prepareChecked("1.000.000.000.000"))
        XCTAssertEqual(TrPrep.prepare("1.000.000.000.000 lira"), "1.000.000.000.000 lira")
        XCTAssertEqual(try TrPrep.prepareChecked("999.999.999.999"),
                       "dokuz yüz doksan dokuz milyar dokuz yüz doksan dokuz milyon dokuz yüz doksan dokuz bin dokuz yüz doksan dokuz")
        let long = String(repeating: "7", count: 4301) + " €"
        XCTAssertThrowsError(try DePrep.prepareChecked(long))
        XCTAssertEqual(DePrep.prepare(long), long)
        // 4,300 digits are still a number: thousand millions of thousand millions..., as the Python says them
        let words = try DePrep.prepareChecked(String(repeating: "7", count: 4300) + " €")
        XCTAssertTrue(words.hasPrefix("sieben Millionen sieben hundert sieben und siebzig tausend sieben hundert sieben und siebzig Milliarden"))
        XCTAssertTrue(words.hasSuffix(" Euro"))
        // the first match that fails leaves the whole text as it was, not only that number
        XCTAssertEqual(TrPrep.prepare("3. sınıf ve 1.000.000.000.000 TL"), "3. sınıf ve 1.000.000.000.000 TL")
    }

    /// Python's divmod by powers of ten on numbers longer than an Int.
    func testLongNumbers() throws {
        let n = try PyNatural(digits: "000123456789012345678901234567890")
        XCTAssertEqual(n.digits, "123456789012345678901234567890")
        let (q, r) = n.divmod(pow10: 9)
        XCTAssertEqual(q.digits, "123456789012345678901")
        XCTAssertEqual(r, 234_567_890)
        XCTAssertEqual(try PyNatural(digits: "٣٤٥").digits, "345")
        XCTAssertEqual(PyNatural(12).divmod(pow10: 9).0, PyNatural(0))
        XCTAssertEqual(try PyNatural(digits: "000").digits, "0")
    }

    // MARK: - the driver (_other_prep)

    /// The voice's language decides; Norwegian's no and nn are read as Bokmål; other languages are left alone.
    func testOtherPrep() {
        XCTAssertEqual(Segmentation.other("de", "21"), "ein und zwanzig")
        XCTAssertEqual(Segmentation.other("de_DE", "21"), "ein und zwanzig")
        XCTAssertEqual(Segmentation.other("nb", "21"), "tjueen")
        XCTAssertEqual(Segmentation.other("nb_NO", "21"), "tjueen")
        XCTAssertEqual(Segmentation.other("no", "21"), "tjueen")
        XCTAssertEqual(Segmentation.other("nn_NO", "21"), "tjueen")
        XCTAssertEqual(Segmentation.other("NO", "21"), "tjueen")
        XCTAssertEqual(Segmentation.other("tr_TR", "21"), "yirmi bir")
        XCTAssertEqual(Segmentation.other("ru", "21"), "21")
        XCTAssertEqual(Segmentation.other("", "21"), "21")
    }
}

/// The percent sign typed before a number is moved after it only in Arabic text; Turkish writes it first by rule.
final class PercentSignLanguageTests: XCTestCase {
    func testThePercentSignMovesOnlyInArabicText() {
        XCTAssertEqual(ArabicPipeline.percentSigns("خصم %50 اليوم"), "خصم 50% اليوم")
        XCTAssertEqual(ArabicPipeline.percentSigns("البطارية ٥٠٪"), "البطارية ٥٠%")
        XCTAssertEqual(ArabicPipeline.percentSigns("%50"), "50%", "a number alone is read as Arabic writes it")
        XCTAssertEqual(ArabicPipeline.percentSigns("İndirim %50 bugün"), "İndirim %50 bugün")
        XCTAssertEqual(TrPrep.prepare(ArabicPipeline.percentSigns("İndirim %50")), TrPrep.prepare("İndirim %50"))
    }
}
