import XCTest

extension XCUIApplication {
    /// The sections, as their tabs are labeled.
    static let sectionTitles = [
        "en": ["Listen", "Voices", "Diacritize", "Dictionary", "Settings"],
        "ar": ["استماع", "الأصوات", "تشكيل", "القاموس", "الإعدادات"],
    ]

    /// A section's tab: a button of the tab bar on iPhone (and on iPad up to iPadOS 26), an
    /// item of the floating tab bar on iPadOS 27, which is not a tab bar to the test runner.
    func tab(_ title: String) -> XCUIElement {
        let inBar = tabBars.buttons[title].firstMatch
        if inBar.exists { return inBar }
        return buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
    }
}
