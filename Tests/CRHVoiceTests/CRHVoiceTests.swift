import CRHVoice
import Darwin
import Foundation
import XCTest

/// Synthesizes Fasih's voices through RHVoice's C API (Sources/CRHVoice), with the data laid out as
/// Fasih's release build lays it out. WAV files are written to .build-rhvoice-work/wav/ for listening.
/// Needs a Fasih checkout at ../upstream/Fasih (or FASIH_REPO); skipped without one.
final class CRHVoiceTests: XCTestCase {
    static var layout: DataLayout?
    static var engine: Engine?

    // Texts (the voices expect diacritized Arabic).
    static let arabicGreeting = "السَّلَامُ عَلَيْكُمْ وَرَحْمَةُ ٱللَّهِ"
    static let arabicShort = "مَرْحَبًا بِكُمْ"
    static let arabicSentence = "ذَهَبَ ٱلْوَلَدُ إِلَى ٱلْمَدْرَسَةِ فِي ٱلصَّبَاحِ ٱلْبَاكِرِ."
    static let arabicParagraph = """
        ذَهَبَ ٱلْوَلَدُ إِلَى ٱلْمَدْرَسَةِ فِي ٱلصَّبَاحِ ٱلْبَاكِرِ. كَانَ ٱلْجَوُّ جَمِيلًا، وَٱلشَّمْسُ مُشْرِقَةً فِي ٱلسَّمَاءِ. \
        قَرَأَ ٱلْمُعَلِّمُ قِصَّةً قَصِيرَةً، وَٱسْتَمَعَ ٱلطُّلَّابُ إِلَيْهَا بِٱهْتِمَامٍ كَبِيرٍ. ثُمَّ كَتَبُوا مَا فَهِمُوهُ فِي دَفَاتِرِهِمْ.
        """
    static let english = "Hello! This is the Bdl voice, reading English text for Fasih on Apple devices."
    static let french = "Bonjour, je m'appelle Élise. Je lis le texte français pour Fasih, sur l'iPhone et le Mac."

    override class func setUp() {
        super.setUp()
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")   // engine::init_params reads them
        guard let l = try? DataLayout() else { return }
        layout = l
        engine = Engine(dataPath: l.data.path, configPath: l.config.path)
    }

    override class func tearDown() {
        engine = nil
        layout?.remove(); layout = nil
        super.tearDown()
    }

    var layout: DataLayout { Self.layout! }
    var engine: Engine { Self.engine! }

