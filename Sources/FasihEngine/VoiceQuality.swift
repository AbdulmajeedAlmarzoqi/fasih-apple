import Foundation

/// Fasih's voice-quality settings (Clarity, Breathiness, Sharpening, Consonant repair,
/// Modulation postfilter) and how they reach the engine. As in the add-on, they are not
/// engine parameters: each voice ships a base model (`variants/base.data`) and binary
/// patches (`b6.patch`, `b12.patch`, `b20.patch`, `sharp.patch`, `repair.patch`); the voice
/// file RHVoice loads is written from them, Clarity becomes the postfilter `beta` in
/// `voice.params`, and the modulation postfilter is on when `ms_gain.txt` sits next to
/// `voice.data` (port of `_write_voice` / `_apply_quality` in `patch_driver.py`).
public struct VoiceQuality: Codable, Equatable, Sendable {
    public enum Breathiness: String, Codable, CaseIterable, Sendable {
        /// Natural (recommended)
        case natural = "b0"
        /// Less
        case less = "b6"
        /// Low
        case low = "b12"
        /// Very low
        case veryLow = "b20"
    }

    /// Clarity (postfilter strength), 0...100, default 50.
    public var clarity: Int = 50
    public var breathiness: Breathiness = .natural
    /// Shown only when the voices carry `sharp.patch` (left out of released voices).
    public var sharpening = false
    /// Consonant repair (crisper ق ط ش, may sound muffled). Off by default.
    public var consonantRepair = false
    /// Modulation postfilter (livelier, less muffled). On by default.
    public var modulationPostfilter = true

    public init() {}

    // Each setting read on its own, a missing or unreadable one at its default: settings written by another version
    // (a setting added, or a value it doesn't know) keep the rest instead of losing them all.
    private enum CodingKeys: String, CodingKey { case clarity, breathiness, sharpening, consonantRepair, modulationPostfilter }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VoiceQuality()
        clarity = (try? c.decodeIfPresent(Int.self, forKey: .clarity)).flatMap { $0 } ?? d.clarity
        breathiness = (try? c.decodeIfPresent(Breathiness.self, forKey: .breathiness)).flatMap { $0 } ?? d.breathiness
        sharpening = (try? c.decodeIfPresent(Bool.self, forKey: .sharpening)).flatMap { $0 } ?? d.sharpening
        consonantRepair = (try? c.decodeIfPresent(Bool.self, forKey: .consonantRepair)).flatMap { $0 } ?? d.consonantRepair
        modulationPostfilter = (try? c.decodeIfPresent(Bool.self, forKey: .modulationPostfilter)).flatMap { $0 }
            ?? d.modulationPostfilter
    }

    /// The add-on's `_stamp`: what a written voice was written for.
    public var stamp: String {
        String(format: "clarity=%d\nbreathiness=%@\nsharpening=%d\nrepair=%d\nms=%d\n", clarity, breathiness.rawValue,
               sharpening ? 1 : 0, consonantRepair ? 1 : 0, modulationPostfilter ? 1 : 0)
    }

    /// RHVoice's postfilter beta for this clarity.
    public var beta: Double { Double(clarity) * 0.6 / 100 }
}

/// Writes the engine's files for one Fasih voice.
///
/// `pack` is a voice in the layout of Fasih's voice packs (the bundled voices use it too):
/// `data/voice.info`, `data/voice.params`, `data/24000/bpf.txt` and `variants/base.data`,
/// `variants/*.patch`, `variants/gain.txt`, `variants/ms_gain.txt`. `output` is the folder
/// RHVoice is given for that voice: `voice.info`, `voice.params`, `24000/voice.data`,
/// `24000/bpf.txt`, `24000/ms_gain.txt`, plus `quality.txt` (the stamp).
public enum VoiceWriter {
    public enum WriteError: Error { case missingBase(URL) }

    /// True when `output` already holds this voice for `quality`.
    public static func isCurrent(output: URL, quality: VoiceQuality, packVersion: String? = nil) -> Bool {
        let fm = FileManager.default
        guard let stamp = try? String(contentsOf: output.appendingPathComponent("quality.txt"), encoding: .utf8),
              stamp == quality.stamp + (packVersion.map { "pack=\($0)\n" } ?? ""),
              fm.fileExists(atPath: output.appendingPathComponent("24000/voice.data").path) else { return false }
        return true
    }

    /// Whether this voice can take Sharpening (its `sharp.patch` was built in).
    public static func hasSharpening(pack: URL) -> Bool {
        FileManager.default.fileExists(atPath: pack.appendingPathComponent("variants/sharp.patch").path)
    }

