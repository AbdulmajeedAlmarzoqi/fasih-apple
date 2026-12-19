import XCTest

/// Visits the screens whose rows carry VoiceOver actions (Dictionary, Voices) with the app's
/// accessibility dump turned on; the dump (axdump.txt in the app's Documents folder) is then
/// checked for duplicate actions.
final class AccessibilityActionsTests: XCTestCase {
    func testVisitRowsWithActions() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-FasihSkipLaunchSheets", "YES", "-FasihAXDump", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.tab("Listen").waitForExistence(timeout: 10))

        app.tab("Dictionary").tap()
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

        // Voices: the user's languages, a language's voices, and the search that finds either.
        // Each voice is one element for VoiceOver (the dump shows it; the test runner also
        // sees the buttons inside it)
        app.tab("Voices").tap()
        let arabic = link(app, "Arabic")
        XCTAssertTrue(arabic.waitForExistence(timeout: 5))
        arabic.tap()
        XCTAssertTrue(element(app, "Aseel").waitForExistence(timeout: 5))
        sleep(3)
        app.navigationBars.buttons.firstMatch.tap()
        let mine = app.searchFields.firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 5))
        mine.tap()
        mine.typeText("أصيل")
        XCTAssertTrue(element(app, "Aseel").waitForExistence(timeout: 5), "a voice found by its Arabic name")
        sleep(3)
        mine.clearText()
        mine.typeText("French")
        XCTAssertTrue(link(app, "French").waitForExistence(timeout: 5), "a language found by its name")
        mine.clearText()
        sleep(1)

        // the voice store: its engines, a search across them, then Fasih's Arabic voices with their filters
        let storeLink = link(app, "Voice Store")
        XCTAssertTrue(storeLink.waitForExistence(timeout: 5))
        storeLink.tap()
        for engine in ["Fasih Voices", "Neural Voices", "Phonon Voices", "RHVoice Voices"] {
            XCTAssertTrue(link(app, engine).waitForExistence(timeout: 10), engine)
        }
        XCTAssertFalse(element(app, "FastPitch").exists, "the models are in their engine's own screen")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("هيثم")
        XCTAssertTrue(element(app, "Haytham").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "Haytham Premium").exists)
        XCTAssertFalse(element(app, "Leen").exists)
        sleep(3)
        search.clearText()
        search.typeText("Phonon")
        XCTAssertTrue(element(app, "Arabic").waitForExistence(timeout: 5), "a model found by its engine's name")
        sleep(3)
        search.clearText()
        sleep(1)
        // the search field's Close button, then each engine's screen
        let close = app.buttons["Close"].firstMatch
        if close.exists { close.tap() }

        link(app, "Neural Voices").tap()
        XCTAssertTrue(element(app, "FastPitch").waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        link(app, "Phonon Voices").tap()
        XCTAssertTrue(app.buttons["Add Voice File…"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        link(app, "Fasih Voices").tap()
        XCTAssertTrue(link(app, "Arabic").waitForExistence(timeout: 10))
        link(app, "Arabic").tap()
        XCTAssertTrue(element(app, "Aisha").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Filter")).firstMatch.exists)
        // Premium only: the compact voices leave the list
        app.buttons["Premium"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Filter, Premium"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", " Premium")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "Aisha").exists)
        app.buttons["All"].firstMatch.tap()
        sleep(3)

        app.tab("Listen").tap()
        sleep(3)
    }

    /// The link to a language or a screen, whose label starts with its name ("Arabic, 4 Voices").
    private func link(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// The element with this label, whatever its kind.
    private func element(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }
}

private extension XCUIElement {
    /// Empties a search field (its Clear Text button).
    func clearText() {
        let clear = buttons.firstMatch
        if clear.exists { clear.tap() }
    }
}
