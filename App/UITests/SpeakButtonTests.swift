import XCTest

/// Speak turns into Stop while Fasih speaks, and back into Speak when the speech ends.
final class SpeakButtonTests: XCTestCase {
    func testStopThenImmediatelyRestart() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-FasihSkipLaunchSheets", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let speak = app.buttons["Speak"].firstMatch, stop = app.buttons["Stop"].firstMatch
        XCTAssertTrue(speak.waitForExistence(timeout: 12))
        for _ in 0..<3 {
            speak.tap()
            XCTAssertTrue(stop.waitForExistence(timeout: 4))
            stop.tap()
            XCTAssertTrue(speak.waitForExistence(timeout: 4))
        }
        speak.tap()
        XCTAssertTrue(stop.waitForExistence(timeout: 4))
        XCTAssertTrue(speak.waitForExistence(timeout: 30))
    }

    func testSpeakButtonReturnsAfterSpeech() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-FasihSkipLaunchSheets", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let speak = app.buttons["Speak"].firstMatch
        XCTAssertTrue(speak.waitForExistence(timeout: 10))
        for round in 1...2 {
            speak.tap()
            XCTAssertTrue(app.buttons["Stop"].firstMatch.waitForExistence(timeout: 5), "round \(round): Stop did not appear")
            // still speaking a moment later (the sample text takes several seconds)
            sleep(2)
            XCTAssertTrue(app.buttons["Stop"].firstMatch.exists, "round \(round): Speak came back while still speaking")
            // the sample text takes about ten seconds to speak
            let back = app.buttons["Speak"].firstMatch.waitForExistence(timeout: 30)
            XCTAssertTrue(back, "round \(round): the button stayed on Stop after the speech ended")
        }
    }
}
