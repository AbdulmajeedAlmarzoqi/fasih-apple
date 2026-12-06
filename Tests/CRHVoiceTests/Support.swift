import CRHVoice
import Darwin
import Foundation

// MARK: - Fasih's data, laid out as addon_src/build_release.sh does

/// Paths of the package, of the Fasih checkout the data comes from and of the WAV output.
enum Paths {
    /// FasihApple/
    static let package = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    /// The Fasih repository (FASIH_REPO, or ../upstream/Fasih next to the package).
    static let fasih: URL = {
        if let p = ProcessInfo.processInfo.environment["FASIH_REPO"] { return URL(fileURLWithPath: p) }
        return package.deletingLastPathComponent().appendingPathComponent("upstream/Fasih")
    }()
    /// WAV files written for listening.
    static let wav = package.appendingPathComponent(".build-rhvoice-work/wav")
    /// The languages the app carries (Resources/FasihData/languages, made by prepare_resources.sh): their FSTs
    /// converted by fst_map for the engine to map instead of read.
    static let appLanguages = package.appendingPathComponent("Resources/FasihData/languages")
}

/// A temporary copy of Fasih's release data:
///   data/languages/{Arabic, French, English, EnglishGB, ArabicEnglish}
///   data/voices/{Riad, Aseel, Elise}/{voice.info, voice.params, 24000/{voice.data, bpf.txt, ms_gain.txt}}
///   data/voices/Bdl (gain=0.5, as the release build sets it)
/// Everything is made read-only, as an app bundle is.
final class DataLayout {
    let root: URL
    var data: URL { root.appendingPathComponent("data") }
    /// A config directory that does not exist: RHVoice only reads RHVoice.conf and dicts/ from it.
    var config: URL { root.appendingPathComponent("config") }
    var languages: URL { data.appendingPathComponent("languages") }
    var voices: URL { data.appendingPathComponent("voices") }

    static let languageDirs = ["Arabic": "lang/Arabic", "French": "lang_fr/French", "English": "third_party/rhvoice-english",
                               // Fasih 2.1: British English and the bilingual Arabic + English language
                               "EnglishGB": "lang_en_gb/EnglishGB", "ArabicEnglish": "lang/ArabicEnglish"]
    static let fasihVoices = ["Riad", "Aseel", "Elise"]

    /// `languages`: where the languages come from instead of Fasih's checkout (Paths.appLanguages).
    init(languages appLanguages: URL? = nil) throws {
        let fm = FileManager.default
        let src = Paths.fasih
        guard fm.fileExists(atPath: src.appendingPathComponent("voices/Riad/variants/base.data").path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: src.path])
        }
        root = fm.temporaryDirectory.appendingPathComponent("CRHVoiceTests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: languages, withIntermediateDirectories: true)
        try fm.createDirectory(at: voices, withIntermediateDirectories: true)
        for (name, rel) in Self.languageDirs {
            let from = appLanguages?.appendingPathComponent(name) ?? src.appendingPathComponent(rel)
            try fm.copyItem(at: from, to: languages.appendingPathComponent(name))
        }
        for v in Self.fasihVoices {
            try Self.copyFasihVoice(src.appendingPathComponent("voices/\(v)"), to: voices.appendingPathComponent(v))
        }
        let bdl = voices.appendingPathComponent("Bdl")
        try fm.copyItem(at: src.appendingPathComponent("third_party/rhvoice-bdl"), to: bdl)
        try Self.setParam(bdl.appendingPathComponent("voice.params"), "gain", "0.5")
        try Self.setReadOnly(data)
    }

    /// The files build_release.sh installs for one of Fasih's voices.
    static func copyFasihVoice(_ v: URL, to dst: URL, msGain: Bool = true) throws {
        let fm = FileManager.default
        let m = dst.appendingPathComponent("24000")
        try fm.createDirectory(at: m, withIntermediateDirectories: true)
        for f in ["voice.info", "voice.params"] {
            try fm.copyItem(at: v.appendingPathComponent(f), to: dst.appendingPathComponent(f))
        }
        try fm.copyItem(at: v.appendingPathComponent("24000/bpf.txt"), to: m.appendingPathComponent("bpf.txt"))
        try fm.copyItem(at: v.appendingPathComponent("variants/base.data"), to: m.appendingPathComponent("voice.data"))
        let ms = v.appendingPathComponent("variants/ms_gain.txt")
        if msGain, ((try? fm.attributesOfItem(atPath: ms.path)[.size] as? Int) ?? 0) > 0 {
            try fm.copyItem(at: ms, to: m.appendingPathComponent("ms_gain.txt"))
        }
    }

    /// Sets (or appends) `key=value` in an RHVoice key=value file (voice.info, voice.params).
    static func setParam(_ file: URL, _ key: String, _ value: String) throws {
        var lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        if let i = lines.firstIndex(where: { $0.hasPrefix(key + "=") }) {
            lines[i] = "\(key)=\(value)"
        } else {
            if lines.last == "" { lines.removeLast() }
            lines.append("\(key)=\(value)"); lines.append("")
        }
        try lines.joined(separator: "\n").write(to: file, atomically: false, encoding: .utf8)
    }

    static func setReadOnly(_ url: URL, _ readOnly: Bool = true) throws {
        let fm = FileManager.default
        var all = [url]
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let u as URL in e { all.append(u) }
        }
        for u in all {
            var isDir: ObjCBool = false
            fm.fileExists(atPath: u.path, isDirectory: &isDir)
            let mode = isDir.boolValue ? (readOnly ? 0o555 : 0o755) : (readOnly ? 0o444 : 0o644)
            try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: u.path)
        }
    }

    func remove() {
        try? Self.setReadOnly(root, false)
        try? FileManager.default.removeItem(at: root)
    }
}