    override func setUpWithError() throws {
        guard Self.layout != nil else { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
        XCTAssertNotNil(Self.engine, "RHVoice_new_tts_engine failed")
        try XCTSkipIf(Self.engine == nil)
    }

    private func callerThread() -> UInt64 {
        var tid: UInt64 = 0
        pthread_threadid_np(nil, &tid)
        return tid
    }

    /// The checks every plain synthesis must pass; writes the WAV.
    @discardableResult
    private func check(_ r: (ok: Int32, capture: Capture), wav: String, duration: ClosedRange<Double>,
                       file: StaticString = #filePath, line: UInt = #line) throws -> Capture {
        let c = r.capture
        XCTAssertEqual(r.ok, 1, "RHVoice_speak", file: file, line: line)
        XCTAssertEqual(c.sampleRate, 24000, "sample rate", file: file, line: line)
        XCTAssertGreaterThanOrEqual(c.sampleRateCalls, 1, file: file, line: line)
        XCTAssertTrue(duration.contains(c.duration), "duration \(c.duration) s not in \(duration)", file: file, line: line)
        let rms = Audio.rms(c.samples), peak = Audio.peak(c.samples)
        XCTAssertGreaterThan(rms, 300, "silent? rms \(rms)", file: file, line: line)
        XCTAssertGreaterThan(peak, 3000, "silent? peak \(peak)", file: file, line: line)
        XCTAssertLessThan(Audio.clipped(c.samples), c.samples.count / 1000, "clipping", file: file, line: line)
        XCTAssertEqual(c.doneCalls, 1, "done callback", file: file, line: line)
        // Callbacks run synchronously inside RHVoice_speak, on the caller's thread.
        XCTAssertEqual(c.threads, [callerThread()], "callback threads", file: file, line: line)
        try Audio.writeWAV(c.samples, sampleRate: c.sampleRate, to: Paths.wav.appendingPathComponent(wav))
        print(String(format: "[CRHVoice] %@: %.2f s, rms %.0f, peak %d, %d play_speech calls, %d sentences, %d words",
                     wav, c.duration, rms, peak, c.playCalls, c.sentenceStarts.count, c.wordStarts))
        return c
    }

    // MARK: - Voices and languages

    func testVoicesFromReleaseLayout() {
        let voices = engine.voices
        print("[CRHVoice] voices:", voices.map { "\($0.name) (\($0.language)\($0.country.map { "-" + $0 } ?? ""))" },
              "profiles:", engine.voiceProfiles, "version:", String(cString: RHVoice_get_version()))
        XCTAssertEqual(Set(voices.map(\.name)), ["Riad", "Aseel", "Elise", "Bdl"])
        let lang = Dictionary(uniqueKeysWithValues: voices.map { ($0.name, $0.language) })
        XCTAssertEqual(lang["Riad"], "ar"); XCTAssertEqual(lang["Aseel"], "ar")
        XCTAssertEqual(lang["Elise"], "fr"); XCTAssertEqual(lang["Bdl"], "en")
        XCTAssertEqual(voices.first { $0.name == "Elise" }?.gender, RHVoice_voice_gender_female)
        XCTAssertEqual(voices.first { $0.name == "Riad" }?.gender, RHVoice_voice_gender_male)
        XCTAssertEqual(String(cString: RHVoice_get_version()), "1.19.2")
        XCTAssertEqual(RHVoice_are_languages_compatible(engine.handle, "ar", "en"), 1)
        XCTAssertEqual(RHVoice_are_languages_compatible(engine.handle, "fr", "en"), 0)
    }

    // MARK: - Synthesis

    func testRiadArabic() throws {
        let c = try check(engine.speak(Self.arabicGreeting, voice: "Riad"), wav: "riad_arabic.wav", duration: 1.0...6.0)
        XCTAssertGreaterThanOrEqual(c.sentenceStarts.count, 1)
        XCTAssertGreaterThanOrEqual(c.wordStarts, 3)
    }

    /// Where RHVoice says each word starts: offsets into the message as it was given, in
    /// UTF-8 bytes or in characters (Unicode scalars), tags counted; with the sample it is
    /// reached at, in order.
    func testWordPositions() throws {
        let ssml = #"<speak><prosody rate="120%">مَرْحَبًا <mark name="m"/>بِكُمْ</prosody> Hello world.</speak>"#
        let c = try check(engine.speak(ssml, voice: "Aseel+Bdl", type: RHVoice_message_ssml), wav: "word_positions.wav", duration: 0.5...8.0)
        let bytes = Array(ssml.utf8), scalars = Array(ssml.unicodeScalars)
        for w in c.words {
            let p = Int(w.position), n = Int(w.length)
            let asBytes = p + n <= bytes.count ? String(decoding: bytes[p..<p + n], as: UTF8.self) : "?"
            let asScalars = p + n <= scalars.count ? String(String.UnicodeScalarView(scalars[p..<p + n])) : "?"
            print("[CRHVoice] word at \(p)+\(n), sample \(w.sample): bytes '\(asBytes)' scalars '\(asScalars)'")
        }
        XCTAssertGreaterThanOrEqual(c.words.count, 4)
        XCTAssertEqual(c.words.map(\.sample), c.words.map(\.sample).sorted())
    }

    func testAseelArabic() throws {
        try check(engine.speak(Self.arabicGreeting, voice: "Aseel"), wav: "aseel_arabic.wav", duration: 1.0...6.0)
    }

    func testBdlEnglish() throws {
        try check(engine.speak(Self.english, voice: "Bdl"), wav: "bdl_english.wav", duration: 2.5...10.0)
    }

    func testEliseFrench() throws {
        try check(engine.speak(Self.french, voice: "Elise"), wav: "elise_french.wav", duration: 3.0...12.0)
    }

    func testRiadParagraph() throws {
        try check(engine.speak(Self.arabicParagraph, voice: "Riad"), wav: "riad_paragraph.wav", duration: 8.0...40.0)
    }

    // MARK: - Rate, pitch and volume through RHVoice_synth_params

    func testSynthParams() throws {
        let text = Self.arabicSentence
        let base = engine.speak(text, voice: "Riad").capture
        let fast = engine.speak(text, voice: "Riad") { $0.absolute_rate = 1 }.capture           // max_rate: 2
        let slow = engine.speak(text, voice: "Riad") { $0.absolute_rate = -1 }.capture          // min_rate: 0.5
        let clippedBoost = engine.speak(text, voice: "Riad") { $0.absolute_rate = 1; $0.relative_rate = 2.5 }.capture
        let boost = engine.speak(text, voice: "Riad") {                                          // 2 * 2.5 = 5 (the hard limit)
            $0.absolute_rate = 1; $0.relative_rate = 2.5
            $0.flags = Int32(RHVoice_synth_flag_dont_clip_rate.rawValue)
        }.capture
        let boost25 = engine.speak(text, voice: "Riad") {                                        // 1 * 2.5, as NVDA's rate boost
            $0.relative_rate = 2.5; $0.flags = Int32(RHVoice_synth_flag_dont_clip_rate.rawValue)
        }.capture
        let high = engine.speak(text, voice: "Riad") { $0.absolute_pitch = 1 }.capture          // max_pitch: 2
        let low = engine.speak(text, voice: "Riad") { $0.absolute_pitch = -1 }.capture          // min_pitch: 0.5
        let loud = engine.speak(text, voice: "Riad") { $0.absolute_volume = 1 }.capture         // max_volume: 2
        let quiet = engine.speak(text, voice: "Riad") { $0.absolute_volume = -1 }.capture       // min_volume: 0.25
        let quiet2 = engine.speak(text, voice: "Riad") { $0.relative_volume = 0.5 }.capture

        let d = base.duration
        let f0 = Audio.medianF0(base.samples, sampleRate: 24000, minHz: 40)!
        let report: [(String, Capture)] = [("base", base), ("fast", fast), ("slow", slow), ("clippedBoost", clippedBoost),
                                           ("boost x5", boost), ("boost x2.5", boost25), ("high", high), ("low", low),
                                           ("loud", loud), ("quiet", quiet), ("quiet2", quiet2)]
        for (name, c) in report {
            let p = Audio.medianF0(c.samples, sampleRate: 24000, minHz: 40) ?? 0
            print(String(format: "[CRHVoice] params %@: %.2f s (x%.2f), F0 %.0f Hz (x%.2f), rms %.0f (x%.2f), clipped %d",
                         name, c.duration, c.duration / d, p, p / f0, Audio.rms(c.samples),
                         Audio.rms(c.samples) / Audio.rms(base.samples), Audio.clipped(c.samples)))
        }
        XCTAssertEqual(fast.duration / d, 0.5, accuracy: 0.12)
        XCTAssertEqual(slow.duration / d, 2.0, accuracy: 0.4)
        XCTAssertEqual(clippedBoost.duration, fast.duration, accuracy: d * 0.03, "without the flag the rate is clipped to max_rate")
        XCTAssertEqual(boost.duration / d, 0.2, accuracy: 0.08, "dont_clip_rate lets the rate reach 5")
        XCTAssertEqual(boost25.duration / d, 0.4, accuracy: 0.1)
        XCTAssertEqual(Audio.medianF0(high.samples, sampleRate: 24000, minHz: 40)! / f0, 2.0, accuracy: 0.35)
        XCTAssertEqual(Audio.medianF0(low.samples, sampleRate: 24000, minHz: 40)! / f0, 0.5, accuracy: 0.15)
        XCTAssertGreaterThan(Audio.rms(loud.samples) / Audio.rms(base.samples), 1.4)
        XCTAssertEqual(Audio.rms(quiet.samples) / Audio.rms(base.samples), 0.25, accuracy: 0.05)
        XCTAssertEqual(Audio.rms(quiet2.samples) / Audio.rms(base.samples), 0.5, accuracy: 0.05)
        for (name, c) in [("fast", fast), ("slow", slow), ("boost_x5", boost), ("boost_x2.5", boost25),
                          ("pitch_high", high), ("pitch_low", low), ("volume_loud", loud), ("volume_quiet", quiet)] {
            try Audio.writeWAV(c.samples, sampleRate: 24000, to: Paths.wav.appendingPathComponent("riad_params_\(name).wav"))
        }
    }

    // MARK: - SSML

    func testSSMLProsody() throws {
        let t = Self.arabicSentence
        func ssml(_ attrs: String) -> Capture {
            let x = attrs.isEmpty ? "<speak>\(t)</speak>" : "<speak><prosody \(attrs)>\(t)</prosody></speak>"
            let r = engine.speak(x, voice: "Riad", type: RHVoice_message_ssml)
            XCTAssertEqual(r.ok, 1)
            return r.capture
        }
        let base = ssml(""), fast = ssml("rate=\"200%\""), slower = ssml("rate=\"-25%\""), keyword = ssml("rate=\"x-fast\"")
        let high = ssml("pitch=\"150%\""), soft = ssml("volume=\"50%\"")
        let plain = engine.speak(t, voice: "Riad").capture
        let d = base.duration
        let f0 = Audio.medianF0(base.samples, sampleRate: 24000, minHz: 40)!
        for (name, c) in [("base", base), ("rate 200%", fast), ("rate -25%", slower), ("rate x-fast", keyword),
                          ("pitch 150%", high), ("volume 50%", soft)] {
            print(String(format: "[CRHVoice] ssml %@: %.2f s (x%.2f), F0 x%.2f, rms x%.2f", name, c.duration, c.duration / d,
                         (Audio.medianF0(c.samples, sampleRate: 24000, minHz: 40) ?? 0) / f0,
                         Audio.rms(c.samples) / Audio.rms(base.samples)))
        }
        XCTAssertEqual(base.samples, plain.samples, "<speak> alone changes nothing")
        XCTAssertEqual(fast.duration / d, 0.5, accuracy: 0.12)
        XCTAssertEqual(slower.duration / d, 1.33, accuracy: 0.2)
        XCTAssertEqual(keyword.duration / d, 1.0, accuracy: 0.02, "keywords (x-fast...) are ignored: only percentages work")
        XCTAssertEqual(Audio.medianF0(high.samples, sampleRate: 24000, minHz: 40)! / f0, 1.5, accuracy: 0.25)
        XCTAssertEqual(Audio.rms(soft.samples) / Audio.rms(base.samples), 0.5, accuracy: 0.05)
        // <prosody> multiplies relative_rate; the result is clipped like the synth params (dont_clip_rate lifts that).
        let veryFast = engine.speak("<speak><prosody rate=\"300%\">\(t)</prosody></speak>", voice: "Riad",
                                    type: RHVoice_message_ssml) { $0.relative_rate = 1.5 }.capture
        XCTAssertEqual(veryFast.duration, fast.duration, accuracy: d * 0.03, "clipped to max_rate 2")
        try Audio.writeWAV(fast.samples, sampleRate: 24000, to: Paths.wav.appendingPathComponent("riad_ssml_rate200.wav"))
        try Audio.writeWAV(high.samples, sampleRate: 24000, to: Paths.wav.appendingPathComponent("riad_ssml_pitch150.wav"))
    }

    func testSSMLMark() throws {
        let x = "<speak>\(Self.arabicGreeting).<mark name=\"middle\"/> \(Self.arabicShort).<mark name=\"end\"/></speak>"
        let c = try check(engine.speak(x, voice: "Riad", type: RHVoice_message_ssml), wav: "riad_ssml_marks.wav",
                          duration: 1.5...10.0)
        XCTAssertEqual(c.marks.map(\.name), ["middle", "end"])
        if c.marks.count == 2 {
            // reported when playback reaches them: after the first sentence's audio, and at the end
            XCTAssertGreaterThan(c.marks[0].sample, c.samples.count / 4)
            XCTAssertLessThan(c.marks[0].sample, c.samples.count * 3 / 4)
            XCTAssertGreaterThan(c.marks[1].sample, c.samples.count * 3 / 4)
            print("[CRHVoice] marks at", c.marks.map { String(format: "%.2f s", Double($0.sample) / 24000) },
                  String(format: "of %.2f s", c.duration))
        }
    }

    // MARK: - Cancelling

    func testCancelFromPlayCallback() throws {
        let full = engine.speak(Self.arabicParagraph, voice: "Riad").capture
        let c = Capture()
        c.stopAfter = 24000 * 3 / 10   // stop after 0.3 s of audio
        let t0 = now()
        let r = engine.speak(Self.arabicParagraph, voice: "Riad", capture: c)
        let t1 = now()
        print(String(format: "[CRHVoice] cancel: RHVoice_speak returned %d %.1f ms after play_speech returned 0; " +
                     "%d of %d samples delivered; done called %d time(s); whole call %.1f ms",
                     r.ok, ms(c.stoppedNanos ?? t1, t1), c.samples.count, full.samples.count, c.doneCalls, ms(t0, t1)))
        XCTAssertNotNil(c.stoppedNanos)
        XCTAssertLessThan(c.samples.count, full.samples.count / 4)
        XCTAssertLessThan(ms(c.stoppedNanos ?? t1, t1), 50, "stop is noticed at once")
        try Audio.writeWAV(c.samples, sampleRate: 24000, to: Paths.wav.appendingPathComponent("riad_cancelled.wav"))
        // The engine is fine afterwards and synthesis is deterministic.
        let again = engine.speak(Self.arabicParagraph, voice: "Riad").capture
        XCTAssertEqual(again.samples, full.samples)
    }

    // MARK: - Engines

    func testSecondEngineAndReuse() throws {
        let reference = engine.speak(Self.arabicGreeting, voice: "Riad").capture.samples
        XCTAssertEqual(engine.speak(Self.arabicGreeting, voice: "Riad").capture.samples, reference, "deterministic")
        var second: Engine? = Engine(dataPath: layout.data.path, configPath: layout.config.path)
        XCTAssertNotNil(second)
        XCTAssertEqual(second?.speak(Self.arabicGreeting, voice: "Riad").capture.samples, reference)
        // Both engines at once, on two threads; and one engine used from two threads at once.
        for engines in [[engine, second!], [engine, engine]] {
            var out = [[Int16]](repeating: [], count: 2)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: 2) { i in
                let s = engines[i].speak(Self.arabicGreeting, voice: "Riad").capture.samples
                lock.lock(); out[i] = s; lock.unlock()
            }
            XCTAssertEqual(out[0], reference); XCTAssertEqual(out[1], reference)
        }
        second = nil
        let third = Engine(dataPath: layout.data.path, configPath: layout.config.path)
        XCTAssertEqual(third?.speak(Self.arabicGreeting, voice: "Riad").capture.samples, reference)
        XCTAssertEqual(third?.speak(Self.french, voice: "Elise").ok, 1)
    }

