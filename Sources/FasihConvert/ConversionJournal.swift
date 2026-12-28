import CryptoKit
import FasihEngine
import FasihKit
import FasihPhonon
import FasihText
import Foundation

/// The sound of each finished piece of a conversion, in order, in a file of the app's caches (Fasih 3.0's `Journal`), so
/// a conversion that stopped (cancelled, failed, or the app closed) goes on from its next piece when the same text is
/// converted again with the same settings (`key`). Removed once the audio file is complete. A piece cut short (the app
/// closed while it was written) is not counted.
///
/// It holds what the audio file holds before it is encoded (24 kHz, 16-bit: about 170 MB an hour), so it never takes
/// the last of the storage: with less than `roomKept` free, or when it cannot be written, it removes itself and the
/// conversion goes on without it. One thread uses it at a time.
public final class ConversionJournal {
    public struct Piece: Equatable {
        public var index: Int
        /// The piece's part of the text (`AudioConversion`'s weight, its characters).
        public var weight: Int
        /// Its sound as written to the audio file, then `silence` frames of silence.
        public var sound: [Int16]
        public var silence: Int
        /// What of it could not be said and was left out.
        public var missing: [String]

        public init(index: Int, weight: Int, sound: [Int16], silence: Int, missing: [String] = []) {
            self.index = index
            self.weight = weight
            self.sound = sound
            self.silence = silence
            self.missing = missing
        }
    }

    /// What is kept of a conversion that stopped.
    public struct Kept: Equatable, Sendable {
        public var pieces = 0
        /// The part of the text's characters converted, 0...1.
        public var fraction = 0.0
        /// Where the last whole piece ends in the file.
        var end: UInt64 = 0
    }

    public let url: URL
    /// The least storage left free for everything else: 1 GB.
    static let roomKept: Int64 = 1 << 30
    var freeSpace: (URL) -> Int64? = ConversionJournal.freeSpace(at:)

    private static let magic: UInt32 = 0x4A48_5346        // "FSHJ"
    private static let version: UInt32 = 1
    private static let headerSize = 16, pieceHead = 24, mostFrames = 24000 * 3600
    private var file: FileHandle?
    private var end: UInt64 = 0
    private var writtenSinceLook = Int.max
    /// Whether it gave up (no room, or the file could not be written).
    public private(set) var isAbandoned = false

    public init(url: URL) {
        self.url = url
    }

    deinit {
        try? file?.close()
    }

    /// The journal of the conversion `key` names, among the app's.
    public convenience init(key: String, folder: URL = ConversionJournal.folder) {
        self.init(url: folder.appendingPathComponent(key + ".pcm"))
    }