// MARK: - The C API, from Swift

/// What one message reported through its callbacks. The message's user_data points to it.
final class Capture {
    var sampleRate: Int32 = 0
    var sampleRateCalls = 0
    var samples: [Int16] = []
    var playCalls = 0
    var marks: [(name: String, sample: Int)] = []
    var sentenceStarts: [(position: UInt32, length: UInt32)] = []
    /// Each word's start: where it is in the message and the sample it is reached at.
    var words: [(position: UInt32, length: UInt32, sample: Int)] = []
    var wordStarts: Int { words.count }
    var doneCalls = 0
    /// Return 0 from play_speech once this many samples have arrived (cancellation).
    var stopAfter: Int?
    /// When play_speech returned 0.
    var stoppedNanos: UInt64?
    var firstAudioNanos: UInt64?
    /// Threads the callbacks ran on.
    var threads = Set<UInt64>()

    var duration: Double { sampleRate > 0 ? Double(samples.count) / Double(sampleRate) : 0 }

    fileprivate func noteThread() {
        var tid: UInt64 = 0
        pthread_threadid_np(nil, &tid)
        threads.insert(tid)
    }
}

private func capture(_ p: UnsafeMutableRawPointer?) -> Capture {
    Unmanaged<Capture>.fromOpaque(p!).takeUnretainedValue()
}

/// One set of callbacks for every engine; everything per message goes through user_data.
let testCallbacks: RHVoice_callbacks = {
    var cb = RHVoice_callbacks()
    cb.set_sample_rate = { rate, user in
        let c = capture(user)
        c.noteThread(); c.sampleRate = rate; c.sampleRateCalls += 1
        return 1
    }
    cb.play_speech = { samples, count, user in
        let c = capture(user)
        c.noteThread()
        if c.firstAudioNanos == nil { c.firstAudioNanos = DispatchTime.now().uptimeNanoseconds }
        c.playCalls += 1
        if let samples, count > 0 { c.samples.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(count))) }
        if let stop = c.stopAfter, c.samples.count >= stop {
            if c.stoppedNanos == nil { c.stoppedNanos = DispatchTime.now().uptimeNanoseconds }
            return 0
        }
        return 1
    }
    cb.process_mark = { name, user in
        let c = capture(user)
        c.noteThread(); c.marks.append((name.map { String(cString: $0) } ?? "", c.samples.count))
        return 1
    }
    cb.sentence_starts = { position, length, user in
        let c = capture(user)
        c.noteThread(); c.sentenceStarts.append((position, length))
        return 1
    }
    cb.word_starts = { position, length, user in
        let c = capture(user)
        c.noteThread(); c.words.append((position, length, c.samples.count))
        return 1
    }
    cb.done = { user in
        let c = capture(user)
        c.noteThread(); c.doneCalls += 1
    }
    return cb
}()

struct VoiceInfo: Equatable {
    let name: String, language: String, country: String?, gender: RHVoice_voice_gender
}

/// An RHVoice_tts_engine.
final class Engine {
    let handle: RHVoice_tts_engine

    /// nil when RHVoice_new_tts_engine returns NULL.
    init?(dataPath: String?, configPath: String?, resourcePaths: [String] = []) {
        let data = dataPath.map { strdup($0)! }
        let config = configPath.map { strdup($0)! }
        var resources: [UnsafePointer<CChar>?] = resourcePaths.map { UnsafePointer(strdup($0)!) }
        resources.append(nil)
        defer {
            free(data); free(config)
            for r in resources { free(UnsafeMutablePointer(mutating: r)) }
        }
        let h: RHVoice_tts_engine? = resources.withUnsafeMutableBufferPointer { rp in
            var params = RHVoice_init_params()
            params.data_path = UnsafePointer(data)
            params.config_path = UnsafePointer(config)
            params.resource_paths = resourcePaths.isEmpty ? nil : rp.baseAddress
            params.callbacks = testCallbacks
            params.options = 0
            return RHVoice_new_tts_engine(&params)
        }
        guard let h else { return nil }
        handle = h
    }

