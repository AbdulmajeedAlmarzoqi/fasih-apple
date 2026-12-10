import CRHVoice
import Foundation

/// The speech level of a new premium voice (the original trainer's job.py match_level and its sample.py): a dozen
/// of its own sentences spoken by the engine, the level of the speech in them measured, and level_db written to
/// weights.txt so the voice speaks at the level of Fasih's premium voices (-27 dBFS).
public enum Level {
    public static let target = -27.0

    /// Collects the samples the engine speaks.
    final class Sink {
        var samples: [Int16] = []
    }

    /// The engine with only the new voice and its language (their folders given directly).
    static func engine(voice: URL, language: TrainingLanguage, config: URL) -> RHVoice_tts_engine? {
        let paths = [TrainingData.languageFolder(language).path, voice.path].map { strdup($0) } + [nil]
        let configPath = strdup(config.path)
        defer { paths.forEach { free($0) }; free(configPath) }
        var cPaths = paths.map { UnsafePointer<CChar>($0) }
        return cPaths.withUnsafeMutableBufferPointer { buf -> RHVoice_tts_engine? in
            var params = RHVoice_init_params()
            params.data_path = nil
            params.config_path = UnsafePointer(configPath)
            params.resource_paths = buf.baseAddress
            params.callbacks.set_sample_rate = { _, _ in 1 }
            params.callbacks.play_speech = { samples, count, user in
                guard let user, let samples else { return 1 }
                Unmanaged<Sink>.fromOpaque(user).takeUnretainedValue().samples.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(count)))
                return 1
            }
            return RHVoice_new_tts_engine(&params)
        }
    }

    /// Each line spoken as plain text by the voice named `name`; the samples of each line, or nil for a line the
    /// engine refused.
    public static func speak(_ lines: [String], voice: URL, name: String, language: TrainingLanguage, config: URL) -> [[Int16]?]? {
        try? TrainingRoot.makeDirectory(config)
        guard let engine = engine(voice: voice, language: language, config: config) else { return nil }
        defer { RHVoice_delete_tts_engine(engine) }
        return lines.map { line -> [Int16]? in
            let sink = Sink(), user = Unmanaged.passUnretained(sink).toOpaque()
            let message: RHVoice_message? = name.withCString { profile in
                var p = RHVoice_synth_params()
                p.voice_profile = profile
                p.absolute_rate = 0; p.absolute_pitch = 0; p.absolute_volume = 0
                p.relative_rate = 1; p.relative_pitch = 1; p.relative_volume = 1
                let bytes = Array(line.utf8)
                return bytes.withUnsafeBufferPointer { b in
                    b.baseAddress!.withMemoryRebound(to: CChar.self, capacity: bytes.count) {
                        RHVoice_new_message(engine, $0, UInt32(bytes.count), RHVoice_message_text, &p, user)
                    }
                }
            }
            guard let message else { return nil }
            RHVoice_speak(message)
            RHVoice_delete_message(message)
            return withExtendedLifetime(sink) { sink.samples }
        }
    }

    /// Collects the spectrum frames the engine generates on this thread.
    final class SpectrumSink { var frames: [Float] = [] }

    /// speak with the engine's generated spectrum collected as well (the original's RHVOICE_DUMP_MGC): every line's
    /// samples, and all the frames one after another.
    public static func speakCapturing(_ lines: [String], voice: URL, name: String, language: TrainingLanguage,
                                      config: URL) -> (samples: [[Int16]?], spectrum: [Float])? {
        let sink = SpectrumSink()
        fasih_mgc_capture({ frame, count, user in
            guard let frame, let user else { return }
            Unmanaged<SpectrumSink>.fromOpaque(user).takeUnretainedValue().frames.append(contentsOf: UnsafeBufferPointer(start: frame, count: Int(count)))
        }, Unmanaged.passUnretained(sink).toOpaque())
        defer { fasih_mgc_capture(nil, nil) }
        guard let spoken = withExtendedLifetime(sink, { speak(lines, voice: voice, name: name, language: language, config: config) }) else { return nil }
        return (spoken, sink.frames)
    }

    /// numpy's pairwise sum of float64 values.
    static func pairwiseSum(_ a: ArraySlice<Double>) -> Double {
        let n = a.count, s = a.startIndex
        if n < 8 { return a.reduce(0, +) }
        if n <= 128 {
            var r = (0..<8).map { a[s + $0] }
            var i = 8
            while i < n - n % 8 { for j in 0..<8 { r[j] += a[s + i + j] }; i += 8 }
            var res = ((r[0] + r[1]) + (r[2] + r[3])) + ((r[4] + r[5]) + (r[6] + r[7]))
            while i < n { res += a[s + i]; i += 1 }
            return res
        }
        var n2 = n / 2
        n2 -= n2 % 8
        return pairwiseSum(a[s..<(s + n2)]) + pairwiseSum(a[(s + n2)...])
    }

    /// sample.py's LEVEL: per line the RMS of the samples above 1% of full scale, the mean of those in dBFS.
    public static func measure(_ lines: [String], voice: URL, name: String, language: TrainingLanguage, config: URL) -> Double? {
        guard let spoken = speak(lines.filter { !$0.pyStrip().isEmpty }, voice: voice, name: name, language: language, config: config) else { return nil }
        var levels: [Double] = []
        for case let s? in spoken where !s.isEmpty {
            let loud = s.map { Double($0) / 32768 }.filter { abs($0) > 0.01 }
            guard !loud.isEmpty else { continue }
            levels.append((pairwiseSum(loud.map { $0 * $0 }[...]) / Double(loud.count)).squareRoot())
        }
        guard !levels.isEmpty else { return nil }
        return 20 * log10(pairwiseSum(levels[...]) / Double(levels.count))
    }

    /// match_level: twelve sentences spread over corpus/text.tsv; level_db = clamp(-27 - level, -24, 6), the level
    /// read back from its two-decimal print as the original does. Nothing is written when weights.txt has a level
    /// or the level cannot be measured. Returns the level_db written.
    @discardableResult
    public static func match(_ root: TrainingRoot, voice: URL, name: String, language: TrainingLanguage) throws -> Double? {
        let weights = voice.appendingPathComponent("weights.txt")
        var lines = ((try? String(contentsOf: weights, encoding: .utf8)) ?? "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        if lines.contains(where: { $0.hasPrefix("level_db ") }) { return nil }
        let rows = try CorpusLine.read(root.textTSV).map(\.text)
        let step = max(1, rows.count / 12)
        let texts = Array(stride(from: 0, to: rows.count, by: step).map { rows[$0] }.prefix(12))
        guard let level = measure(texts, voice: voice, name: name, language: language, config: root.url.appendingPathComponent("levelcfg")),
              let printed = Double(String(format: "%.2f", level)) else { return nil }
        let db = max(-24.0, min(6.0, target - printed))
        lines.append("level_db " + String(format: "%.1f", db))
        try (lines.joined(separator: "\n") + "\n").write(to: weights, atomically: true, encoding: .utf8)
        return Double(String(format: "%.1f", db))
    }
}
