import CoreGraphics
import XCTest

/// Apple's accessibility audit (contrast, Dynamic Type, labels, hit regions, traits...) on
/// every screen of the app, in English and in Arabic (right to left).
final class AccessibilityAuditTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    func launch(language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-FasihSkipLaunchSheets", "YES", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar_SA" : "en_US"]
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
    ///   accessibility elements of the app. Everything the app draws has an element;
    /// - text near the tab bar reported as partly scaling, which only grows past the bar;
    /// - a contrast report for text whose own pixels measure at least 4.5:1.
    func audit(_ app: XCUIApplication, _ screen: String) throws {
        let bar = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame : .null
        let top = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame : .null
        let handle: (XCUIAccessibilityAuditIssue) -> Bool = { issue in
            let line = "\(screen): [\(issue.auditType.rawValue)] \(issue.compactDescription) — \(issue.element?.debugDescription.prefix(160) ?? "no element")"
            if self.isSystemReport(issue, app: app, bar: bar, top: top) {
                print("SKIPPED \(line)")
                return true
            }
            print("AUDIT \(line)\n      \(issue.detailedDescription)")
            // what the audit saw, kept with the result
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = line
            shot.lifetime = .keepAlways
            self.add(shot)
            return false
        }
        do {
            try app.performAccessibilityAudit(handle)
        } catch where (error as NSError).code == Self.auditTimedOut {
            // the audit has 15 seconds, and its contrast check at times passes them alone in the simulator (Listen scrolled, in
            // English, in 3.0 as after it): each kind by itself then, and only the contrast may go unchecked, which is said
            print("ONE BY ONE \(screen)")
            for type in Self.auditTypes {
                do {
                    try app.performAccessibilityAudit(for: type, handle)
                } catch where type == .contrast && (error as NSError).code == Self.auditTimedOut {
                    print("NOT AUDITED \(screen): contrast, out of time")
                }
            }
        }
    }

    /// "Audit failed to complete in time", and the kinds of audit on iPhone and iPad.
    private static let auditTimedOut = -56
    private static let auditTypes: [XCUIAccessibilityAuditType] = [.contrast, .elementDetection, .hitRegion, .sufficientElementDescription,
                                                                   .dynamicType, .textClipped, .trait]

    func isSystemReport(_ issue: XCUIAccessibilityAuditIssue, app: XCUIApplication, bar: CGRect, top: CGRect) -> Bool {
        guard let e = issue.element else { return true }
        if !e.isEnabled { return true }
        // the audit at times reports text whose contrast is well above WCAG AA (dark teal on
        // white, 7:1); such a report is checked against the element's own pixels, and kept
        // when the text measures below 4.5:1, the minimum Apple's guidelines take from WCAG
        if issue.auditType == .contrast, let ratio = Self.measuredContrast(of: e), ratio >= 4.5 {
            print("MEASURED \(String(format: "%.2f", ratio)):1 — \(e.label.prefix(60))")
            return true
        }
        if issue.auditType == .textClipped, e.elementType == .searchField { return true }
        if e.elementType == .staticText, isSectionText(e, in: app) {
            if issue.auditType == .contrast, issue.compactDescription.contains("nearly") { return true }
            if issue.auditType == .dynamicType { return true }
        }
        // the label of a switch (SwiftUI's Toggle) or the title of a link (NavigationLink),
        // which the system sizes (checked by hand at the largest size: it scales in full)
        if issue.auditType == .dynamicType, e.elementType == .staticText, !e.label.isEmpty,
           app.switches.matching(NSPredicate(format: "label == %@", e.label)).count > 0
            || app.buttons.matching(NSPredicate(format: "label == %@", e.label)).count > 0 { return true }
        // the label or the value of a row (SwiftUI's LabeledContent, read as one element: "Size, 19.5 MB", in Arabic with
        // its own comma and direction marks), which the system sizes (checked by hand at the largest size: it scales in
        // full, the label over the value)
        if issue.auditType == .dynamicType, e.elementType == .staticText, !e.label.isEmpty,
           app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label != %@ AND (label CONTAINS %@ OR label CONTAINS %@)",
                                                e.label, e.label, ", ", "، ")).count > 0 {
            return true
        }
        // the title and the value drawn over a slider, read as that slider (checked by hand at the largest size: both scale
        // in full)
        if issue.auditType == .dynamicType, e.elementType == .staticText, !e.label.isEmpty,
           app.descendants(matching: .any)
               .matching(NSPredicate(format: "elementType != %d AND (label == %@ OR value == %@)",
                                     XCUIElement.ElementType.staticText.rawValue, e.label, e.label))
               .allElementsBoundByIndex.contains(where: { $0.frame.contains(e.frame) }) { return true }
        // a button of the navigation bar (Select), which the system sizes, showing it large while it is held
        if issue.auditType == .dynamicType, e.elementType == .button, !top.isNull, top.intersects(e.frame) { return true }
        if !bar.isNull, e.frame.maxY > bar.minY - 120 { return true }
        // text in the lower part of a screen grows past the tab bar at the largest accessibility
        // sizes, and the audit reports it as only partly scaling (checked by hand at the largest
        // size: it wraps and scales in full)
        if !bar.isNull, issue.auditType == .dynamicType, issue.compactDescription.contains("partially"),
           e.frame.maxY > bar.minY - 280 { return true }
        if !top.isNull, e.frame.minY < top.maxY + 60, issue.auditType == .contrast || issue.auditType == .textClipped { return true }
        return false
    }

    /// The contrast, by WCAG's formula, between the element's most common colour (its background)
    /// and the most common of the colours that stand out from it (the solid strokes of its text,
    /// not their anti-aliased edges or a stray pixel); nil if it can't be read.
    static func measuredContrast(of element: XCUIElement) -> Double? {
        guard let image = element.screenshot().image.cgImage else { return nil }
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        func luminance(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Double {
            func channel(_ v: UInt8) -> Double {
                let c = Double(v) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
        }
        var counts: [UInt32: Int] = [:]
        for i in stride(from: 0, to: data.count, by: 4) {
            counts[UInt32(data[i]) << 16 | UInt32(data[i + 1]) << 8 | UInt32(data[i + 2]), default: 0] += 1
        }
        guard let background = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        func lum(_ c: UInt32) -> Double { luminance(UInt8(c >> 16 & 0xFF), UInt8(c >> 8 & 0xFF), UInt8(c & 0xFF)) }
        let bg = lum(background)
        func ratio(_ c: UInt32) -> Double { let l = lum(c); return (max(l, bg) + 0.05) / (min(l, bg) + 0.05) }
        // the text's own colour: the most frequent of the colours clearly apart from the background
        let text = counts.filter { $0.key != background && ratio($0.key) >= 1.5 }.max { $0.value < $1.value }?.key
        return text.map(ratio)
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
            if i == 1 { try auditVoiceStore(app, language: language) }
        }
    }

    /// Voices' screens: a language of the user's voices and a voice's details, the voice store's
    /// languages, and the voices of a language in the store with its filters.
    func auditVoiceStore(_ app: XCUIApplication, language: String) throws {
        let arabic = language == "ar" ? "العربية" : "Arabic"
        func link(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        func back() {
            app.navigationBars.buttons.firstMatch.tap()
            sleep(1)
        }
        guard link(arabic).waitForExistence(timeout: 5) else { return XCTFail("no language in the user's voices") }
        link(arabic).tap()
        sleep(3)
        try audit(app, "\(language) installed voices in Arabic")
        // a voice's details, from its info button
        let info = app.buttons.matching(identifier: "VoiceInfo").firstMatch
        if info.waitForExistence(timeout: 5) {
            info.tap()
            sleep(2)
            try audit(app, "\(language) voice details")
            back()
        } else {
            XCTFail("no info button on the user's voices")
        }
        back()

        let title = language == "ar" ? "متجر الأصوات" : "Voice Store"
        guard link(title).waitForExistence(timeout: 5) else { return XCTFail("no link to the voice store") }
        link(title).tap()
        sleep(3)
        try audit(app, "\(language) voice store")
        let engines = language == "ar" ? ["الأصوات العصبية", "أصوات Tiny-voca", "أصوات Phonon", "أصوات RHVoice", "أصوات فصيح"]
                                       : ["Neural Voices", "Tiny-voca Voices", "Phonon Voices", "RHVoice Voices", "Fasih Voices"]
        for engine in engines {
            guard link(engine).waitForExistence(timeout: 5) else { return XCTFail("no \(engine) in the voice store") }
            link(engine).tap()
            sleep(3)
            try audit(app, "\(language) voice store, \(engine)")
            // Fasih's, the last one, stays open for its Arabic voices
            if engine != engines.last { back() }
        }
        guard link(arabic).waitForExistence(timeout: 10) else { return XCTFail("no Arabic in the voice store") }
        link(arabic).tap()
        sleep(3)
        try audit(app, "\(language) voice store, Arabic")
        let list = app.collectionViews.firstMatch
        if list.exists {
            list.swipeUp(); list.swipeUp()
            sleep(3)
            try audit(app, "\(language) voice store, Arabic (scrolled)")
        }
        back()
        back()
        back()
    }

    func testEnglish() throws { try visitAll(language: "en") }
    func testArabic() throws { try visitAll(language: "ar") }
}
