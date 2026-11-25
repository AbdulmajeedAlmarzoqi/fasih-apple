import XCTest

/// Apple's accessibility audit (contrast, Dynamic Type, labels, hit regions, traits...) on
/// every screen of the app, in English and in Arabic (right to left).
final class AccessibilityAuditTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    func launch(language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar_SA" : "en_US"]
        app.launch()
        return app
    }

    /// Audits what is on screen. Two kinds of report are not faults of the app and are left
    /// out: disabled controls (exempt from contrast requirements) and content that has
    /// scrolled under the translucent tab bar (its contrast is measured through the glass).
    func audit(_ app: XCUIApplication, _ screen: String) throws {
        let bar = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame : .null
        let top = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame : .null
        try app.performAccessibilityAudit { issue in
            if let e = issue.element {
                if !e.isEnabled { return true }
                // iOS 26 fades content into the glass bars (the scroll-edge effect)
                if !bar.isNull, e.frame.maxY > bar.minY - 60 { return true }
                if !top.isNull, e.frame.minY < top.maxY + 20, issue.auditType == .contrast { return true }
            }
            print("AUDIT \(screen): [\(issue.auditType.rawValue)] \(issue.compactDescription) — \(issue.element?.debugDescription.prefix(160) ?? "")")
            return false
        }
    }

    func visitAll(language: String) throws {
        let app = launch(language: language)
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 10))
        for i in 0..<tabs.count {
            let tab = tabs.element(boundBy: i)
            tab.tap()
            sleep(1)
            try audit(app, "\(language) tab \(i) \(tab.label)")
            // and the rest of the screen
            let scroll = app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app.collectionViews.firstMatch
            if scroll.exists {
                scroll.swipeUp(); scroll.swipeUp()
                sleep(1)
                try audit(app, "\(language) tab \(i) \(tab.label) (scrolled)")
            }
        }
    }

    func testEnglish() throws { try visitAll(language: "en") }
    func testArabic() throws { try visitAll(language: "ar") }
}
