// phonon-probe: a feasibility probe for Phonon voices (upstream Fasih 2.23) on Apple platforms. Opt-in: the target
// exists only with FASIH_PHONON=1 (Package.swift), so nothing else builds or downloads Gradium's package.
//
// It installs a Phonon Core ML bundle as an app would (PhononModels.install), loads it (compiling it for this Mac the
// first time), speaks with one voice and writes a WAV, timing each step: install, load, voice, the first audio of each
// utterance and its real-time factor, and the process's memory as the system counts it.
//
// usage: FASIH_PHONON=1 swift run -c release --scratch-path .build-phonon phonon-probe --bundle <Core ML bundle>
//          --install <folder to install it to> [--voice NAME] [--lang en|ar|none|...] [--text TEXT]
//          [--fasih-arabic TEXT [--full-case]] [--repeat N] [--cpu] [--temperature T] [--seed N] --out <file.wav>
//   --fasih-arabic: the text goes through Fasih's own Arabic pipeline first, sentence by sentence as the speech engine
//                   prepares it, its Arabic runs then through PhononArabic.prepare (upstream's prep_arabic); --text is
//                   given to Phonon as it is. --full-case: Full case endings, without the pausal form at the end of a
//                   sentence, so a sentence's final haraka is kept (and said, as upstream's setting does by default).
import Darwin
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
guard let bundlePath = args["bundle"], let installPath = args["install"], let outPath = args["out"] else {
    fail("--bundle, --install and --out are required")
}
let language = Language(rawValue: args["lang"] ?? "en") ?? { fail("unknown language \(args["lang"]!)") }()
let repeats = max(1, Int(args["repeat"] ?? "3") ?? 3)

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

// --- the text ---
var text = args["text"] ?? "Hello from Fasih. This sentence checks how fast the first sound comes, and how long it takes."
if let arabic = args["fasih-arabic"] {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let resources = repo.appendingPathComponent("Resources")
    let pipeline = ArabicPipeline(textResources: resources.appendingPathComponent("Text"),
                                  models: resources.appendingPathComponent("Models"))
    var options = ArabicPipeline.Options()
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
    text = PhononArabic.prepare(fasih, finalVowels: true)
    print(String(format: "Fasih's pipeline: %.0f ms", (now() - t0) * 1000))
    print("  input:  " + arabic)
    print("  Fasih:  " + show(fasih))
    print("  Phonon: " + show(text))
}

// --- install and load ---
let source = URL(fileURLWithPath: bundlePath), dir = URL(fileURLWithPath: installPath)
var t = now()
let installed = try PhononModels.install(bundled: source, to: dir)
print(String(format: "install: %.0f ms", (now() - t) * 1000))
let compiling = Phonon.needsCompiling(installed)
t = now()
let tts = try await Phonon.load(models: installed, language: language, computeUnit: flags.contains("cpu") ? .cpu : .neuralEngine)
print(String(format: "load: %.0f ms (%@), on %@", (now() - t) * 1000, compiling ? "compiled for this Mac first" : "already compiled",
             flags.contains("cpu") ? "the CPU" : "the Neural Engine"))
print("voices (\(tts.voices.count)): " + tts.voices.prefix(12).joined(separator: ", ") + (tts.voices.count > 12 ? ", ..." : ""))
print("languages: " + tts.languages.joined(separator: ", "))
if let v = args["voice"] {
    t = now()
    try await tts.setVoice(v)
    print(String(format: "voice %@: %.0f ms", v, (now() - t) * 1000))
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
var last = Take()
print("text: " + text)
for n in 1...repeats {
    let take = Take()
    let start = now()
    let stats = try await tts.speak(text) { chunk in take.add(chunk, at: now()) }
    let wall = now() - start
    let audio = Double(take.samples.count) / Phonon.sampleRate
    print(String(format: "utterance %d: first audio %.0f ms (Phonon says %.0f ms), %.2f s of audio in %.2f s: %.1fx real time, %d chunks",
                 n, ((take.first ?? start) - start) * 1000,
                 Double(stats.timeToFirstAudio.components.attoseconds) / 1e15 + Double(stats.timeToFirstAudio.components.seconds) * 1000,
                 audio, wall, audio / max(wall, 1e-9), take.chunks))
    last = take
}
let mem = footprint()
print(String(format: "memory after speaking: footprint %.0f MB, peak %.0f MB", mem.now, mem.peak))

// --- the WAV: 16-bit mono at 24 kHz ---
var pcm = Data()
func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { pcm.append(contentsOf: $0) } }
let rate = UInt32(Phonon.sampleRate), count = UInt32(last.samples.count)
pcm.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + count * 2)); pcm.append(contentsOf: Array("WAVEfmt ".utf8))
le(UInt32(16)); le(UInt16(1)); le(UInt16(1)); le(rate); le(rate * 2); le(UInt16(2)); le(UInt16(16))
pcm.append(contentsOf: Array("data".utf8)); le(count * 2)
for s in last.samples { le(Int16(max(-32767, min(32767, (s * 32767).rounded())))) }
try pcm.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)")
