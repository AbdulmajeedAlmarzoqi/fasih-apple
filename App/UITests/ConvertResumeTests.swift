import XCTest

/// Convert to Audio (3.0): a conversion that is canceled can go on where it stopped, or start over.
final class ConvertResumeTests: XCTestCase {
    func testGoingOnWhereItStopped() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-FasihSkipLaunchSheets", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        // a text no conversion before this one had
        UIPasteboard.general.string = "الاختبار \(UUID().uuidString). "
            + (0..<3000).map { "ذهب الطالب رقم \($0) إلى المدرسة صباحا، وقرأ كتابا جميلا ثم عاد إلى البيت." }.joined(separator: "\n")
        app.launch()
        XCTAssertTrue(app.tab("Listen").waitForExistence(timeout: 10))
        let open = app.buttons["Convert to Audio"].firstMatch
        if !open.isHittable { app.swipeUp() }
        open.tap()
        let paste = app.buttons["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()

        let convert = app.buttons["Convert"].firstMatch, alert = app.alerts["Continue Converting?"]
        func reach(_ element: XCUIElement) {
            // dragged below the text's box, which scrolls by itself
            for _ in 0..<8 where !element.exists || !element.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).press(forDuration: 0.05,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)))
            }
        }
        /// Lets it convert for a moment, then cancels it.
        func cancelAfterAMoment() {
            let some = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "% complete", "% complete")).firstMatch
            XCTAssertTrue(some.waitForExistence(timeout: 30))
            sleep(2)
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(convert.waitForExistence(timeout: 15))
        }
        XCTAssertLessThan(app.textViews["Text"].firstMatch.frame.height, 400, "a long text scrolls in its own box")
        reach(convert)
        convert.tap()
        cancelAfterAMoment()
        let hint = app.staticTexts["To continue where it stopped, convert the text again with the same settings."]
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        keep(app, "stopped")

        convert.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "of this text has already been converted.")).firstMatch.exists)
        keep(app, "asked")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(convert.waitForExistence(timeout: 5), "nothing starts")

        convert.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Continue"].tap()
        cancelAfterAMoment()
        convert.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Start Over"].tap()
        cancelAfterAMoment()
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
