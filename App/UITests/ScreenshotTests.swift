import XCTest

/// Saves screenshots of every screen, in English and Arabic, for review: each section (top and
/// scrolled), the VoiceOver guide and the dictionary's Add Entry sheet. Works with the tab bar
/// on iPhone and the tab bar or sidebar on iPad.
final class ScreenshotTests: XCTestCase {
    static let out = ProcessInfo.processInfo.environment["FASIH_SCREENSHOTS"] ?? NSTemporaryDirectory()
    static let sections = [
        "en": ["Listen", "Voices", "Diacritize", "Dictionary", "Settings"],
        "ar": ["استماع", "الأصوات", "تشكيل", "القاموس", "الإعدادات"],
    ]
    var language = "en"

    func save(_ name: String) {
        sleep(1)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: "\(Self.out)/\(language)-\(name).png"))
    }

    func scrollDown(_ app: XCUIApplication) {
        let scroll = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.scrollViews.firstMatch
        if scroll.exists { scroll.swipeUp(); scroll.swipeUp() }
    }

    func open(_ app: XCUIApplication, section i: Int) {
        let title = Self.sections[language]![i]
        let inBar = app.tabBars.buttons[title].firstMatch
        if inBar.exists { inBar.tap(); return }
        let any = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        if any.waitForExistence(timeout: 3) { any.tap() }
    }

    func shoot(language: String) {
        self.language = language
        let app = XCUIApplication()
        app.launchArguments += ["-FasihSkipLaunchSheets", "YES", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar_SA" : "en_US"]
        app.launch()
        sleep(2)
        for i in 0..<5 {
            open(app, section: i)
            save("\(i)")
            scrollDown(app)
            save("\(i)-scrolled")
        }
        // the guide, from the Listen section's toolbar
        open(app, section: 0)
        let guide = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@",
                                                     "Use Fasih with VoiceOver", "استخدام فصيح مع التعليق الصوتي")).firstMatch
        if guide.waitForExistence(timeout: 3) {
            guide.tap()
            save("guide")
            scrollDown(app)
            save("guide-scrolled")
        }
        // About Fasih, at the end of Settings
        open(app, section: 4)
        let about = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "About Fasih", "حول فصيح")).firstMatch
        for _ in 0..<4 where !about.isHittable { scrollDown(app) }
        if about.exists {
            about.tap()
            save("about")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        // the dictionary's Add Entry sheet
        open(app, section: 3)
        let add = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Add Entry", "إضافة مدخل")).firstMatch
        if add.waitForExistence(timeout: 3) {
            add.tap()
            save("add-entry")
        }
    }

    func testEnglish() { shoot(language: "en") }
    func testArabic() { shoot(language: "ar") }
}
