@testable import FasihEngine
@testable import FasihKit
import FasihText
import Foundation
import XCTest

/// Fasih 2.2's routing to the neural voices (upstream's `_neural_say`), with a stand-in for them: the Arabic runs of the
/// pipeline's text go to an Arabic neural voice as the pipeline gives them, the Latin runs to the secondary voice
/// (RHVoice's, or an English neural voice), index marks after the sound of their text, a stop at once, the volume on
/// Apple's scale past the output stage, the rate and pitch on Fasih's scale. Every other voice speaks exactly as
/// before, with or without neural voices.
final class NeuralRoutingTests: XCTestCase {
    override class func setUp() { EngineTests.setUp() }

    /// Neural voices without models: each call is recorded, and gives `samplesPerCall` samples of `level`, in blocks,
    /// until asked to stop (`endless`).
    final class FakeNeural: NeuralVoiceProvider {
        struct Call: Equatable {
            var text: String
            var voice: String
            var rate: Int, pitch: Int, volume: Int
            var rateBoost: Bool
            var sampleRate: Int
            var pieceLimit = 400
            var ends = true
            /// Seconds of sound still to be heard when it was asked to speak.
            var ahead = 0.0
        }
        var languages = ["neural:fake:0": "ar", "neural:fake:1": "ar", "neural:en-fake:0": "en_US"]
        var calls: [Call] = []
        var warmed: [String] = []
        var samplesPerCall = 2400
        var level: Int16 = 8000
        var endless = false
        var fails = false
        /// Voices that cannot start (their model or text reader missing or damaged), and how often each was tried.
        var cannotStart: Set<String> = []
        var starts: [String] = []
        /// Its secondary voices (2.23: they read a language no voice of Fasih's reads).
        var secondaries: [(voice: String, language: String)] = []
        func secondaryVoices() -> [(voice: String, language: String)] { secondaries }

        func language(of voice: String) -> String? { languages[voice] }
        func warm(_ voice: String) { warmed.append(voice) }
        func start(_ voice: String) throws {
            starts.append(voice)
            if cannotStart.contains(voice) { throw NSError(domain: "FakeNeural", code: 2) }
        }

        func speak(_ text: String, voice: String, rate: Int, pitch: Int, volume: Int, rateBoost: Bool, sampleRate: Int,
                   pieceLimit: Int, ends: Bool, ahead: () -> Double, shouldStop: () -> Bool, audio: (UnsafeBufferPointer<Int16>) -> Void) throws {
            calls.append(Call(text: text, voice: voice, rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                              sampleRate: sampleRate, pieceLimit: pieceLimit, ends: ends, ahead: ahead()))
            if fails { throw NSError(domain: "FakeNeural", code: 1) }
            let block = [Int16](repeating: level, count: 240)
            var given = 0
            while endless || given < samplesPerCall {
                if shouldStop() { return }
                block.withUnsafeBufferPointer(audio)
                given += block.count
                if endless { usleep(5000) }
            }
        }
    }

    /// An engine of its own (the shared one has the real neural voices).
    static let engine: SpeechEngine = {
        let pipeline = SynthesisHost.shared.textPipeline()
        return SpeechEngine(dataPath: FasihPaths.shared.engineData.path,
                            resourcePaths: VoiceLibrary.shared.resourcePaths(quality: VoiceQuality()), pipeline: pipeline)!
    }()

    /// What each voice was given: "voice: text" (RHVoice's SSML without its wrapper, a neural voice's text).
    struct Spoken {
        var messages: [String] = []
        var sink = EngineTests.Collect()
    }