    deinit { RHVoice_delete_tts_engine(handle) }

    var voices: [VoiceInfo] {
        let n = Int(RHVoice_get_number_of_voices(handle))
        guard n > 0, let p = RHVoice_get_voices(handle) else { return [] }
        return (0..<n).map { i in
            let v = p[i]
            return VoiceInfo(name: String(cString: v.name), language: String(cString: v.language),
                             country: v.country.map { String(cString: $0) }, gender: v.gender)
        }
    }

    var voiceProfiles: [String] {
        let n = Int(RHVoice_get_number_of_voice_profiles(handle))
        guard n > 0, let p = RHVoice_get_voice_profiles(handle) else { return [] }
        return (0..<n).map { String(cString: p[$0]!) }
    }

    /// Default synthesis parameters: absolute 0, relative 1, defaults for the rest.
    static func defaultParams() -> RHVoice_synth_params {
        var p = RHVoice_synth_params()
        p.relative_rate = 1; p.relative_pitch = 1; p.relative_volume = 1
        return p
    }

    /// Synthesizes `text` with `voice` (a voice profile) on the calling thread.
    /// Returns RHVoice_speak's result (0 also when the message could not be created) and the capture.
    @discardableResult
    func speak(_ text: String, voice: String, type: RHVoice_message_type = RHVoice_message_text,
               capture: Capture = Capture(),
               configure: (inout RHVoice_synth_params) -> Void = { _ in }) -> (ok: Int32, capture: Capture) {
        var params = Self.defaultParams()
        configure(&params)
        let user = Unmanaged.passUnretained(capture).toOpaque()
        let utf8 = Array(text.utf8)
        let msg: RHVoice_message? = voice.withCString { v in
            params.voice_profile = v
            return utf8.withUnsafeBufferPointer { b in
                b.baseAddress!.withMemoryRebound(to: CChar.self, capacity: b.count) {
                    RHVoice_new_message(handle, $0, UInt32(b.count), type, &params, user)
                }
            }
        }
        guard let msg else { return (0, capture) }
        defer { RHVoice_delete_message(msg) }
        let ok = RHVoice_speak(msg)
        return (ok, capture)
    }
}

// MARK: - Audio helpers

enum Audio {
    /// Writes 16-bit mono PCM.
    static func writeWAV(_ samples: [Int16], sampleRate: Int32, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        samples.map { $0.littleEndian }.withUnsafeBytes { d.append(contentsOf: $0) }
        try d.write(to: url)
    }

    static func rms(_ s: [Int16]) -> Double {
        guard !s.isEmpty else { return 0 }
        return (s.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(s.count)).squareRoot()
    }

    static func peak(_ s: [Int16]) -> Int { s.map { abs(Int($0)) }.max() ?? 0 }

    /// Samples at the 16-bit limits.
    static func clipped(_ s: [Int16]) -> Int { s.filter { $0 == .max || $0 == .min }.count }

    /// Median F0 (Hz) of the voiced 40 ms frames, by normalized autocorrelation; nil if none is voiced.
    static func medianF0(_ s: [Int16], sampleRate: Int32, minHz: Double = 60, maxHz: Double = 500) -> Double? {
        // at half the sample rate (pairs averaged), 40 ms frames every 20 ms
        let sr = Double(sampleRate) / 2
        let n = Int(0.04 * sr), hop = Int(0.02 * sr)
        let minLag = Int(sr / maxHz), maxLag = Int(sr / minHz)
        let x = stride(from: 0, to: s.count - 1, by: 2).map { (Double(s[$0]) + Double(s[$0 + 1])) / 2 }
        let level = (x.reduce(0) { $0 + $1 * $1 } / Double(max(x.count, 1))).squareRoot()
        var f0s: [Double] = []
        var start = 0
        while start + n + maxLag < x.count {
            let frame = x[start..<(start + n)]
            let e = frame.reduce(0) { $0 + $1 * $1 }
            if (e / Double(n)).squareRoot() > level * 0.7 {
                var best = 0.0, bestLag = 0
                for lag in minLag...maxLag {
                    var num = 0.0, e2 = 0.0
                    for i in start..<(start + n) {
                        num += x[i] * x[i + lag]; e2 += x[i + lag] * x[i + lag]
                    }
                    let r = num / (e * e2).squareRoot()
                    if r > best { best = r; bestLag = lag }
                }
                if best > 0.6 { f0s.append(sr / Double(bestLag)) }
            }
            start += hop
        }
        guard !f0s.isEmpty else { return nil }
        return f0s.sorted()[f0s.count / 2]
    }
}

// MARK: - Measurements

enum Memory {
    /// The process's physical footprint (what iOS counts against an extension's memory limit), in MB.
    static var footprintMB: Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}

func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func ms(_ from: UInt64, _ to: UInt64) -> Double { Double(to - from) / 1e6 }
