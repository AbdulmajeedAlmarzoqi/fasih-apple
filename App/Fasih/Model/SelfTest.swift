#if DEBUG
import AVFoundation
import FasihKit
import Foundation

/// A check of Fasih as a system voice on the device itself, run when the app is launched
/// with `-FasihSelfTest` (for development; nothing runs otherwise). It asks the system for
/// Fasih's voices and has AVSpeechSynthesizer speak through the extension into a buffer,
/// then writes `selftest.json` to the app's Documents folder.
enum SelfTest {
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("-FasihSelfTest") }

    struct Result: Codable {
        var voices: [String] = []
        var cases: [Case] = []
        var marks: [String] = []
        var appGroup = FasihPaths.shared.hasAppGroup
        var voice: String?
        /// Cases the extension never finished (stopped, or ended by the system).
        var timedOut = 0
        /// What the extension last received and how the system set it up (synth-debug.json).
        var extensionInfo: String?
        struct Case: Codable {
            var text: String; var firstBufferMs: Int; var seconds: Double; var rms: Double
            /// The markers the system delivered: kind, the text of its range, its time.
            var markers: [String] = []
            /// How the system ended the utterance: "buffer" (an empty buffer), "didFinish" (the
            /// delegate; iOS 27.3 no longer sends the empty buffer) or "timeout"; and when, after
            /// the request started.
            var endedBy = "timeout"
            var endMs = 0
        }
    }

    final class MarkCollector: NSObject, AVSpeechSynthesizerDelegate {
        var marks: [String] = []
        /// Called on the main queue when the system reports the utterance finished.
        var onFinish: (() -> Void)?
        func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeak marker: AVSpeechSynthesisMarker, utterance: AVSpeechUtterance) {
            if marker.mark == .bookmark { marks.append(marker.bookmarkName) }
        }
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            DispatchQueue.main.async { self.onFinish?() }
        }
    }

    @MainActor
    static func run() async {
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        var result = Result()
        var fasih: [AVSpeechSynthesisVoice] = []
        for _ in 0..<20 {   // the system may take a moment to list the voices after install
            fasih = AVSpeechSynthesisVoice.speechVoices().filter { $0.identifier.contains(SystemVoices.prefix) }
            if !fasih.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        result.voices = fasih.map { "\($0.name) | \($0.language) | \($0.identifier)" }
        let synth = AVSpeechSynthesizer()
        let collector = MarkCollector()
        synth.delegate = collector
        // -FasihSelfTestVoice NAME: another voice, by part of its name or by its id (e.g. haytham-premium)
        let args = ProcessInfo.processInfo.arguments
        let wanted = args.firstIndex(of: "-FasihSelfTestVoice").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        // -FasihSelfTestAudio: each case's audio, as the system hands it over, saved as selftest-N.wav in Documents
        let saveAudio = args.contains("-FasihSelfTestAudio")
        result.voice = wanted
        if let voice = wanted.flatMap({ w in fasih.first { $0.name.contains(w) || $0.identifier.hasSuffix("." + w) } }) ?? fasih.first {
            result.voice = voice.name
            let texts = ["السلام عليكم ورحمة الله وبركاته. مرحبا بكم في فصيح.", "زر موافق",
                         "اضغط Ctrl+C لنسخ النص", #"<speak>أول <mark name="here"/>ثاني</speak>"#,
                         "ذهب الولد إلى المدرسة في الساعة 7:30 صباحا. Hello world! ثم عاد إلى البيت عام 2026م.\nفقرة ثانية & أخيرة.",
                         // Fasih 2.1: a question, the Uthmani script, times and counts, English and French front ends
                         "هل أنت بخير؟", "مَٰلِكِ يَوْمِ ٱلدِّينِ ۝ إِيَّاكَ نَعْبُدُ وَإِيَّاكَ نَسْتَعِينُ",
                         "الاجتماع الساعة 12:45 والمكالمة مدتها 0:05، ولديك 1 رسالة و2 رسالة.",
                         "Read more about the record, then close the window. Ctrl+Alt+Del costs $12.50.",
                         "Le week-end, je lis des podcasts sur YouTube. Louis XIV, 21 km, 25 °C.",
                         // short items one after another, as VoiceOver reads them while moving through a screen
                         "الإعدادات", "زر", "تسهيلات الاستخدام", "عام", "الشاشة والإضاءة", "خلفية الشاشة",
                         // the same at VoiceOver's faster rates (the speed changer at work)
                         #"<speak><prosody rate="200%">تسهيلات الاستخدام. الإعدادات، زر. ذهب الطالب إلى المدرسة صباحا.</prosody></speak>"#,
                         #"<speak><prosody rate="370%">تسهيلات الاستخدام. الإعدادات، زر. ذهب الطالب إلى المدرسة صباحا.</prosody></speak>"#,
                         // one sentence of 2,000 characters: the most a voice is given, and its memory (FastPitch's grows with
                         // the square of the piece, so it must be cut)
                         String(repeating: "ذهب الطالب إلى المدرسة صباحا وقرأ كتابا جميلا ثم عاد ", count: 37),
                         // last: the extension's memory after all of the above (reported as each request starts)
                         "انتهى."]
            for (index, text) in texts.enumerated() {
                let u = text.hasPrefix("<speak>") ? AVSpeechUtterance(ssmlRepresentation: text)! : AVSpeechUtterance(string: text)
                u.voice = voice
                let start = Date()
                var first: Date?
                var sum = 0.0, count = 0
                var markers: [String] = []
                var audio: [Float] = []
                // ranges are of the text, or of the SSML for an utterance made from SSML
                let spoken = (text.hasPrefix("<speak>") ? text : u.speechString) as NSString
                let endedBy: String = await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
                    var done = false
                    func end(_ how: String) { if !done { done = true; collector.onFinish = nil; c.resume(returning: how) } }
                    // the extension may be ended by the system (its memory limit) and never answer
                    DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
                        if !done { synth.stopSpeaking(at: .immediate); end("timeout") }
                    }
                    collector.onFinish = { end("didFinish") }
                    synth.write(u, toBufferCallback: { buffer in
                        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                        if pcm.frameLength == 0 {
                            DispatchQueue.main.async { end("buffer") }
                            return
                        }
                        if first == nil { first = Date() }
                        if let d = pcm.floatChannelData?[0] {
                            for i in 0..<Int(pcm.frameLength) { sum += Double(d[i] * d[i]) }
                            count += Int(pcm.frameLength)
                            if saveAudio { audio.append(contentsOf: UnsafeBufferPointer(start: d, count: Int(pcm.frameLength))) }
                        }
                    }, toMarkerCallback: { list in
                        for m in list {
                            let at = String(format: "%.2f", Double(m.byteSampleOffset) / 4 / 24000)
                            let text = NSMaxRange(m.textRange) <= spoken.length ? spoken.substring(with: m.textRange) : "?"
                            switch m.mark {
                            case .word: markers.append("w \(text) [\(m.textRange.location),\(m.textRange.length)/\(spoken.length)] @\(at)")
                            case .sentence: markers.append("S [\(m.textRange.location),\(m.textRange.length)] @\(at)")
                            case .paragraph: markers.append("P [\(m.textRange.location),\(m.textRange.length)] @\(at)")
                            case .bookmark: markers.append("# \(m.bookmarkName) @\(at)")
                            default: markers.append("? \(m.mark.rawValue)")
                            }
                        }
                    })
                }
                if endedBy == "timeout" { result.timedOut += 1 }
                if saveAudio { writeWAV(audio, to: documents.appendingPathComponent("selftest-\(index).wav")) }
                result.cases.append(.init(text: text, firstBufferMs: Int(((first ?? start).timeIntervalSince(start)) * 1000),
                                          seconds: Double(count) / 24000, rms: count > 0 ? (sum / Double(count)).squareRoot() : 0,
                                          markers: markers, endedBy: endedBy, endMs: Int(Date().timeIntervalSince(start) * 1000)))
            }
        }
        result.marks = collector.marks
        result.extensionInfo = try? String(contentsOf: FasihPaths.shared.caches.appendingPathComponent("synth-debug.json"), encoding: .utf8)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        try? enc.encode(result).write(to: documents.appendingPathComponent("selftest.json"))
    }

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    /// 16-bit mono WAV at 24 kHz, the extension's rate.
    static func writeWAV(_ samples: [Float], to url: URL) {
        var data = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes); data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(24000)); put(UInt32(48000)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(bytes)
        for f in samples { put(Int16(max(-1, min(1, f)) * 32767)) }
        try? data.write(to: url)
    }
}
#endif