    func speak(_ sequence: SpeechSequence, primary: String, options: SpeakOptions = SpeakOptions(), neural: FakeNeural?,
               cancel: CancelToken = CancelToken()) -> Spoken {
        let e = Self.engine
        e.neuralVoices = neural
        defer { e.neuralVoices = nil }
        var out = Spoken()
        SpeechEngine.messageObserver = { voice, message in
            let body = message.replacingOccurrences(of: #"<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis">"#, with: "")
                .replacingOccurrences(of: "</speak>", with: "")
            out.messages.append("\(voice): \(body)")
        }
        defer { SpeechEngine.messageObserver = nil }
        e.speak(sequence, primary: primary, options: options, sink: out.sink, cancel: cancel)
        return out
    }

    func ssml(_ s: String) -> SpeechSequence { SSMLReader.read(s.hasPrefix("<speak") ? s : "<speak>" + s + "</speak>") }

    static func hasLatin(_ s: String) -> Bool { s.unicodeScalars.contains { ("a"..."z").contains($0) || ("A"..."Z").contains($0) } }
    static func hasArabic(_ s: String) -> Bool { s.unicodeScalars.contains { (0x0621...0x064A).contains($0.value) } }

    // MARK: - the end of what is said (3.0)

    /// A voice is told where what is said ends: with the last of its text (a mark after it does not count), a sentence
    /// break or a line's end, not where Latin text, a mark, a pause or a cut in a long sentence follows.
    func testTheEndOfWhatIsSaid() throws {
        func ends(_ sequence: SpeechSequence, pieceLimit: Int = 400) -> [Bool] {
            let fake = FakeNeural()
            var o = SpeakOptions()
            o.pieceLimit = pieceLimit
            _ = speak(sequence, primary: "neural:fake:0", options: o, neural: fake)
            return fake.calls.filter { $0.voice == "neural:fake:0" }.map(\.ends)
        }
        XCTAssertEqual(ends(SpeechSequence(text: "فتح الباب ودخل")), [true])
        XCTAssertEqual(ends(SpeechSequence(text: "فتح الباب Open ودخل")), [false, true])
        XCTAssertEqual(ends(SpeechSequence(text: "فتح الباب Open")), [false])
        var marked = SpeechSequence(text: "")
        marked.items = [.text("فتح الباب "), .mark("1"), .text("ودخل"), .mark("2")]
        XCTAssertEqual(ends(marked), [false, true])
        marked.items = [.text("فتح الباب"), .sentenceBreak, .text("ودخل البيت"), .pause(200)]
        XCTAssertEqual(ends(marked), [true, true])
        // several sentences: the last one ends with or without its full stop; what comes before it has its own mark
        XCTAssertEqual(ends(SpeechSequence(text: "فتح الرجل باب البيت الكبير. ثم دخل إلى الغرفة وجلس فيها")).last, true)
        marked.items = [.text("فتح الرجل باب البيت الكبير. ثم دخل إلى الغرفة وجلس فيها"), .text("مع أصدقائه")]
        XCTAssertEqual(ends(marked).filter { $0 }.count, 1)
        // a line's end
        XCTAssertEqual(ends(SpeechSequence(text: "الرسائل الواردة في البريد الجديد\nالرسائل المرسلة في البريد القديم")), [true, true])
        // a long sentence cut at the user's limit goes on
        let long = String(repeating: "ذهب الولد إلى المدرسة مع أصدقائه ", count: 12)
        let cut = ends(SpeechSequence(text: long), pieceLimit: 100)
        XCTAssertGreaterThan(cut.count, 2)
        XCTAssertEqual(cut.filter { $0 }.count, 1)
        XCTAssertEqual(cut.last, true)
    }

    /// 3.0: a voice is told how much of the utterance's sound is still to be heard, Fasih's own voices' included; none
    /// before the first sound, nor of the utterance before.
    func testTheSoundStillToBeHeard() {
        let fake = FakeNeural()
        fake.samplesPerCall = 48000                     // two seconds, given at once
        let text = SpeechSequence(text: "فتح الباب Open the door ودخل إلى البيت Close it ثم جلس")
        for _ in 1...2 {
            fake.calls = []
            _ = speak(text, primary: "neural:fake:0", neural: fake)
            XCTAssertEqual(fake.calls.count, 3)
            guard fake.calls.count == 3 else { return }
            XCTAssertEqual(fake.calls[0].ahead, 0)
            XCTAssertGreaterThan(fake.calls[1].ahead, 1.5, "its own two seconds and Bdl's words")
            XCTAssertGreaterThan(fake.calls[2].ahead, fake.calls[1].ahead + 1)
        }
    }

    // MARK: - routing

    /// An Arabic neural voice reads the Arabic runs, as the pipeline gives them (diacritized, no SSML, no engine tidy);
    /// the Latin run goes to the secondary voice, Bdl.
    func testANeuralVoiceSpeaksTheArabicRuns() throws {
        let fake = FakeNeural()
        let text = "مرحبا بكم في فصيح. Press OK to continue. ثم اضغط زر الإغلاق"
        let spoken = speak(SpeechSequence(text: text), primary: "neural:fake:0", neural: fake)
        XCTAssertEqual(fake.calls.count, 2, "\(fake.calls)")
        XCTAssertTrue(fake.calls.allSatisfy { $0.voice == "neural:fake:0" && Self.hasArabic($0.text) && !Self.hasLatin($0.text) },
                      "\(fake.calls)")
        XCTAssertTrue(fake.calls.allSatisfy { !$0.text.contains("<") && $0.sampleRate == 24000 })
        // diacritized by the pipeline
        XCTAssertTrue(fake.calls[0].text.unicodeScalars.contains { (0x064B...0x0652).contains($0.value) }, fake.calls[0].text)
        XCTAssertTrue(spoken.messages.contains { $0.hasPrefix("Bdl:") && $0.contains("Press OK") }, "\(spoken.messages)")
        XCTAssertFalse(spoken.messages.contains { $0.hasPrefix("Bdl:") && Self.hasArabic($0) })
        // the order: Arabic, English, Arabic
        let order = spoken.messages.map { $0.hasPrefix("neural:") ? "n" : "b" }.joined()
        XCTAssertEqual(order, "nbn", "\(spoken.messages)")
        XCTAssertGreaterThan(spoken.sink.samples.count, 2 * fake.samplesPerCall)
    }

    /// A long text, piece by piece (`_sentences`; 2.21: each next piece prepared while the one before it is spoken):
    /// every piece is the pipeline's own text for it, in order.
    func testSentencesPreparedAhead() throws {
        let fake = FakeNeural()
        let sentences = ["ذهب الطالب إلى المدرسة في الصباح.", "قرأ المعلم قصة قصيرة على الطلاب.", "هل فهمتم القصة؟",
                         "ثم عاد الجميع إلى بيوتهم.", "وكان الجو جميلا."]
        let text = sentences.joined(separator: " ")
        _ = speak(SpeechSequence(text: text), primary: "neural:fake:1", neural: fake)
        var o = SpeakOptions().pipeline
        o.loneAlifTanween = false
        o.longRunBreaks = false
        let pieces = Segmentation.sentences(text)
        XCTAssertGreaterThan(pieces.count, 2)
        let expected = pieces.map {
            Self.engine.pipeline.process($0, diacritize: true, options: o, isCancelled: nil).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        XCTAssertEqual(fake.calls.map(\.text), expected)
    }

    /// 2.23's "Longest piece of a sentence" (`piece_limit`): a sentence longer than the user's limit is prepared and spoken in
    /// pieces of at most that many characters (`_sentences`), and the neural voice is given the limit for its own pieces
    /// (`_neural_pieces`); 0 gives the voice every sentence whole. RHVoice's voices follow the same limit.
    func testThePieceLimitIsTheUsers() throws {
        let clauses = ["ذهب الطالب إلى المكتبة في الصباح الباكر", "وقرأ كتابا طويلا عن تاريخ العلوم عند العرب",
                       "ثم كتب ملخصا لما تعلمه في دفتره الصغير", "وسأل أستاذه عن مسائل لم يفهمها"]
        let text = (clauses + clauses + clauses).joined(separator: "، ") + "."
        XCTAssertGreaterThan(text.unicodeScalars.count, 400)
        var counts: [Int: Int] = [:]
        for limit in [0, 100, 400, 4000] {
            var o = SpeakOptions()
            o.pieceLimit = limit
            let fake = FakeNeural()
            _ = speak(SpeechSequence(text: text), primary: "neural:fake:1", options: o, neural: fake)
            XCTAssertEqual(fake.calls.count, Segmentation.sentences(text, limit: limit).count, "limit \(limit)")
            XCTAssertTrue(fake.calls.allSatisfy { $0.pieceLimit == limit }, "limit \(limit): \(fake.calls.map(\.pieceLimit))")
            counts[limit] = fake.calls.count
        }
        XCTAssertEqual(counts[0], 1, "one sentence, whole")
        XCTAssertEqual(counts[4000], 1)
        XCTAssertGreaterThan(counts[100]!, counts[400]!)
        XCTAssertGreaterThan(counts[400]!, 1)
        // a compact voice: a message per piece
        for limit in [0, 400] {
            var o = SpeakOptions()
            o.pieceLimit = limit
            let spoken = speak(SpeechSequence(text: text), primary: "Aseel", options: o, neural: nil)
            XCTAssertEqual(spoken.messages.filter { $0.hasPrefix("Aseel:") }.count, Segmentation.sentences(text, limit: limit).count,
                           "limit \(limit): \(spoken.messages.count) messages")
            XCTAssertGreaterThan(spoken.sink.samples.count, 0)
        }
    }

    /// The text is the pipeline's own: what `ArabicPipeline.process` gives for it, without the engine's tidying or the
    /// spoken wasl alif the RHVoice voices get.
    func testTheNeuralVoiceGetsThePipelineText() throws {
        let fake = FakeNeural()
        let text = "ٱلسلام عليكم ورحمة الله"
        _ = speak(SpeechSequence(text: text), primary: "neural:fake:1", neural: fake)
        var o = SpeakOptions().pipeline
        o.loneAlifTanween = false
        o.longRunBreaks = false
        let expected = Self.engine.pipeline.process(text, diacritize: true, options: o, isCancelled: nil)
        XCTAssertEqual(fake.calls.map(\.text), [expected.trimmingCharacters(in: .whitespacesAndNewlines)])
    }

    /// An English neural voice chosen as the secondary voice reads the Latin text as written (eSpeak NG reads the
    /// numbers); RHVoice's Arabic voice reads the Arabic.
    func testAnEnglishNeuralSecondaryVoiceReadsTheLatinRuns() throws {
        let fake = FakeNeural()
        var o = SpeakOptions()
        o.secondaryVoice = "neural:en-fake:0"
        XCTAssertEqual(Self.engineWith(fake).secondaryVoice(o), "neural:en-fake:0")
        let spoken = speak(SpeechSequence(text: "افتح الملف ثم Press OK to continue."), primary: "Aseel", options: o, neural: fake)
        XCTAssertEqual(fake.calls.map(\.voice), ["neural:en-fake:0"])
        XCTAssertEqual(fake.calls.first?.text, "Press OK to continue.")
        XCTAssertTrue(spoken.messages.contains { $0.hasPrefix("Aseel:") && Self.hasArabic($0) }, "\(spoken.messages)")
        XCTAssertFalse(spoken.messages.contains { $0.hasPrefix("Bdl:") })
        // both neural: Arabic, then English, each to its voice
        let both = FakeNeural()
        _ = speak(SpeechSequence(text: "افتح الملف ثم Press OK"), primary: "neural:fake:0", options: o, neural: both)
        XCTAssertEqual(both.calls.map(\.voice), ["neural:fake:0", "neural:en-fake:0"])
    }

    /// A Latin letter spelled by an English neural voice is given its English name.
    func testSpellingWithAnEnglishNeuralVoice() throws {
        let fake = FakeNeural()
        var o = SpeakOptions()
        o.secondaryVoice = "neural:en-fake:0"
        _ = speak(ssml(#"<say-as interpret-as="characters">AB</say-as>"#), primary: "Aseel", options: o, neural: fake)
        XCTAssertEqual(fake.calls.map(\.text), ["ay bee"])
    }

    /// Text tagged with English goes to the neural secondary voice before any other English voice.
    func testATaggedLanguageFindsTheNeuralSecondaryVoice() throws {
        let fake = FakeNeural()
        var o = SpeakOptions()
        o.secondaryVoice = "neural:en-fake:0"
        let e = Self.engineWith(fake)
        XCTAssertEqual(e.voiceForLanguage("en-GB", options: o), "neural:en-fake:0")
        XCTAssertEqual(e.voiceForLanguage("en", options: o), "neural:en-fake:0")
        XCTAssertNil(e.voiceForLanguage("ar", options: o))
        XCTAssertEqual(e.voiceForLanguage("fr-FR", options: o), "Elise")
        let spoken = speak(ssml(#"<lang xml:lang="en-US">Hello there</lang>"#), primary: "Aseel", options: o, neural: fake)
        XCTAssertEqual(fake.calls.map(\.text), ["Hello there"], "\(spoken.messages)")
    }

    /// An English neural voice the system chose for English text (VoiceOver's rotor) reads the Latin text; the Arabic in
    /// it goes to the user's Arabic voice, a neural one too.
    func testAnEnglishNeuralVoiceAsTheVoiceOfARequest() throws {
        let fake = FakeNeural()
        var o = SpeakOptions()
        o.arabicVoice = "neural:fake:1"
        _ = speak(ssml(#"<lang xml:lang="en-US">Open مرحبا now</lang>"#), primary: "neural:en-fake:0", options: o, neural: fake)
        XCTAssertEqual(fake.calls.map(\.voice), ["neural:en-fake:0", "neural:fake:1", "neural:en-fake:0"], "\(fake.calls)")
    }

    /// A neural voice that is not installed is not one: the secondary voice is chosen automatically.
    func testANeuralVoiceThatIsNotInstalled() throws {
        let fake = FakeNeural()
        let e = Self.engineWith(fake)
        var o = SpeakOptions()
        o.secondaryVoice = "neural:en-mixer128:0"
        XCTAssertFalse(e.isNeuralVoice("neural:en-mixer128:0"))
        XCTAssertEqual(e.secondaryVoice(o), "Bdl")
        XCTAssertFalse(e.isNeuralVoice("Aseel"))
        XCTAssertTrue(e.isNeuralVoice("neural:fake:0"))
        XCTAssertTrue(e.isArabicVoice("neural:fake:0"))
        XCTAssertFalse(e.isArabicVoice("neural:en-fake:0"))
    }

    // MARK: - marks, stop, sound

    /// Each index mark is reported after the sound of the text before it: the text between two marks is one call.
    func testIndexMarksFollowTheirText() throws {
        let fake = FakeNeural()
        let spoken = speak(ssml(#"مرحبا بكم <mark name="m1"/>في تطبيق فصيح<mark name="m2"/>"#), primary: "neural:fake:0", neural: fake)
        XCTAssertEqual(fake.calls.count, 2, "\(fake.calls)")
        XCTAssertEqual(spoken.sink.marks.map(\.1), ["m1", "m2"])
        XCTAssertEqual(spoken.sink.marks.map(\.0), [fake.samplesPerCall, 2 * fake.samplesPerCall])
        XCTAssertEqual(spoken.sink.samples.count, 2 * fake.samplesPerCall)
    }

    /// A stop ends a neural voice's speech at once.
    func testCancellationStopsANeuralVoice() throws {
        let fake = FakeNeural()
        fake.endless = true
        let token = CancelToken()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { token.cancel() }
        let start = Date()
        let spoken = speak(SpeechSequence(text: "مرحبا بكم. ثم أهلا وسهلا"), primary: "neural:fake:0", neural: fake, cancel: token)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
        XCTAssertEqual(fake.calls.count, 1, "the next sentence is not started")
        XCTAssertGreaterThan(spoken.sink.samples.count, 0)
        // cancelled before it starts: nothing at all
        let none = FakeNeural()
        let done = CancelToken()
        done.cancel()
        let silent = speak(SpeechSequence(text: "مرحبا"), primary: "neural:fake:0", neural: none, cancel: done)
        XCTAssertTrue(none.calls.isEmpty)
        XCTAssertTrue(silent.sink.samples.isEmpty)
    }

    /// The utterance's volume on Apple's scale, applied to the voice's own sound and nothing else (no output stage, no
    /// silence gate); the voice is given its own volume.
    func testVolumeOnApplesScale() throws {
        let fake = FakeNeural()
        var half = SpeechSequence(text: "مرحبا")
        half.volume = 0.5
        let spoken = speak(half, primary: "neural:fake:0", neural: fake)
        XCTAssertEqual(fake.calls.first?.volume, 50)
        let g = OutputVolume.gain(forVolume: 0.5)
        XCTAssertEqual(Set(spoken.sink.samples), [Int16((Float(fake.level) * g).rounded())])
        let full = speak(SpeechSequence(text: "مرحبا"), primary: "neural:fake:0", neural: FakeNeural())
        XCTAssertEqual(Set(full.sink.samples), [fake.level])
    }

    /// A voice that fails is heard as the short low tone of a refused message, and its marks are still reported.
    func testAFailingNeuralVoice() throws {
        let fake = FakeNeural()
        fake.fails = true
        let spoken = speak(ssml(#"مرحبا <mark name="m1"/>"#), primary: "neural:fake:0", neural: fake)
        XCTAssertEqual(spoken.sink.marks.map(\.1), ["m1"])
        XCTAssertEqual(spoken.sink.samples.count, 24000 * 40 / 1000)
    }

    // MARK: - a neural voice that cannot start (2.21, 2.22)

    /// tests/test_neural_fallback.py (62c171d): the chosen English neural voice cannot start: its Latin text is read by
    /// Fasih's own English voice, with its front end, instead of being left out; the neural voice is not tried again for
    /// every piece (a minute later), and the failure is reported once.
    func testAnEnglishNeuralVoiceThatCannotStart() throws {
        let fake = FakeNeural()
        fake.languages["neural:en-broken:0"] = "en_US"
        fake.cannotStart = ["neural:en-broken:0"]
        var o = SpeakOptions()
        o.secondaryVoice = "neural:en-broken:0"
        var reported: [String] = []
        Self.engine.report = { reported.append($0) }
        defer { Self.engine.report = nil }
        for _ in 0..<2 {
            let spoken = speak(SpeechSequence(text: "ذهب الطالب إلى المدرسة، وقال: Hello my friend, it's 9:30 AM."), primary: "Aseel",
                               options: o, neural: fake)
            XCTAssertTrue(fake.calls.isEmpty, "\(fake.calls)")
            XCTAssertTrue(spoken.messages.contains { $0.hasPrefix("Bdl:") && $0.contains("Hello my friend") && $0.contains("nine thirty") },
                          "\(spoken.messages)")
            XCTAssertTrue(spoken.messages.contains { $0.hasPrefix("Aseel:") && Self.hasArabic($0) }, "\(spoken.messages)")
        }
        XCTAssertEqual(fake.starts, ["neural:en-broken:0"], "tried once, then not again for a minute")
        XCTAssertEqual(reported.count, 2, "\(reported)")   // the start's error, and the stand-in, once
        XCTAssertTrue(reported.allSatisfy { !$0.contains("Hello") && !$0.contains("الطالب") }, "no text in the log: \(reported)")
    }

    /// tests/test_neural_fallback.py (055a55c): the main voice, a neural voice, cannot start: an installed Arabic voice
    /// (Aseel first) reads instead of silence, the marks are still reported, and the chosen voice stays the voice.
    func testAMainNeuralVoiceThatCannotStart() throws {
        let fake = FakeNeural()
        fake.languages["neural:broken:0"] = "ar"
        fake.cannotStart = ["neural:broken:0"]
        var reported: [String] = []
        Self.engine.report = { reported.append($0) }
        defer { Self.engine.report = nil }
        for k in 0..<2 {
            let spoken = speak(ssml(#"ذهب الطالب إلى المدرسة. <mark name="m1"/>ثم عاد"#), primary: "neural:broken:0", neural: fake)
            XCTAssertTrue(fake.calls.isEmpty)
            XCTAssertTrue(spoken.messages.allSatisfy { $0.hasPrefix("Aseel:") } && !spoken.messages.isEmpty, "\(k): \(spoken.messages)")
            XCTAssertTrue(spoken.messages.joined().contains("مَدْرَسَ") || spoken.messages.joined().contains("مدرس"), "\(spoken.messages)")
            XCTAssertEqual(spoken.sink.marks.map(\.1), ["m1"])
            XCTAssertGreaterThan(spoken.sink.samples.count, 24000)
        }
        XCTAssertEqual(reported.filter { $0.contains("Aseel reads instead") }.count, 1, "said once: \(reported)")
        XCTAssertEqual(Self.engine.fallbackArabicVoice(), "Aseel")
    }

    /// 346d4fd, 2.21: a voice of another language saved as Fasih's voice (an English neural voice, Bdl) never reads
    /// Arabic: the host gives the engine an Arabic voice for it.
    func testTheMainVoiceIsArabic() throws {
        let fake = FakeNeural()
        let e = Self.engineWith(fake)
        XCTAssertEqual(SynthesisHost.resolveMain("neural:en-fake:0", in: e), "Aseel")
        XCTAssertEqual(SynthesisHost.resolveMain("Bdl", in: e), "Aseel")
        XCTAssertEqual(SynthesisHost.resolveMain("Elise", in: e), "Aseel")
        XCTAssertEqual(SynthesisHost.resolveMain("neural:fake:1", in: e), "neural:fake:1")
        XCTAssertEqual(SynthesisHost.resolveMain("Riad", in: e), "Riad")
        XCTAssertEqual(SynthesisHost.resolveMain("No Such Voice", in: e), "Aseel")
        // a voice the system asks for by name is still spoken with
        XCTAssertEqual(SynthesisHost.resolve("Bdl", in: e), "Bdl")
    }

    // MARK: - prosody

    /// The app's sliders as they are; the system's rate and pitch as factors, on the neural voices' scale; rate boost
    /// passed on (the neural voices' own 2.3x); the fastest kept within what WSOLA does.
    func testProsody() throws {
        XCTAssertEqual(NeuralProsodyRequest(.nvda(rate: 50, pitch: 50, volume: 50, rateBoost: false)),
                       NeuralProsodyRequest(rate: 50, pitch: 50, volume: 50, rateBoost: false))
        XCTAssertEqual(NeuralProsodyRequest(.nvda(rate: 30, pitch: 70, volume: 80, rateBoost: true)),
                       NeuralProsodyRequest(rate: 30, pitch: 70, volume: 80, rateBoost: true))
        XCTAssertEqual(NeuralProsodyRequest(.nvda(rate: 100, pitch: 0, volume: 20, rateBoost: false)),
                       NeuralProsodyRequest(rate: 100, pitch: 0, volume: 50, rateBoost: false))
        var system = SynthParams.system(rateBoost: false)
        system.relativeRate *= 1.9
        XCTAssertEqual(NeuralProsodyRequest(system).rate, 96)
        system.relativePitch = 0.8
        XCTAssertEqual(NeuralProsodyRequest(system).pitch, 11)
        var boosted = SynthParams.system(rateBoost: true)
        boosted.relativeRate *= 1.9
        XCTAssertEqual(NeuralProsodyRequest(boosted), NeuralProsodyRequest(rate: 96, pitch: 50, volume: 50, rateBoost: true))
        // VoiceOver's fastest with rate boost: kept at 5x / 2.3 before the boost
        boosted.relativeRate = SynthParams.rateBoostFactor * 6
        XCTAssertEqual(NeuralProsodyRequest(boosted).rate, Int((50 + 50 * log2(5.0 / 2.3)).rounded()))
        // through the engine: VoiceOver's 190% and its pitch
        let fake = FakeNeural()
        var seq = SpeechSequence(text: "مرحبا")
        seq.rate = 1.9
        var o = SpeakOptions()
        o.params = .system(rateBoost: true)
        _ = speak(seq, primary: "neural:fake:0", options: o, neural: fake)
        XCTAssertEqual(fake.calls.first.map { [$0.rate, $0.pitch, $0.volume] }, [96, 50, 50])
        XCTAssertEqual(fake.calls.first?.rateBoost, true)
    }

    // MARK: - other voices unchanged

    /// The RHVoice voices sound exactly as without neural voices: the same samples and marks, whether neural voices are
    /// there or not, for Arabic, Latin, numbers, spelling, marks, pauses and VoiceOver's SSML.
    func testOtherVoicesAreUnchanged() throws {
        let cases: [(SpeechSequence, String)] = [
            (SpeechSequence(text: "السلام عليكم ورحمة الله وبركاته. مرحبا بكم في فصيح."), "Aseel"),
            (SpeechSequence(text: "اضغط Ctrl+C لنسخ النص، ثم افتح ملف report.pdf في الساعة 10:45"), "Riad"),
            (ssml(#"حرف <say-as interpret-as="characters">بA5</say-as> ثم <mark name="m1"/>نهاية<break time="300ms"/>تم"#), "Aseel"),
            (ssml(#"<prosody rate="189.99995%" volume="-6.02dB"><s><lang xml:lang="ar-SA">زر موافق</lang></s><s>Done</s></prosody>"#), "Aseel"),
            (ssml(#"<lang xml:lang="en-US">Hello مرحبا 25%</lang>"#), "Bdl"),
        ]
        for (k, (seq, voice)) in cases.enumerated() {
            let plain = speak(seq, primary: voice, neural: nil)
            let with = speak(seq, primary: voice, neural: FakeNeural())
            XCTAssertGreaterThan(plain.sink.samples.count, 1000, "case \(k)")
            XCTAssertEqual(plain.sink.samples, with.sink.samples, "case \(k)")
            XCTAssertEqual(plain.sink.marks.map(\.0), with.sink.marks.map(\.0), "case \(k)")
            XCTAssertEqual(plain.sink.marks.map(\.1), with.sink.marks.map(\.1), "case \(k)")
            XCTAssertEqual(plain.messages, with.messages, "case \(k)")
        }
    }

    /// Warming: RHVoice's voices as before, a neural voice by its provider.
    func testWarmingANeuralVoice() throws {
        let fake = FakeNeural()
        let e = Self.engineWith(fake)
        e.warm(["neural:fake:0", "Aseel"])
        XCTAssertEqual(fake.warmed, ["neural:fake:0"])
        e.neuralVoices = nil
    }

    static func engineWith(_ fake: FakeNeural) -> SpeechEngine {
        engine.neuralVoices = fake
        return engine
    }

    override func tearDown() {
        Self.engine.neuralVoices = nil
        super.tearDown()
    }
}
