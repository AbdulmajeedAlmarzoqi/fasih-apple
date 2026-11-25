import XCTest

/// Visits the screens whose rows carry VoiceOver actions (Dictionary, Voices) with the app's
/// accessibility dump turned on; the dump (axdump.txt in the app's Documents folder) is then
/// checked for duplicate actions.
final class AccessibilityActionsTests: XCTestCase {
    func testVisitRowsWithActions() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-FasihAXDump", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 10))

        app.tabBars.buttons["Dictionary"].tap()
        sleep(1)
        let add = app.buttons["Add Entry"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let word = app.textFields["Word or Phrase"].firstMatch
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        word.tap(); word.typeText("NASA")
        let said = app.textFields["Pronunciation"].firstMatch
        said.tap(); said.typeText("ناسا")
        app.buttons["Add"].firstMatch.tap()
        sleep(3)

        app.tabBars.buttons["Voices"].tap()
        sleep(4)
        app.tabBars.buttons["Listen"].tap()
        sleep(3)
    }
}
