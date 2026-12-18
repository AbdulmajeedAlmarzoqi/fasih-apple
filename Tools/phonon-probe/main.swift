// phonon-probe: a feasibility probe for Phonon voices (upstream Fasih 2.23) on Apple platforms. Opt-in: the target
// exists only with FASIH_PHONON=1 (Package.swift), so nothing else builds or downloads Gradium's package.
//
// It installs a Phonon Core ML bundle as an app would (PhononModels.install), loads it (compiling it for this Mac the
// first time), speaks with one voice and writes a WAV, timing each step: install, load, voice, the first audio of each
// utterance and its real-time factor, and the process's memory as the system counts it.
//
// usage: FASIH_PHONON=1 swift run -c release --scratch-path .build-phonon phonon-probe
//          (--bundle <Core ML bundle> --install <folder to install it to> | --models <installed folder>)
//          [--voice NAME] [--lang en|ar|none|...] [--text TEXT | --fasih-arabic TEXT [--full-case]] [--repeat N] [--cpu]
//          [--temperature T] [--seed N] --out <file.wav>
//   --models: load that folder as it is (no install step), e.g. one whose .mlpackage folders were removed once compiled.
//   --text: given to Phonon as it is, in one call.
//   --fasih-arabic: as upstream gives an Arabic Phonon voice its text. Fasih's own Arabic pipeline first, sentence by
//                   sentence as the speech engine prepares it, with standard spelling (a long vowel before hamzat
//                   al-wasl kept as written); its Arabic runs then in pieces (`_neural_pieces`, at most 400
//                   characters), each through PhononArabic.prepare (upstream's prep_arabic) and spoken on its own, with
//                   the driver's pause between pieces (380 ms after a sentence, 160 ms after a comma). --full-case: Full
//                   case endings, without the pausal form at the end of a sentence, so a sentence's final haraka is
//                   kept, and said (upstream's "Say the final haraka" setting, on by default).
import Darwin
import FasihNeuralText
import FasihPhonon
import FasihText
import Foundation
import PhononTTS

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("phonon-probe: " + message + "\n").utf8))
    exit(2)
}

setvbuf(stdout, nil, _IOLBF, 0)      // each line out at once, even when a later step fails
var args: [String: String] = [:]
var flags: Set<String> = []
do {
    var it = CommandLine.arguments.dropFirst().makeIterator()
    while let a = it.next() {
        guard a.hasPrefix("--") else { fail("unexpected argument \(a)") }
        let key = String(a.dropFirst(2))
        if key == "cpu" || key == "full-case" { flags.insert(key); continue }
        guard let v = it.next() else { fail("\(a) needs a value") }
        args[key] = v
    }
}
guard let outPath = args["out"], args["models"] != nil || (args["bundle"] != nil && args["install"] != nil) else {
    fail("--out, and --models or both --bundle and --install, are required")
}
let language = Language(rawValue: args["lang"] ?? "en") ?? { fail("unknown language \(args["lang"]!)") }()
let repeats = max(1, Int(args["repeat"] ?? "3") ?? 3)
let unit = flags.contains("cpu") ? "CPU" : "Neural Engine"

@Sendable func now() -> Double {
    var t = timespec()
    clock_gettime(CLOCK_MONOTONIC, &t)
    return Double(t.tv_sec) + Double(t.tv_nsec) * 1e-9
}

/// The physical footprint now and its peak, in MB: what the system counts against an extension's memory limit.
func footprint() -> (now: Double, peak: Double) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    guard kr == KERN_SUCCESS else { return (-1, -1) }
    return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
}

func show(_ s: String) -> String { s + "  [" + s.unicodeScalars.map { String(format: "%04X", $0.value) }.joined(separator: " ") + "]" }

/// Letters and digits, marks and punctuation not counted (as phonon_host's `letters` counts them).
func letters(_ s: String) -> Int {
    s.unicodeScalars.filter { c in
        let mark = (0x0300...0x036F).contains(c.value) || (0x0610...0x061A).contains(c.value) || (0x064B...0x065F).contains(c.value)
            || c.value == 0x0670 || (0x06D6...0x06ED).contains(c.value)
        return !mark && (c.properties.isAlphabetic || ("0"..."9").contains(c))
    }.count
}

// --- the text: what Phonon is given, piece by piece ---
var pieces = [args["text"] ?? "Hello from Fasih. This sentence checks how fast the first sound comes, and how long it takes."]
if let arabic = args["fasih-arabic"] {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let resources = repo.appendingPathComponent("Resources")
    let pipeline = ArabicPipeline(textResources: resources.appendingPathComponent("Text"),
                                  models: resources.appendingPathComponent("Models"))
    var options = ArabicPipeline.Options()
    options.standardSpelling = true                  // the driver's `standard_spelling` for a Phonon main voice
    if flags.contains("full-case") {
        options.fullCase = true
        options.pausalEnding = false
    }
    let t0 = now()
    // as SpeechEngine.speak prepares a text of more than one sentence: each sentence through the pipeline, then its
    // Arabic runs to the Arabic voice (the Latin ones would go to the secondary voice)
    var said: [String] = []
    for sentence in Segmentation.sentences(arabic) where !ArabicPipeline.isInvisibleOnly(sentence) {
        let prepared = pipeline.process(sentence, diacritize: true, options: options)
        said.append(Segmentation.splitByScript(prepared).filter(\.isArabic).map(\.text).joined())
    }
    let fasih = said.joined(separator: " ")
    // the driver's `_neural_pieces`, then the engine's `text_for` (prep_arabic) on each piece
    pieces = NeuralArabic.pieces(fasih).map { PhononArabic.prepare($0, finalVowels: true) }.filter { !$0.isEmpty }
    print(String(format: "Fasih's pipeline: %.0f ms", (now() - t0) * 1000))
    print("  input:  " + arabic)
    print("  Fasih:  " + show(fasih))
    for (k, p) in pieces.enumerated() { print("  Phonon piece \(k + 1): " + show(p)) }
}

