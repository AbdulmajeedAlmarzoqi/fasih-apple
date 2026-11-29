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
guard let voice = (wanted.flatMap { w in fasih.first { $0.name.contains(w) } })
        ?? fasih.first(where: { $0.name.contains("Aseel") || $0.name.contains("أصيل") }) ?? fasih.first else {
    print("FAIL: no Fasih voice is registered with the system"); exit(1)
}

final class Delegate: NSObject, AVSpeechSynthesizerDelegate {
    var marks: [String] = []
    func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeak marker: AVSpeechSynthesisMarker, utterance: AVSpeechUtterance) {
        if marker.mark == .bookmark { marks.append(marker.bookmarkName) }
    }
}

let synth = AVSpeechSynthesizer()
let delegate = Delegate()
synth.delegate = delegate
var failures = 0
for (i, text) in texts.enumerated() + [(texts.count, "<mark>")] {
    let utterance: AVSpeechUtterance
    if text == "<mark>" {
        utterance = AVSpeechUtterance(ssmlRepresentation: #"<speak>أول <mark name="here"/>ثاني</speak>"#)!
    } else {
        utterance = AVSpeechUtterance(string: text)
    }
    utterance.voice = voice
    var samples: [Float] = []
    var first: Date?
    let start = Date()
    let done = DispatchSemaphore(value: 0)
    var finished = false
    synth.write(utterance) { buffer in
        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
        if pcm.frameLength == 0 { if !finished { finished = true; done.signal() }; return }
        if first == nil { first = Date() }
        if let d = pcm.floatChannelData?[0] {
            samples += UnsafeBufferPointer(start: d, count: Int(pcm.frameLength))
        } else if let d = pcm.int16ChannelData?[0] {
            samples += UnsafeBufferPointer(start: d, count: Int(pcm.frameLength)).map { Float($0) / 32768 }
        }
    }
    while done.wait(timeout: .now() + 0.05) == .timedOut {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        if Date().timeIntervalSince(start) > 30 { print("timeout"); break }
    }
    let rate = 24000.0
    let rms = samples.isEmpty ? 0 : sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count))
    let ok = samples.count > 2400 && rms > 0.01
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
print("marks reported: \(delegate.marks)")
exit(failures == 0 ? 0 : 1)
