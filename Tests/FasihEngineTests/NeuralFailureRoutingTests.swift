@testable import FasihEngine
@testable import FasihKit
import Foundation
import XCTest

extension NeuralRoutingTests {
    /// Fasih 2.23 (38c1b15): only eSpeak NG's own failure turns eSpeak off for the English neural voices; a damaged
    /// model did too. Here nothing is turned off for all: the English neural voice that cannot start is left out alone
    /// (its Latin text read by Fasih's English voice), and another English neural voice, which reads with the same
    /// eSpeak NG, still speaks.
    func testOnlyTheNeuralVoiceThatCannotStartIsLeftOut() throws {
        let fake = FakeNeural()
        fake.languages["neural:en-broken:0"] = "en_US"
        fake.cannotStart = ["neural:en-broken:0"]
        Self.engine.report = { _ in }
        defer { Self.engine.report = nil }
        var o = SpeakOptions()
        o.secondaryVoice = "neural:en-broken:0"
        let first = speak(SpeechSequence(text: "قال: Hello my friend."), primary: "Aseel", options: o, neural: fake)
        XCTAssertTrue(fake.calls.isEmpty, "\(fake.calls)")
        XCTAssertTrue(first.messages.contains { $0.hasPrefix("Bdl:") && $0.contains("Hello my friend") }, "\(first.messages)")
        o.secondaryVoice = "neural:en-fake:0"
        let second = speak(SpeechSequence(text: "قال: Hello my friend."), primary: "Aseel", options: o, neural: fake)
        XCTAssertEqual(fake.calls.map(\.voice), ["neural:en-fake:0"])
        XCTAssertTrue(fake.calls.allSatisfy { $0.text.contains("Hello my friend") }, "\(fake.calls)")
        XCTAssertFalse(second.messages.contains { $0.hasPrefix("Bdl:") }, "\(second.messages)")
    }
}