    /// `_write_voice`: base model + patches -> voice.data, voice.params, ms_gain.txt.
    /// Every file is replaced in one step, so a voice is never left half written. The model
    /// (voice.data) is written only when Breathiness, Sharpening, Consonant Repair or the
    /// pack changed: Clarity and the modulation postfilter rewrite small files only, so a
    /// change of them reaches the voices at once. Returns the patches left out because they are damaged (2.22: the
    /// voice is written without them, instead of corrupted or not at all).
    @discardableResult
    public static func write(pack: URL, output: URL, quality: VoiceQuality, packVersion: String? = nil) throws -> [String] {
        let fm = FileManager.default
        let variants = pack.appendingPathComponent("variants")
        let base = variants.appendingPathComponent("base.data")
        guard fm.fileExists(atPath: base.path) else { throw WriteError.missingBase(base) }
        var patches: [String] = []
        if quality.breathiness != .natural { patches.append(quality.breathiness.rawValue + ".patch") }
        if quality.sharpening { patches.append("sharp.patch") }
        if quality.consonantRepair { patches.append("repair.patch") }  // last: it also covers spectra Sharpening changed
        let d24 = output.appendingPathComponent("24000")
        let model = d24.appendingPathComponent("voice.data"), modelStamp = d24.appendingPathComponent("model.txt")
        let wanted = patches.joined(separator: ",") + (packVersion.map { "|pack=\($0)" } ?? "")
        var leftOut: [String] = []
        if (try? String(contentsOf: modelStamp, encoding: .utf8)) != wanted || !fm.fileExists(atPath: model.path) {
            var data = try Data(contentsOf: base)
            for name in patches {
                let url = variants.appendingPathComponent(name)
                guard let patch = try? Data(contentsOf: url) else { continue }
                guard let edits = patchEdits(patch, size: data.count) else {
                    leftOut.append(name)
                    continue
                }
                for e in edits { data.replaceSubrange(e.offset..<(e.offset + e.bytes.count), with: e.bytes) }
            }
            try fm.createDirectory(at: d24, withIntermediateDirectories: true)
            try data.write(to: model, options: .atomic)
            try Data(wanted.utf8).write(to: modelStamp, options: .atomic)
        }
        var gain = 0.7
        if let g = try? String(contentsOf: variants.appendingPathComponent("gain.txt"), encoding: .utf8),
           let v = Double(g.trimmingCharacters(in: .whitespacesAndNewlines)) { gain = v }
        let params = String(format: "beta=%.3f\ngain=%.3f\n", quality.beta, gain)
        try Data(params.utf8).write(to: output.appendingPathComponent("voice.params"), options: .atomic)
        // modulation postfilter: the engine applies ms_gain.txt when it sits next to voice.data
        let msSrc = variants.appendingPathComponent("ms_gain.txt"), msDst = d24.appendingPathComponent("ms_gain.txt")
        if quality.modulationPostfilter, let ms = try? Data(contentsOf: msSrc) {
            try ms.write(to: msDst, options: .atomic)
        } else if fm.fileExists(atPath: msDst.path) {
            try fm.removeItem(at: msDst)
        }
        for file in ["data/voice.info", "data/24000/bpf.txt"] {
            let src = pack.appendingPathComponent(file)
            let dst = output.appendingPathComponent(file.replacingOccurrences(of: "data/", with: ""))
            if let d = try? Data(contentsOf: src) { try d.write(to: dst, options: .atomic) }
        }
        let stamp = quality.stamp + (packVersion.map { "pack=\($0)\n" } ?? "")
        try Data(stamp.utf8).write(to: output.appendingPathComponent("quality.txt"), options: .atomic)
        return leftOut
    }

    /// `_patch_edits` (Fasih 2.22): the edits of an FPAT patch ("FPAT", uint32 count, then count x (uint64 offset,
    /// uint32 length, bytes)), or nil when the patch does not fit a voice of `size` bytes: every edit must lie inside it
    /// and the patch must end exactly after its last edit. An edit past the end was appended to the voice, and a cut
    /// patch stopped the writing, so a damaged pack made a corrupt voice, or none.
    static func patchEdits(_ patch: Data, size: Int) -> [(offset: Int, bytes: Data)]? {
        let p = patch.startIndex == 0 ? patch : Data(patch)
        guard p.count >= 8, p.prefix(4) == Data("FPAT".utf8) else { return nil }
        func u32(_ at: Int) -> UInt32 { p.subdata(in: at..<(at + 4)).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian }
        func u64(_ at: Int) -> UInt64 { p.subdata(in: at..<(at + 8)).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian }
        let count = Int(u32(4))
        guard count <= (p.count - 8) / 12 else { return nil }
        var edits: [(offset: Int, bytes: Data)] = []
        var pos = 8
        for _ in 0..<count {
            guard pos + 12 <= p.count else { return nil }
            let off = u64(pos), len = Int(u32(pos + 8))
            pos += 12
            guard off <= UInt64(size), UInt64(len) <= UInt64(size) - off, pos + len <= p.count else { return nil }
            edits.append((Int(off), p.subdata(in: pos..<(pos + len))))
            pos += len
        }
        return pos == p.count ? edits : nil
    }
}
