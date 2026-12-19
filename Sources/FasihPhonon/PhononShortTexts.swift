import Foundation

/// The sound of short texts already said (upstream's `Engine._cache`, Fasih 3.0): a button, "link", a letter, a menu item
/// said again with the same voice and settings is given at once, without the model. Only whole takes are kept, the ones
/// said last, within `bytes` of sound.
final class PhononShortTexts: @unchecked Sendable {
    /// `CACHE_LETTERS`: the longest text kept, in letters (`PhononProsody.letters`).
    static let letters = 20

    /// Everything that changes a take's sound.
    struct Key: Hashable {
        var voice: String
        var language: String
        /// As the model is given it.
        var text: String
        var temperature: Float?
        var request: PhononRequest

        init?(voice: String, language: String, text: String, temperature: Float?, request: PhononRequest) {
            guard PhononProsody.letters(text) <= PhononShortTexts.letters else { return nil }
            self.voice = voice
            self.language = language
            self.text = text
            self.temperature = temperature
            self.request = request
        }
    }

    private let lock = NSLock()
    private var takes: [Key: (sound: [Int16], used: UInt64)] = [:]
    private var uses: UInt64 = 0
    private var held = 0
    private var limit = 0

    /// `CACHE_BYTES`: the most sound kept, in bytes; 0 keeps none.
    var bytes: Int {
        get { lock.withLock { limit } }
        set { lock.withLock { limit = max(0, newValue); trim() } }
    }

    /// How many texts are kept, and their sound in bytes.
    var count: Int { lock.withLock { takes.count } }
    var size: Int { lock.withLock { held } }

    func sound(for key: Key) -> [Int16]? {
        lock.withLock {
            guard let take = takes[key] else { return nil }
            uses += 1
            takes[key]?.used = uses
            return take.sound
        }
    }

    /// Keeps a whole take; the first one stays when the same text was said meanwhile.
    func keep(_ sound: [Int16], for key: Key) {
        lock.withLock {
            guard limit > 0, !sound.isEmpty, takes[key] == nil else { return }
            uses += 1
            takes[key] = (sound, uses)
            held += sound.count * MemoryLayout<Int16>.size
            trim()
        }
    }

    /// Lock held. The texts used longest ago go first.
    private func trim() {
        while held > limit, let oldest = takes.min(by: { $0.value.used < $1.value.used }) {
            takes[oldest.key] = nil
            held -= oldest.value.sound.count * MemoryLayout<Int16>.size
        }
    }
}