    /// Each language and voice directory passed on its own through resource_paths, with no data_path:
    /// the voices can live anywhere (an App Group container) and the languages elsewhere (the bundle).
    /// Also shows what the engine reads from a voice directory (voice.params, ms_gain.txt).
    func testResourcePathsWithoutDataPath() throws {
        let fm = FileManager.default
        let group = layout.root.appendingPathComponent("app-group/voices")
        try fm.createDirectory(at: group, withIntermediateDirectories: true)
        let riadSrc = Paths.fasih.appendingPathComponent("voices/Riad")
        let riad = group.appendingPathComponent("riad-anywhere")   // the directory name does not matter
        try DataLayout.copyFasihVoice(riadSrc, to: riad)
        // variants of Riad under other names, to see what each file does
        let noMS = group.appendingPathComponent("no-ms"), loud = group.appendingPathComponent("loud"),
            noBeta = group.appendingPathComponent("no-beta")
        try DataLayout.copyFasihVoice(riadSrc, to: noMS, msGain: false)
        try DataLayout.copyFasihVoice(riadSrc, to: loud)
        try DataLayout.copyFasihVoice(riadSrc, to: noBeta)
        try DataLayout.setParam(noMS.appendingPathComponent("voice.info"), "name", "RiadNoMS")
        try DataLayout.setParam(loud.appendingPathComponent("voice.info"), "name", "RiadLoud")
        try DataLayout.setParam(loud.appendingPathComponent("voice.params"), "gain", "1.4")
        try DataLayout.setParam(noBeta.appendingPathComponent("voice.info"), "name", "RiadNoBeta")
        try DataLayout.setParam(noBeta.appendingPathComponent("voice.params"), "beta", "0")
        try DataLayout.setReadOnly(group)

        let langs = ["Arabic", "French", "English"].map { layout.languages.appendingPathComponent($0).path }
        let voiceDirs = [riad, noMS, loud, noBeta].map(\.path) + [layout.voices.appendingPathComponent("Elise").path]
        let e = try XCTUnwrap(Engine(dataPath: nil, configPath: layout.config.path, resourcePaths: langs + voiceDirs))
        XCTAssertEqual(Set(e.voices.map(\.name)), ["Riad", "RiadNoMS", "RiadLoud", "RiadNoBeta", "Elise"])

        let reference = engine.speak(Self.arabicGreeting, voice: "Riad").capture.samples
        XCTAssertEqual(e.speak(Self.arabicGreeting, voice: "Riad").capture.samples, reference)
        let msOff = e.speak(Self.arabicGreeting, voice: "RiadNoMS").capture.samples
        let gain2 = e.speak(Self.arabicGreeting, voice: "RiadLoud").capture.samples
        let beta0 = e.speak(Self.arabicGreeting, voice: "RiadNoBeta").capture.samples
        XCTAssertEqual(msOff.count, reference.count)
        XCTAssertNotEqual(msOff, reference, "ms_gain.txt next to voice.data turns the modulation postfilter on")
        XCTAssertEqual(Audio.rms(gain2) / Audio.rms(reference), 2.0, accuracy: 0.15, "voice.params gain 1.4 vs 0.7")
        XCTAssertNotEqual(beta0, reference, "voice.params beta is the postfilter strength")
        print(String(format: "[CRHVoice] ms_gain off: rms x%.3f; gain 1.4: rms x%.2f; beta 0: rms x%.3f",
                     Audio.rms(msOff) / Audio.rms(reference), Audio.rms(gain2) / Audio.rms(reference),
                     Audio.rms(beta0) / Audio.rms(reference)))
        try Audio.writeWAV(msOff, sampleRate: 24000, to: Paths.wav.appendingPathComponent("riad_no_ms_postfilter.wav"))

        // A voice whose language is not loaded is dropped; no voices at all is an error.
        XCTAssertNil(Engine(dataPath: nil, configPath: layout.config.path, resourcePaths: [langs[1], riad.path]))
        // config_path is mandatory in this build (CONFIG_PATH is ""): NULL or "" makes RHVoice_new_tts_engine fail.
        XCTAssertNil(Engine(dataPath: layout.data.path, configPath: nil))
        XCTAssertNil(Engine(dataPath: layout.data.path, configPath: ""))
        try DataLayout.setReadOnly(group, false)
    }

