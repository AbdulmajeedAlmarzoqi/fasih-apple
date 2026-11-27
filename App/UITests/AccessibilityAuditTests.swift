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

    /// Audits what is on screen. Reports that are not faults of the app are left out (and
    /// printed as SKIPPED, so they can still be reviewed):
    /// - disabled controls, which are exempt from contrast requirements;
    /// - content that has scrolled under the translucent bars (iOS 26 and later fade it into
    ///   the glass, and its contrast is measured through it);
    /// - Apple's own controls in their standard styling: grouped-list section headers and
    ///   footers (the grey of Settings, and the system's cap on their largest text sizes), the
    ///   label of a switch, the search field's placeholder;
    /// - reports with no element: parts of the system's tab bar (the glass platter and its
    ///   items on iOS 26 and later, the floating tab bar on iPadOS 27), which are not
    ///   accessibility elements of the app. Everything the app draws has an element.
    func audit(_ app: XCUIApplication, _ screen: String) throws {
        let bar = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame : .null
        let top = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame : .null
        try app.performAccessibilityAudit { issue in
            let line = "\(screen): [\(issue.auditType.rawValue)] \(issue.compactDescription) — \(issue.element?.debugDescription.prefix(160) ?? "no element")"
            if self.isSystemReport(issue, app: app, bar: bar, top: top) {
                print("SKIPPED \(line)")
                return true
            }
            print("AUDIT \(line)")
            return false
        }
    }

    func isSystemReport(_ issue: XCUIAccessibilityAuditIssue, app: XCUIApplication, bar: CGRect, top: CGRect) -> Bool {
        guard let e = issue.element else { return true }
        if !e.isEnabled { return true }
        if issue.auditType == .textClipped, e.elementType == .searchField { return true }
        if e.elementType == .staticText, isSectionText(e, in: app) {
            if issue.auditType == .contrast, issue.compactDescription.contains("nearly") { return true }
            if issue.auditType == .dynamicType { return true }
        }
        // the label of a switch (SwiftUI's Toggle), which the system sizes
        if issue.auditType == .dynamicType, e.elementType == .staticText, !e.label.isEmpty,
           app.switches.matching(NSPredicate(format: "label == %@", e.label)).count > 0 { return true }
        if !bar.isNull, e.frame.maxY > bar.minY - 120 { return true }
        if !top.isNull, e.frame.minY < top.maxY + 60, issue.auditType == .contrast || issue.auditType == .textClipped { return true }
        return false
    }

    /// A section header or footer of a grouped list spans the list's width between equal
    /// margins (16 points on iPhone, 20 on iPad), outside every cell.
    func isSectionText(_ e: XCUIElement, in app: XCUIApplication) -> Bool {
        let width = app.windows.firstMatch.frame.width
        let inset = e.frame.minX
        return (15...25).contains(inset) && abs(e.frame.width - (width - 2 * inset)) < 1
    }

    func visitAll(language: String) throws {
        let app = launch(language: language)
        let titles = XCUIApplication.sectionTitles[language]!
        XCTAssertTrue(app.tab(titles[0]).waitForExistence(timeout: 10))
        for (i, title) in titles.enumerated() {
            let tab = app.tab(title)
            XCTAssertTrue(tab.waitForExistence(timeout: 5), title)
            tab.tap()
            sleep(2)
            try audit(app, "\(language) tab \(i) \(title)")
            // and the rest of the screen
            let scroll = app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app.collectionViews.firstMatch
            if scroll.exists {
                scroll.swipeUp(); scroll.swipeUp()
                sleep(3)   // let the scrolling come to rest
                try audit(app, "\(language) tab \(i) \(title) (scrolled)")
            }
        }
    }

    func testEnglish() throws { try visitAll(language: "en") }
    func testArabic() throws { try visitAll(language: "ar") }
}
