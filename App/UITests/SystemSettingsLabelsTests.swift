import XCTest

/// Reads Apple's own wording from the Settings app (in each language) for the steps that
/// choose a VoiceOver or Spoken Content voice, so the app's instructions match it exactly.
/// Writes what it finds to $FASIH_SCREENSHOTS/settings-<lang>-<device>.txt.
final class SystemSettingsLabelsTests: XCTestCase {
    static let out = ProcessInfo.processInfo.environment["FASIH_SCREENSHOTS"] ?? NSTemporaryDirectory()
    var log = ""

    func dump(_ app: XCUIApplication, _ title: String) {
        log += "\n=== \(title)\n"
        for type in [XCUIElement.ElementType.navigationBar, .staticText, .button, .cell, .switch] {
            let q = app.descendants(matching: type)
            for i in 0..<min(q.count, 60) {
                let e = q.element(boundBy: i)
                guard e.exists else { continue }
                let label = e.label, id = e.identifier
                if label.isEmpty && id.isEmpty { continue }
                log += "\(type.rawValue)\t\(id)\t\(label)\n"
            }
        }
    }

    /// Taps the first cell or button whose identifier or label is one of `names`.
    @discardableResult
    func open(_ app: XCUIApplication, _ names: [String]) -> Bool {
        for n in names {
            for q in [app.cells, app.buttons, app.staticTexts] {
                let byID = q.matching(identifier: n).firstMatch
                if byID.exists && byID.isHittable { byID.tap(); sleep(1); return true }
                let byLabel = q.matching(NSPredicate(format: "label == %@", n)).firstMatch
                if byLabel.exists {
                    if !byLabel.isHittable { app.swipeUp() }
                    if byLabel.isHittable { byLabel.tap(); sleep(1); return true }
                }
            }
        }
        // scroll and try again
        for _ in 0..<4 {
            app.swipeUp()
            for n in names {
                let e = app.cells.matching(NSPredicate(format: "label == %@ OR identifier == %@", n, n)).firstMatch
                if e.exists && e.isHittable { e.tap(); sleep(1); return true }
            }
        }
        log += "!! could not open \(names)\n"
        return false
    }

    func walk(language: String) {
        let app = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        app.launchArguments += ["-FasihSkipLaunchSheets", "YES", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar_SA" : "en_US"]
        app.terminate()
        app.launch()
        sleep(2)
        dump(app, "Settings")
        let accessibility = ["ACCESSIBILITY", "com.apple.settings.accessibility", "Accessibility", "تسهيلات الاستخدام"]
        if open(app, accessibility) {
            dump(app, "Accessibility")
            if open(app, ["VOICEOVER_TITLE", "VoiceOver"]) {
                dump(app, "VoiceOver")
                if open(app, ["VOICEOVER_SPEECH", "Speech", "الكلام"]) {
                    dump(app, "Speech")
                    if open(app, ["VOICEOVER_VOICE", "Voice", "الصوت"]) { dump(app, "Voice") }
                    app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1)
                    if open(app, ["ADD_NEW_LANGUAGE", "Add New Language…", "Add New Language...", "إضافة لغة جديدة…", "إضافة لغة جديدة..."]) { dump(app, "Add New Language") }
                }
            }
        }
        app.terminate()
        app.launch()
        sleep(2)
        if open(app, accessibility), open(app, ["SPEECH_TITLE", "Spoken Content", "المحتوى المنطوق"]) {
            dump(app, "Spoken Content")
            if open(app, ["VOICES", "Voices", "الأصوات"]) {
                dump(app, "Voices")
                if open(app, ["Arabic", "العربية"]) { dump(app, "Voices > Arabic") }
            }
        }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? log.write(toFile: "\(Self.out)/settings-\(language)-\(device).txt", atomically: true, encoding: .utf8)
    }

    func testEnglish() { walk(language: "en") }
    func testArabic() { walk(language: "ar") }
}
