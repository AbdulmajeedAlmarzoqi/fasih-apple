import XCTest

/// An entry is added with the keyboard alone: Return in the first field goes to the second,
/// Return there adds the entry. Then it is deleted again.
final class DictionaryTests: XCTestCase {
    func testAddEntryWithReturn() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-FasihSkipLaunchSheets", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let tab = app.tab("Dictionary")
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        let add = app.buttons["Add Entry"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let word = app.textFields["Word or Phrase"].firstMatch
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        let original = "فصيحتجربة\(Int.random(in: 100...999))"
        // the field has the focus when the sheet opens
        sleep(1)
        app.typeText(original + "\n")
        let pronunciation = app.textFields["Pronunciation"].firstMatch
        XCTAssertTrue(pronunciation.waitForExistence(timeout: 3))
        app.typeText("فَصِيح\n")
        XCTAssertTrue(word.waitForNonExistence(timeout: 5), "the sheet stayed open after Return")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", original)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the entry was not added")
        // clean up: delete it with its swipe action
        row.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        if delete.waitForExistence(timeout: 3) { delete.tap() }
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }
}