// --- install and load ---
var t = now()
let installed: URL
if let models = args["models"] {
    installed = URL(fileURLWithPath: models)
} else {
    installed = try PhononModels.install(bundled: URL(fileURLWithPath: args["bundle"]!), to: URL(fileURLWithPath: args["install"]!))
    print(String(format: "install: %.0f ms", (now() - t) * 1000))
}
let compiling = Phonon.needsCompiling(installed)
t = now()
let tts = try await Phonon.load(models: installed, language: language, computeUnit: flags.contains("cpu") ? .cpu : .neuralEngine)
let loadMS = (now() - t) * 1000
print(String(format: "load: %.0f ms (%@), on the %@", loadMS, compiling ? "compiled for this Mac first" : "already compiled", unit))
print("voices (\(tts.voices.count)): " + tts.voices.prefix(12).joined(separator: ", ") + (tts.voices.count > 12 ? ", ..." : ""))
print("languages: " + tts.languages.joined(separator: ", "))
var voiceMS = 0.0
if let v = args["voice"] {
    t = now()
    try await tts.setVoice(v)
    voiceMS = (now() - t) * 1000
    print(String(format: "voice %@: %.0f ms", v, voiceMS))
}
if let temp = args["temperature"].flatMap(Float.init) { try await tts.setTemperature(temp) }
if let seed = args["seed"].flatMap(UInt64.init) { await tts.setSeed(seed) }
print(String(format: "memory after load: footprint %.0f MB, peak %.0f MB", footprint().now, footprint().peak))

// --- speak ---
final class Take: @unchecked Sendable {
    let lock = NSLock()
    var samples: [Float] = []
    var first: Double?
    var chunks = 0
    func add(_ chunk: [Float], at time: Double) {
        lock.lock()
        if first == nil { first = time }
        samples += chunk
        chunks += 1
        lock.unlock()
    }
}
var last: [Float] = []
var firstAudioMS = 0.0, rtf = 0.0, heard = 0.0
for n in 1...repeats {
    var utterance: [Float] = []
    var generated = 0.0, busy = 0.0
    var firstAudio: Double?
    var notes: [String] = []
    let start = now()
    for (k, piece) in pieces.enumerated() {
        if k > 0 {
            // the driver's pause between pieces (rate 50)
            utterance += [Float](repeating: 0, count: Int(Phonon.sampleRate) * NeuralArabic.pauseMilliseconds(afterPiece: pieces[k - 1]) / 1000)
        }
        let take = Take()
        let t0 = now()
        try await tts.speak(piece) { chunk in take.add(chunk, at: now()) }
        busy += now() - t0
        if firstAudio == nil { firstAudio = ((take.first ?? t0) - start) * 1000 }
        let seconds = Double(take.samples.count) / Phonon.sampleRate
        generated += seconds
        utterance += take.samples
        // about 0.6 frames of 80 ms a letter, and the model's own closing silence: far more is a run-on, far less a
        // reading that stopped early
        let perLetter = seconds / Double(max(1, letters(piece)))
        let verdict = perLetter > 0.16 ? "RUNS ON?" : perLetter < 0.035 ? "STOPPED EARLY?" : "ok"
        notes.append(String(format: "piece %d: %d letters, %.2f s (%.0f ms a letter) %@", k + 1, letters(piece), seconds, perLetter * 1000, verdict))
    }
    firstAudioMS = firstAudio ?? 0
    rtf = generated / max(busy, 1e-9)
    heard = Double(utterance.count) / Phonon.sampleRate
    print(String(format: "utterance %d: first audio %.0f ms, %.2f s of speech made in %.2f s: %.1fx real time; %.2f s with the pauses",
                 n, firstAudioMS, generated, busy, rtf, heard))
    if n == 1 { for line in notes { print("  " + line) } }
    last = utterance
}
let mem = footprint()
print(String(format: "memory after speaking: footprint %.0f MB, peak %.0f MB", mem.now, mem.peak))
print(String(format: "SUMMARY voice=%@ unit=%@ load_ms=%.0f compiled_first=%@ voice_ms=%.0f first_audio_ms=%.0f rtf=%.1f seconds=%.2f peak_mb=%.0f",
             args["voice"] ?? "-", unit.replacingOccurrences(of: " ", with: "_"), loadMS, compiling ? "yes" : "no", voiceMS,
             firstAudioMS, rtf, heard, mem.peak))

// --- the WAV: 16-bit mono at 24 kHz ---
var pcm = Data()
func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { pcm.append(contentsOf: $0) } }
let rate = UInt32(Phonon.sampleRate), count = UInt32(last.count)
pcm.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + count * 2)); pcm.append(contentsOf: Array("WAVEfmt ".utf8))
le(UInt32(16)); le(UInt16(1)); le(UInt16(1)); le(rate); le(rate * 2); le(UInt16(2)); le(UInt16(16))
pcm.append(contentsOf: Array("data".utf8)); le(count * 2)
for s in last { le(Int16(max(-32767, min(32767, (s * 32767).rounded())))) }
try pcm.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)")
