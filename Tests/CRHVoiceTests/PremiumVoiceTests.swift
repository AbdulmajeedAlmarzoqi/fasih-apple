import CRHVoice
import Darwin
import Foundation
import XCTest

/// A premium (unit-selection) voice of Fasih 2.0 speaking through RHVoice's C API: Opus decoding,
/// unit selection, joins, sonic for rate and pitch. Opt-in, as a voice is 150-230 MB:
///   FASIH_PREMIUM_VOICE  an installed premium voice's data folder (voice.info, units.bin, audio.opa...),
///                        e.g. the one PremiumPackTests keeps with FASIH_PREMIUM_OUT
/// Prints the time to the first sound and the process's memory footprint, the figures the speech
/// extension's memory limit depends on. WAV files go to .build-rhvoice-work/wav/.
final class PremiumVoiceTests: XCTestCase {
    static let sentence = "ذَهَبَ ٱلْوَلَدُ إِلَى ٱلْمَدْرَسَةِ فِي ٱلصَّبَاحِ ٱلْبَاكِرِ."
    static let paragraph = """
        كَانَ ٱلْجَوُّ جَمِيلًا، وَٱلشَّمْسُ مُشْرِقَةً فِي ٱلسَّمَاءِ. قَرَأَ ٱلْمُعَلِّمُ قِصَّةً قَصِيرَةً، \
        وَٱسْتَمَعَ ٱلطُّلَّابُ إِلَيْهَا بِٱهْتِمَامٍ كَبِيرٍ. هَلْ فَهِمْتُمُ ٱلْقِصَّةَ؟
        """

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    func voiceName(_ folder: URL) throws -> String {
        let info = try String(contentsOf: folder.appendingPathComponent("voice.info"), encoding: .utf8)
        let line = try XCTUnwrap(info.split(separator: "\n").first { $0.hasPrefix("name=") })
        return String(line.dropFirst(5))
    }

    func testPremiumVoiceSpeaks() throws {
        guard let path = ProcessInfo.processInfo.environment["FASIH_PREMIUM_VOICE"] else {
            throw XCTSkip("set FASIH_PREMIUM_VOICE to an installed premium voice's data folder")
        }
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
        let layout = try DataLayout()
        defer { layout.remove() }
        let folder = URL(fileURLWithPath: path)
        let name = try voiceName(folder)
        let before = Self.footprintMB()
        let engine = try XCTUnwrap(Engine(dataPath: layout.data.path, configPath: layout.config.path, resourcePaths: [folder.path]))
        XCTAssertTrue(engine.voices.contains { $0.name == name && $0.language.lowercased().hasPrefix("ar") }, "\(engine.voices.map { "\($0.name) \($0.language)" })")

        // first message: loads the unit table
        let t0 = Date()
        let first = engine.speak(Self.sentence, voice: name)
        let load = Date().timeIntervalSince(t0)
        let loaded = Self.footprintMB()
        try check(first, "premium-sentence.wav", duration: 1.5...6)
        // words are reported as with the compact voices (the system's word highlighting needs them)
        XCTAssertGreaterThanOrEqual(first.capture.wordStarts, 5, "word_starts")
        XCTAssertEqual(first.capture.words.map(\.sample), first.capture.words.map(\.sample).sorted())

        // later messages: the time to the first sound, from the first audio callback
        let capture = Capture()
        let t1 = DispatchTime.now().uptimeNanoseconds
        let second = engine.speak(Self.paragraph, voice: name, capture: capture)
        let total = Double(DispatchTime.now().uptimeNanoseconds - t1) / 1e9
        try check(second, "premium-paragraph.wav", duration: 5...20)
        let firstSound = capture.firstAudioNanos.map { Double($0 - t1) / 1e9 } ?? -1

        // rate and pitch go through sonic: twice as fast is about half as long
        let fast = engine.speak(Self.paragraph, voice: name) { $0.relative_rate = 2 }
        try check(fast, "premium-fast.wav", duration: 2...10)
        XCTAssertLessThan(fast.capture.duration, second.capture.duration * 0.7)
        let high = engine.speak(Self.sentence, voice: name) { $0.relative_pitch = 1.5 }
        try check(high, "premium-high.wav", duration: 1.5...6)
        // mixed with the English voice, as Fasih's profiles are
        let mixed = engine.speak("مَرْحَبًا Hello", voice: name + "+Bdl")
        XCTAssertEqual(mixed.ok, 1)

        print(String(format: "[premium] %@: first message %.0f ms (loads the voice), paragraph %.0f ms for %.1f s of speech, "
                     + "first sound after %.0f ms; footprint %.0f MB before, %.0f MB with the voice loaded, %.0f MB now",
                     name, load * 1000, total * 1000, second.capture.duration, firstSound * 1000, before, loaded, Self.footprintMB()))
    }

    private func check(_ r: (ok: Int32, capture: Capture), _ wav: String, duration: ClosedRange<Double>,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let c = r.capture
        XCTAssertEqual(r.ok, 1, "RHVoice_speak", file: file, line: line)
        XCTAssertEqual(c.sampleRate, 24000, file: file, line: line)
        XCTAssertTrue(duration.contains(c.duration), "duration \(c.duration) s not in \(duration)", file: file, line: line)
        XCTAssertGreaterThan(Audio.rms(c.samples), 300, "silent?", file: file, line: line)
        XCTAssertLessThan(Audio.clipped(c.samples), c.samples.count / 1000, "clipping", file: file, line: line)
        try Audio.writeWAV(c.samples, sampleRate: c.sampleRate, to: Paths.wav.appendingPathComponent(wav))
    }
}
