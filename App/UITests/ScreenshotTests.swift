import XCTest

/// Saves a screenshot of every tab, in English and Arabic, for review.
final class ScreenshotTests: XCTestCase {
    static let out = ProcessInfo.processInfo.environment["FASIH_SCREENSHOTS"] ?? NSTemporaryDirectory()

    func shoot(language: String) {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar_SA" : "en_US"]
        app.launch()
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 10))
        for i in 0..<tabs.count {
            tabs.element(boundBy: i).tap()
            sleep(1)
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try? png.write(to: URL(fileURLWithPath: "\(Self.out)/\(language)-\(i).png"))
        }
    }

    func testEnglish() { shoot(language: "en") }
    func testArabic() { shoot(language: "ar") }
}