    // MARK: - Speed

    func testLatencyAndRealTimeFactor() throws {
        #if DEBUG
        let config = "debug"
        #else
        let config = "release"
        #endif
        var lines: [String] = ["configuration: \(config)"]
        func log(_ s: String) { lines.append(s); print("[CRHVoice] \(s)") }

        let m0 = Memory.footprintMB
        let t0 = now()
        let e = try XCTUnwrap(Engine(dataPath: layout.data.path, configPath: layout.config.path))
        let t1 = now()
        log(String(format: "engine creation (4 voices, 3 languages): %.1f ms; footprint %.0f -> %.0f MB",
                   ms(t0, t1), m0, Memory.footprintMB))

        func firstAudio(_ text: String, _ voice: String) -> (ttfa: Double, total: Double, audio: Double) {
            let c = Capture()
            let s = now()
            e.speak(text, voice: voice, capture: c)
            let end = now()
            return (ms(s, c.firstAudioNanos ?? end), ms(s, end), c.duration)
        }
        let cold = firstAudio(Self.arabicShort, "Riad")
        log(String(format: "Riad cold (loads voice.data): first audio %.1f ms, whole phrase %.1f ms for %.2f s; footprint %.0f MB",
                   cold.ttfa, cold.total, cold.audio, Memory.footprintMB))
        var warm: [Double] = [], warmTotal: [Double] = []
        for _ in 0..<7 {
            let w = firstAudio(Self.arabicShort, "Riad")
            warm.append(w.ttfa); warmTotal.append(w.total)
        }
        warm.sort(); warmTotal.sort()
        log(String(format: "Riad warm, \"%@\": first audio median %.1f ms (min %.1f, max %.1f), whole phrase median %.1f ms",
                   Self.arabicShort, warm[3], warm[0], warm[6], warmTotal[3]))
        let sentence = firstAudio(Self.arabicParagraph, "Riad")
        log(String(format: "Riad warm, paragraph: first audio %.1f ms", sentence.ttfa))
        for v in ["Elise", "Bdl"] {
            let text = v == "Elise" ? Self.french : Self.english
            let c = firstAudio(text, v), w = firstAudio(text, v)
            log(String(format: "%@ cold first audio %.1f ms, warm %.1f ms; footprint now %.0f MB",
                       v, c.ttfa, w.ttfa, Memory.footprintMB))
        }

        var rtfs: [Double] = []
        var audio = 0.0
        for _ in 0..<3 {
            let c = Capture()
            let s = now()
            e.speak(Self.arabicParagraph, voice: "Riad", capture: c)
            let secs = Double(now() - s) / 1e9
            audio = c.duration
            rtfs.append(secs / c.duration)
        }
        rtfs.sort()
        log(String(format: "Riad paragraph: %.2f s of audio, real-time factor median %.3f (best %.3f) = %.0fx real time",
                   audio, rtfs[1], rtfs[0], 1 / rtfs[1]))
        let boost = Capture()
        let s = now()
        e.speak(Self.arabicParagraph, voice: "Riad", capture: boost) {
            $0.relative_rate = 2.5; $0.flags = Int32(RHVoice_synth_flag_dont_clip_rate.rawValue)
        }
        log(String(format: "Riad paragraph at relative_rate 2.5 (dont_clip_rate): %.2f s of audio in %.0f ms",
                   boost.duration, ms(s, now())))

        try FileManager.default.createDirectory(at: Paths.wav, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n")
            .write(to: Paths.wav.appendingPathComponent("perf-\(config).txt"), atomically: true, encoding: .utf8)
        #if !DEBUG
        XCTAssertLessThan(rtfs[1], 0.5)
        XCTAssertLessThan(warm[3], 150)
        #endif
    }
}
