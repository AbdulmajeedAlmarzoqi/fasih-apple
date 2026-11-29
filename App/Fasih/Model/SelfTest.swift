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
        struct Case: Codable { var text: String; var firstBufferMs: Int; var seconds: Double; var rms: Double }
    }

    final class MarkCollector: NSObject, AVSpeechSynthesizerDelegate {
        var marks: [String] = []
        func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeak marker: AVSpeechSynthesisMarker, utterance: AVSpeechUtterance) {
            if marker.mark == .bookmark { marks.append(marker.bookmarkName) }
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
        result.voice = wanted
        if let voice = wanted.flatMap({ w in fasih.first { $0.name.contains(w) || $0.identifier.hasSuffix("." + w) } }) ?? fasih.first {
            result.voice = voice.name
            let texts = ["السلام عليكم ورحمة الله وبركاته. مرحبا بكم في فصيح.", "زر موافق",
                         "اضغط Ctrl+C لنسخ النص", #"<speak>أول <mark name="here"/>ثاني</speak>"#]
            for text in texts {
                let u = text.hasPrefix("<speak>") ? AVSpeechUtterance(ssmlRepresentation: text)! : AVSpeechUtterance(string: text)
                u.voice = voice
                let start = Date()
                var first: Date?
                var sum = 0.0, count = 0
                let finished: Bool = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                    var done = false
                    // the extension may be ended by the system (its memory limit) and never answer
                    DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                        if !done { done = true; synth.stopSpeaking(at: .immediate); c.resume(returning: false) }
                    }
                    synth.write(u) { buffer in
                        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                        if pcm.frameLength == 0 {
                            DispatchQueue.main.async { if !done { done = true; c.resume(returning: true) } }
                            return
                        }
                        if first == nil { first = Date() }
                        if let d = pcm.floatChannelData?[0] {
                            for i in 0..<Int(pcm.frameLength) { sum += Double(d[i] * d[i]) }
                            count += Int(pcm.frameLength)
                        }
                    }
                }
                if !finished { result.timedOut += 1 }
                result.cases.append(.init(text: text, firstBufferMs: Int(((first ?? start).timeIntervalSince(start)) * 1000),
                                          seconds: Double(count) / 24000, rms: count > 0 ? (sum / Double(count)).squareRoot() : 0))
            }
        }
        result.marks = collector.marks
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        try? enc.encode(result).write(to: docs.appendingPathComponent("selftest.json"))
    }
}
#endif
