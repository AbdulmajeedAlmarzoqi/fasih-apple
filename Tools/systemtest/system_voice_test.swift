// Checks Fasih as a *system* voice, through Apple's speech system and the installed
// extension (not the app's own engine): lists the Fasih voices macOS offers, renders an
// utterance with each requested voice through AVSpeechSynthesizer.write, and reports
// first-buffer latency, duration and level, plus SSML marks. Writes WAVs next to OUT.
// usage: swift system_voice_test.swift OUT_DIR ["text" ...]
import AVFoundation
import Foundation

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
var texts = Array(CommandLine.arguments.dropFirst(2))
if texts.isEmpty {
    texts = ["السلام عليكم ورحمة الله وبركاته. مرحبا بكم في فصيح.",
             "اضغط Ctrl+C لنسخ النص، ثم افتح ملف report.pdf",
             "زر موافق"]
}

let all = AVSpeechSynthesisVoice.speechVoices()
let fasih = all.filter { $0.identifier.contains("com.abdulmajeedalmarzoqi.fasih") }
print("system voices: \(all.count); Fasih voices: \(fasih.count)")
for v in fasih { print("  \(v.name) | \(v.identifier) | \(v.language) | quality \(v.quality.rawValue)") }
// FASIH_VOICE picks another voice by part of its name (e.g. "Haytham Premium")
let wanted = ProcessInfo.processInfo.environment["FASIH_VOICE"]
let selection: AVSpeechSynthesisVoice?
if let wanted {
    selection = fasih.first { $0.identifier == wanted || $0.name == wanted }
        ?? fasih.first { $0.name.contains(wanted) }
} else {
    selection = fasih.first { $0.name.contains("Aseel") || $0.name.contains("أصيل") } ?? fasih.first
}
guard let voice = selection else {
    print("FAIL: requested voice is not registered: \(wanted ?? "Fasih")")
    exit(1)
}
print("Testing \(voice.name)")

// Some system versions report completion only to the delegate, others send an empty buffer.
// Each utterance has its own receiver so a late callback cannot end the following test.
final class Receiver: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var marks: [String] = []
    private var first: Date?
    private var finished = false
    private var cancelled = false
    var ended: Bool { lock.withLock { finished } }

    func receive(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
        lock.withLock {
            guard !finished else { return }
            let n = Int(pcm.frameLength)
            if n == 0 { finished = true; return }
            if first == nil { first = Date() }
            if let d = pcm.floatChannelData?[0] {
                samples += UnsafeBufferPointer(start: d, count: n)
            } else if let d = pcm.int16ChannelData?[0] {
                samples += UnsafeBufferPointer(start: d, count: n).map { Float($0) / 32768 }
            }
        }
    }

    func receive(_ markers: [AVSpeechSynthesisMarker]) {
        lock.withLock {
            for marker in markers where marker.mark == .bookmark { marks.append(marker.bookmarkName) }
        }
    }

    func speechSynthesizer(_ synth: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        lock.withLock { finished = true }
    }
    func speechSynthesizer(_ synth: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        lock.withLock { finished = true; cancelled = true }
    }
    func result() -> ([Float], Date?, [String], Bool) {
        lock.withLock { (samples, first, marks, finished && !cancelled) }
    }
}

var marks: [String] = []
var failures = 0
for (i, text) in texts.enumerated() + [(texts.count, "<mark>")] {
    let utterance: AVSpeechUtterance
    if text == "<mark>" {
        utterance = AVSpeechUtterance(ssmlRepresentation: #"<speak>أول <mark name="here"/>ثاني</speak>"#)!
    } else {
        utterance = AVSpeechUtterance(string: text)
    }
    utterance.voice = voice
    let synth = AVSpeechSynthesizer()
    let receiver = Receiver()
    synth.delegate = receiver
    let start = Date()
    synth.write(utterance, toBufferCallback: { receiver.receive($0) }, toMarkerCallback: { receiver.receive($0) })
    let deadline = ContinuousClock.now.advanced(by: .seconds(30))
    while !receiver.ended && ContinuousClock.now < deadline {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    let (samples, first, bookmarks, completed) = receiver.result()
    if !completed { synth.stopSpeaking(at: .immediate) }
    marks += bookmarks
    let rate = 24000.0
    let rms = samples.isEmpty ? 0 : sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count))
    let ok = completed && samples.count > 2400 && rms > 0.01
    if !ok { failures += 1 }
    print(String(format: "%@ [%d] first buffer %.0f ms, %.2f s of audio, rms %.3f  %@", ok ? "ok  " : "FAIL", i,
                 (first?.timeIntervalSince(start) ?? -1) * 1000, Double(samples.count) / rate, rms, String(text.prefix(40))))
    // WAV
    var d = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    let pcm16 = samples.map { Int16(max(-1, min(1, $0)) * 32767) }
    d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm16.count * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8))
    u32(16); u16(1); u16(1); u32(24000); u32(48000); u16(2); u16(16)
    d.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm16.count * 2))
    pcm16.withUnsafeBytes { d.append(contentsOf: $0) }
    try? d.write(to: out.appendingPathComponent("system-\(i).wav"))
}
print("marks reported: \(marks)")
exit(failures == 0 ? 0 : 1)
