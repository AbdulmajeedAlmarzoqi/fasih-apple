import XCTest
@testable import FasihText

final class FrPrepTests: XCTestCase {
    func testPrepare() throws { try Golden.check("fr_prep.prepare", FrPrep.prepare) }

    func testNumbers() {
        XCTAssertEqual(FrPrep.numberWords(71), "soixante et onze")
        XCTAssertEqual(FrPrep.numberWords(80), "quatre-vingts")
        XCTAssertEqual(FrPrep.numberWords(200_000), "deux cent mille")
    }
}