    /// In the caches: never backed up, and the system may remove it when storage runs short.
    public static var folder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("Unfinished Conversions", isDirectory: true)
    }

    /// `resume_key`: what a conversion is, its text and everything that changes its sound (not the file's format: what is
    /// kept is the sound before it is encoded).
    public static func key(text: String, voice: ConversionVoice, pauses: AudioConversion.Pauses, settings: FasihSettings,
                           dictionary: [(original: String, replacement: String)] = []) -> String {
        var options = settings.speakOptions(forSystem: false)
        options.params = SynthParams()          // the window's own (`voice`), not the app's
        options.secondaryVoice = nil
        var hash = SHA256()
        func add(_ s: String) {
            var n = UInt64(s.utf8.count).littleEndian
            withUnsafeBytes(of: &n) { hash.update(bufferPointer: $0) }
            hash.update(data: Data(s.utf8))
        }
        add(text)
        for part in ["\(voice)", "\(pauses)", "\(options)", "\(settings.engineQuality)", settings.neuralVocoder ?? "",
                     "\(settings.forFile.neuralSound)", "\(settings.tinyReading)",
                     "\(PhononReading(settings: settings.forFile))", Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""] { add(part) }
        for entry in dictionary { add(entry.original); add(entry.replacement) }
        return hash.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Removes what was kept of conversions not gone on with for `age` (two weeks).
    public static func removeOld(in folder: URL = folder, olderThan age: TimeInterval = 14 * 86400) {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, Date().timeIntervalSince(date) > age { try? fm.removeItem(at: f) }
        }
    }

    // MARK: - reading

    /// The pieces kept, counted without reading their sound.
    public func kept() -> Kept {
        var kept = Kept()
        guard let f = try? FileHandle(forReadingFrom: url) else { return kept }
        defer { try? f.close() }
        guard let total = Self.header(f) else { return kept }
        let size = (try? f.seekToEnd()) ?? 0
        kept.end = UInt64(Self.headerSize)
        var weight = 0
        while let head = Self.head(f, at: kept.end, size: size), head.index == kept.pieces {
            weight += head.weight
            kept.pieces += 1
            kept.end = head.end
        }
        kept.fraction = min(1, Double(weight) / Double(max(1, total.weight)))
        return kept
    }

    /// Gives each kept piece in order (none when the file is not of a conversion of `pieces` pieces and `weight`
    /// characters), and returns how many there were. An error of `body` is thrown on.
    @discardableResult
    func read(pieces: Int, weight: Int, _ body: (Piece) throws -> Void) throws -> Int {
        guard let f = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? f.close() }
        guard let total = Self.header(f), total.pieces == pieces, total.weight == weight else { return 0 }
        let size = (try? f.seekToEnd()) ?? 0
        var at = UInt64(Self.headerSize), n = 0
        while n < pieces, let head = Self.head(f, at: at, size: size), head.index == n {
            guard (try? f.seek(toOffset: at + UInt64(Self.pieceHead))) != nil,
                  let text = try? f.read(upToCount: head.textBytes) ?? Data(), text.count == head.textBytes,
                  let pcm = try? f.read(upToCount: head.frames * 2) ?? Data(), pcm.count == head.frames * 2 else { break }
            let missing = (try? JSONDecoder().decode([String].self, from: text)) ?? []
            let sound = pcm.withUnsafeBytes { raw in
                (0..<head.frames).map { Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
            }
            try body(Piece(index: n, weight: head.weight, sound: sound, silence: head.silence, missing: missing))
            at = head.end
            n += 1
        }
        end = at
        return n
    }

    private static func words(_ data: Data) -> [UInt32] {
        data.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count - 3, by: 4).map { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0, as: UInt32.self)) }
        }
    }

    private static func header(_ f: FileHandle) -> (pieces: Int, weight: Int)? {
        guard let data = try? f.read(upToCount: headerSize), data.count == headerSize else { return nil }
        let w = words(data)
        return w[0] == magic && w[1] == version ? (Int(w[2]), Int(w[3])) : nil
    }

    /// The head of the piece at `at`, when the whole piece is in the file (its index is written again at its end).
    private static func head(_ f: FileHandle, at: UInt64, size: UInt64)
        -> (index: Int, weight: Int, frames: Int, silence: Int, textBytes: Int, end: UInt64)? {
        guard at + UInt64(pieceHead) <= size, (try? f.seek(toOffset: at)) != nil,
              let data = try? f.read(upToCount: pieceHead), data.count == pieceHead else { return nil }
        let w = words(data)
        guard w[0] == magic, w[3] <= mostFrames, w[4] <= mostFrames else { return nil }
        let end = at + UInt64(pieceHead) + UInt64(w[5]) + UInt64(w[3]) * 2 + 4
        guard end <= size, (try? f.seek(toOffset: end - 4)) != nil,
              let tail = try? f.read(upToCount: 4), tail.count == 4, words(tail)[0] == w[1] else { return nil }
        return (Int(w[1]), Int(w[2]), Int(w[3]), Int(w[4]), Int(w[5]), end)
    }

    // MARK: - writing

    /// Opens it to keep the pieces after those `read` gave (none: a new file).
    func open(pieces: Int, weight: Int) {
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if end == 0 || !fm.fileExists(atPath: url.path) {
                end = 0
                guard fm.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            }
            let f = try FileHandle(forUpdating: url)
            file = f
            if end == 0 {
                try f.write(contentsOf: Self.data([Self.magic, Self.version, UInt32(clamping: pieces), UInt32(clamping: weight)]))
                end = UInt64(Self.headerSize)
            } else {
                try f.truncate(atOffset: end)
                try f.seek(toOffset: end)
            }
        } catch {
            abandon(Diagnostics.describe(error))
        }
    }

    func keep(_ piece: Piece) {
        guard let file else { return }
        let text = piece.missing.isEmpty ? Data() : (try? JSONEncoder().encode(piece.missing)) ?? Data()
        var data = Self.data([Self.magic, UInt32(piece.index), UInt32(clamping: piece.weight), UInt32(piece.sound.count),
                              UInt32(clamping: piece.silence), UInt32(text.count)])
        data.append(text)
        piece.sound.withUnsafeBytes { data.append(contentsOf: $0) }     // Apple's processors are little-endian
        data.append(Self.data([UInt32(piece.index)]))
        // the room left, looked at every 32 MB
        writtenSinceLook = writtenSinceLook > 32 << 20 ? 0 : writtenSinceLook + data.count
        if writtenSinceLook == 0, let free = freeSpace(url.deletingLastPathComponent()), free < Self.roomKept {
            return abandon("not enough storage to keep it")
        }
        do {
            try file.write(contentsOf: data)
            end += UInt64(data.count)
        } catch {
            abandon(Diagnostics.describe(error))
        }
    }

    /// Where the next piece goes, to come back to (`goBack`): pieces after it are then forgotten.
    var position: UInt64 { end }

    func goBack(to position: UInt64) {
        guard let file, position < end else { return }
        do {
            try file.truncate(atOffset: position)
            try file.seek(toOffset: position)
            end = position
        } catch {
            abandon(Diagnostics.describe(error))
        }
    }

    public func close() {
        try? file?.close()
        file = nil
    }

    public func remove() {
        close()
        end = 0
        try? FileManager.default.removeItem(at: url)
    }

    private func abandon(_ why: String) {
        Diagnostics.error(.convert, "the conversion so far could not be kept: \(why)")
        isAbandoned = true
        remove()
    }

    private static func data(_ words: [UInt32]) -> Data {
        var d = Data(capacity: words.count * 4)
        for w in words { withUnsafeBytes(of: w.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }

    private static func freeSpace(at folder: URL) -> Int64? {
        (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }
}
