import XCTest
@testable import FasihText

final class ArPrepTests: XCTestCase {
    func testMarkWasl() throws { try Golden.check("ar_prep.mark_wasl", ArPrep.markWasl) }
    func testPausalEnding() throws { try Golden.check("ar_prep.pausal_ending", ArPrep.pausalEnding) }
    func testLightCase() throws { try Golden.check("ar_prep.light_case", ArPrep.lightCase) }
    func testNormalize() throws { try Golden.check("ar_prep.normalize", ArPrep.normalize) }
}
