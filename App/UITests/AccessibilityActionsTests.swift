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
        for engine in ["Fasih Voices", "Neural Voices", "Tiny-voca Voices", "Phonon Voices", "RHVoice Voices"] {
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
        XCTAssertTrue(app.buttons["Filter, Premium, Not Installed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", " Premium")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "Aisha").exists)
        app.buttons["All"].firstMatch.tap()
        sleep(3)

        app.tab("Listen").tap()
        sleep(3)
    }

    /// Model metadata and controls belong to the same VoiceOver stop. The list of
    /// individual voices stays reachable from the menu without starting a download.
    func testTinyVoiceNavigation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-FasihSkipLaunchSheets", "YES", "-FasihAXDump", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.tab("Voices").waitForExistence(timeout: 12))
        app.tab("Voices").tap()
        for title in ["Voice Store", "Tiny-voca Voices"] {
            let item = link(app, title)
            XCTAssertTrue(item.waitForExistence(timeout: 8), title)
            item.tap()
        }
        let row = app.buttons["TinyModel.ar21"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(row.label, "Arabic 2.1")
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue((row.value as? String)?.contains("oddadmix") == true)
        XCTAssertTrue(app.buttons["TinyModel.ar21prime"].firstMatch.exists)
        row.press(forDuration: 1)
        let more = app.buttons["Voices"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 4))
        more.tap()
        XCTAssertTrue(element(app, "a000").waitForExistence(timeout: 4))
        XCTAssertTrue(element(app, "am6").exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        XCTAssertTrue(row.isHittable)
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion, .textClipped]) { issue in
            print("Tiny-voca audit \(issue.detailedDescription) on \(issue.element?.debugDescription ?? "-")")
            return false
        }
    }

    func testTinyVoiceInStoreSearch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-FasihSkipLaunchSheets", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.tab("Voices").waitForExistence(timeout: 12))
        app.tab("Voices").tap()
        let store = link(app, "Voice Store")
        XCTAssertTrue(store.waitForExistence(timeout: 6))
        store.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("Prime")
        let row = app.buttons["TinyModel.ar21prime"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertTrue(row.isHittable)
        XCTAssertEqual(row.label, "Arabic 2.1 Prime")
        XCTAssertTrue((row.value as? String)?.contains("batteryphil") == true)
        XCTAssertFalse(app.buttons["TinyModel.ar21"].firstMatch.exists)
    }

    /// The voice store must expose each engine and the correct localized name for each Tiny-voca
    /// model to accessibility clients. The catalogue is bundled, so these checks need no download.
    func testVoiceStoreInFrench() {
        checkStore(language: "fr", locale: "fr_FR", tab: "Voix", store: "Magasin de voix",
                   tiny: "Voix Tiny-voca", voices: "Voix de Fasih",
                   arabic: "arabe", filter: "Filtrer", status: "État", size: "Taille croissante")
    }

    func testVoiceStoreInArabic() {
        checkStore(language: "ar", locale: "ar_SA", tab: "الأصوات", store: "متجر الأصوات",
                   tiny: "أصوات Tiny-voca", voices: "أصوات فصيح",
                   arabic: "العربية", filter: "تصفية", status: "الحالة", size: "الأصغر حجمًا")
    }

    private func checkStore(language: String, locale: String, tab: String, store: String, tiny: String,
                            voices: String, arabic: String, filter: String, status: String, size: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-FasihSkipLaunchSheets", "YES", "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.tab(tab).waitForExistence(timeout: 15))
        app.tab(tab).tap()
        for title in [store, tiny] {
            let item = link(app, title)
            XCTAssertTrue(item.waitForExistence(timeout: 8), title)
            item.tap()
        }
        let model = language == "fr" ? "Arabe 2.1" : "العربية 2.1"
        let action = app.buttons["TinyModel.ar21"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 10))
        XCTAssertEqual(action.label, model)
        XCTAssertTrue(action.isHittable)
        XCTAssertTrue((action.value as? String)?.contains("oddadmix") == true)
        // XCTest also exposes the drawing primitives inside a single accessible button.
        // Check the actionable elements, including the default, for one-to-one model identity.
        XCTAssertEqual(app.buttons.matching(identifier: "TinyModel.ar21").count, 1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", model)).count, 1)
        XCTAssertTrue(app.buttons["TinyModel.ar21prime"].firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        for title in [voices, arabic, filter] {
            let item = link(app, title)
            XCTAssertTrue(item.waitForExistence(timeout: 8), title)
            item.tap()
        }
        XCTAssertTrue(link(app, status).waitForExistence(timeout: 5))
        link(app, language == "fr" ? "Trier par" : "الترتيب حسب").tap()
        XCTAssertTrue(link(app, size).waitForExistence(timeout: 5))
        link(app, size).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@",
                                                       filter, size)).firstMatch.waitForExistence(timeout: 5))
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
