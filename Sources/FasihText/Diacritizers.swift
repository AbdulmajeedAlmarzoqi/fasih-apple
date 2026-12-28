import CBarq
import CRawi
import Foundation
import FasihTextSupport

/// A diacritizer backend: text in, the same text with harakat added out.
/// It returns its input unchanged when it cannot do better (never throws), as the
/// add-on's backends do, so speech never stops because of tashkeel.
public protocol DiacritizerBackend: AnyObject, Sendable {
    /// The add-on's identifier ("rawi", "rawi_barq" or "shams", which is Barq).
    var id: String { get }
    func diacritize(_ text: String) -> String
    func diacritize(_ text: String, isCancelled: (() -> Bool)?) -> String
}

public extension DiacritizerBackend {
    func diacritize(_ text: String, isCancelled: (() -> Bool)?) -> String {
        isCancelled?() == true ? text : diacritize(text)
    }
}

/// The diacritizers Fasih offers (the add-on's `_DIAC` list, in its order).
public enum DiacritizerKind: String, CaseIterable, Codable, Sendable {
    /// Rawi + Barq (2.1, the default): Rawi, with Barq's word wherever Rawi is unsure.
    case rawiBarq = "rawi_barq"
    /// Rawi alone.
    case rawi
    /// Barq, PlanetBlindTech's engine, the fastest. "shams" is the add-on's internal id.
    case barq = "shams"
}

/// A change of diacritizer the user did not choose (Fasih 2.22: `ar_tashkeel.note`, said once by the add-on; here a line
/// for the log, with no text in it).
public enum DiacritizerNotice: String, Sendable {
    /// Rawi did not answer (it could not load, or kept failing): Barq diacritizes instead.
    case rawiStandIn = "rawi"
    /// Barq could not load: Rawi diacritizes.
    case barqUnavailable = "barq"

    public var logLine: String {
        switch self {
        case .rawiStandIn: return "diacritizer: Rawi is not answering; Barq diacritizes instead"
        case .barqUnavailable: return "diacritizer: Barq could not load; Rawi diacritizes"
        }
    }
}

/// Rawi's weights and vocabulary, loaded once and shared by the "rawi" and "rawi_barq"
/// backends. The model is read-only and thread-safe, so one copy serves both.
final class RawiModel: @unchecked Sendable {
    let model: OpaquePointer
    let charToIdx: [Unicode.Scalar: Int32]
    let multiCharToIdx: [String: Int32]
    let idxToDiac: [Int32: String]
    let unkID: Int32

    init?(modelURL: URL, vocabURL: URL) {
        guard let data = try? Data(contentsOf: vocabURL),
              let vocab = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let c2i = vocab["char_to_idx"] as? [String: Int],
              let d2i = vocab["diac_to_idx"] as? [String: Int],
              let m = modelURL.withUnsafeFileSystemRepresentation({ $0.flatMap { rawi_load($0) } }) else { return nil }
        model = m
        var single: [Unicode.Scalar: Int32] = [:]
        var multi: [String: Int32] = [:]
        for (k, v) in c2i {
            let sc = Array(k.unicodeScalars)
            if sc.count == 1 { single[sc[0]] = Int32(v) } else { multi[k] = Int32(v) }
        }
        charToIdx = single
        multiCharToIdx = multi
        idxToDiac = Dictionary(d2i.map { (Int32($0.value), $0.key) }, uniquingKeysWith: { a, _ in a })
        unkID = Int32(c2i["<UNK>"] ?? 1)
    }

    deinit { rawi_free(model) }
}

/// Rawi (TigreGotico's Rawi v3, fine-tuned for Fasih): port of `_Rawi` in the add-on's
/// `ar_tashkeel.py` (rawi_client.py), with the model computed in process by CRawi.
///
/// With a partner (the "rawi_barq" choice, Rawi + Barq), Rawi also reports how sure it is of
/// each character, and in each word where it is unsure anywhere (below 0.75) the whole word,
/// every mark, comes from Barq (`_decode_hybrid`).
public final class RawiDiacritizer: DiacritizerBackend, @unchecked Sendable {
    public let id: String
    let core: RawiModel
    /// `_partner`: Barq, for Rawi + Barq.
    let partner: DiacritizerBackend?
    /// `_gate`: below this confidence anywhere in a word, the partner's word is used.
    let gate: Float = 0.75
    private let lock = NSLock()
    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []
    /// 2.22 (`_stand_in`): Barq, for when Rawi alone is chosen and does not answer (Rawi + Barq has its partner).
    var fallback: (() -> DiacritizerBackend?)?
    /// Called when Rawi keeps failing (five times in a row) and Barq stands in: once, until Rawi answers again.
    var onLastingFailure: (() -> Void)?
    private var fails = 0
    private var standInSaid = false
    /// Tests: the model gives no answer, as when Rawi fails.
    var notAnswering = false

    /// `modelURL`: rawi_fasih.rawn (Fasih's RAWN container, third_party/rawi); `vocabURL`: Rawi's vocab.json.
    public init?(modelURL: URL, vocabURL: URL) {
        guard let core = RawiModel(modelURL: modelURL, vocabURL: vocabURL) else { return nil }
        self.core = core
        self.partner = nil
        self.id = "rawi"
    }

    /// Rawi + Barq (`_Rawi(path, hybrid=True)` with `_partner = _Shams()`): the model of `rawi`
    /// (not loaded again), `partner` for the words Rawi is unsure of, and a cache of its own.
    public init(hybridOf rawi: RawiDiacritizer, partner: DiacritizerBackend) {
        self.core = rawi.core
        self.partner = partner
        self.id = "rawi_barq"
    }

    /// `_encode`: one id per code point (unknown characters looked up again in NFC).
    func encode(_ text: String) -> [Int32] {
        text.unicodeScalars.map { ch in
            if let i = core.charToIdx[ch] { return i }
            let nfc = String(ch).nfc
            let sc = Array(nfc.unicodeScalars)
            if sc.count == 1, let i = core.charToIdx[sc[0]] { return i }
            return core.multiCharToIdx[nfc] ?? core.unkID
        }
    }

    /// `_decode`: each character followed by the mark its class stands for.
    func decode(_ base: String, _ classes: ArraySlice<Int32>) -> String {
        var out = String.UnicodeScalarView()
        var k = classes.startIndex
        for ch in base.unicodeScalars {
            out.append(ch)
            if k < classes.endIndex, classes[k] != 0, let s = core.idxToDiac[classes[k]], !s.isEmpty {
                out.append(contentsOf: s.unicodeScalars)
            }
            k += 1
        }
        return String(out)
    }

    func decode(_ base: String, _ classes: [Int32]) -> String { decode(base, classes[...]) }

    /// The cancellation check belongs only to this request: an interruption of VoiceOver
    /// must never cancel Convert to Audio, even when both use the same Rawi model.
    private func infer(_ ids: [Int32], confidence: Bool, isCancelled: (() -> Bool)?) -> ([Int32], [Float])? {
        if notAnswering { return nil }
        var out = [Int32](repeating: 0, count: ids.count)
        var conf = [Float](repeating: 0, count: confidence ? ids.count : 0)
        let rc = ids.withUnsafeBufferPointer { input in
            out.withUnsafeMutableBufferPointer { classes in
                conf.withUnsafeMutableBufferPointer { scores in
                    let values = confidence ? scores.baseAddress : nil
                    guard var check = isCancelled else {
                        return rawi_run_conf(core.model, input.baseAddress, ids.count, classes.baseAddress, values)
                    }
                    return withUnsafeMutablePointer(to: &check) { context in
                        rawi_run_interruptible(core.model, input.baseAddress, ids.count, classes.baseAddress, values, {
                            $0?.assumingMemoryBound(to: (() -> Bool).self).pointee() == true ? 1 : 0
                        }, context)
                    }
                }
            }
        }
        return rc == 0 ? (out, conf) : nil
    }

    /// The model's raw mark classes for some ids (exposed for tests).
    func classes(_ ids: [Int32], isCancelled: (() -> Bool)? = nil) -> [Int32]? {
        infer(ids, confidence: false, isCancelled: isCancelled)?.0
    }

    /// The classes and the model's confidence per character.
    func classesWithConfidence(_ ids: [Int32], isCancelled: (() -> Bool)? = nil) -> ([Int32], [Float])? {
        infer(ids, confidence: true, isCancelled: isCancelled)
    }

    /// `_decode_hybrid`: words Rawi is unsure about (confidence below the gate anywhere in the
    /// word) come from the partner engine (Barq). If the two engines split the text into a
    /// different number of words, nil: Rawi's own output is used unchanged.
    func decodeHybrid(_ base: String, _ cls: [Int32], _ conf: [Float], _ text: String, partner: DiacritizerBackend) -> String? {
        let pieces = base.pySplit(" ")
        let theirs = partner.diacritize(Tashkeel.strip(text)).pySplit(" ")
        if theirs.count != pieces.count { return nil }
        var out: [String] = []
        out.reserveCapacity(pieces.count)
        var pos = 0
        for (k, w) in pieces.enumerated() {
            let n = w.pyLen
            let lo = min(pos, cls.count), hi = min(pos + n, cls.count)
            var seg = decode(w, cls[lo..<hi])
            if n > 1 && !theirs[k].isEmpty, let least = conf[min(pos, conf.count)..<min(pos + n, conf.count)].min(), least < gate {
                seg = theirs[k]
            }
            out.append(seg)
            pos += n + 1
        }
        return out.joined(separator: " ")
    }

    public func diacritize(_ text: String) -> String { diacritize(text, isCancelled: nil) }

    /// _Rawi.__call__: cancellation counts neither as an inference failure nor a cache entry.
    public func diacritize(_ text: String, isCancelled: (() -> Bool)?) -> String {
        if text.isEmpty || text.pyStrip.isEmpty { return text }
        lock.lock()
        let hit = cache[text]
        lock.unlock()
        if let hit { return hit }
        let stripped = Tashkeel.strip(text.nfd)
        if stripped.isEmpty { return text }
        let ids = encode(stripped)
        if ids.isEmpty { return text }
        var interrupted = false
        let stop: (() -> Bool)? = isCancelled.map { poll in
            { interrupted = interrupted || poll(); return interrupted }
        }
        var decoded: String?
        if let partner {
            if let (cls, conf) = classesWithConfidence(ids, isCancelled: stop) {
                decoded = decodeHybrid(stripped, cls, conf, text, partner: partner) ?? decode(stripped, cls)
            }
        } else if let cls = classes(ids, isCancelled: stop) {
            decoded = decode(stripped, cls)
        }
        // 2.22: Rawi did not answer: Barq vowels the text instead of it being read bare, which is a different text in
        // Arabic
        if interrupted { return text }
        guard let decoded else { return standIn(text, stripped) }
        lock.lock()
        fails = 0
        standInSaid = false
        lock.unlock()
        let result = Tashkeel.restoreHamza(text, decoded)
        if text.pyLen <= 200 {
            lock.lock()
            if cache[text] == nil {
                cache[text] = result
                cacheOrder.append(text)
                if cacheOrder.count > 512 { cache[cacheOrder.removeFirst()] = nil }
            }
            lock.unlock()
        }
        return result
    }
}

extension RawiDiacritizer {
    /// `_stand_in` (2.22): Barq diacritizes what Rawi did not answer for (the partner of Rawi + Barq, else `fallback`);
    /// the text as written when there is no Barq. A lasting failure (five in a row) is reported once, until Rawi
    /// answers again. Not cached: Rawi is asked again next time.
    func standIn(_ text: String, _ stripped: String) -> String {
        let barq = partner ?? fallback?()
        lock.lock()
        fails += 1
        let lasting = barq != nil && fails >= 5 && !standInSaid
        if lasting { standInSaid = true }
        lock.unlock()
        guard let barq else { return text }
        let out = barq.diacritize(stripped)
        if out.isEmpty { return text }
        if lasting { onLastingFailure?() }
        return Tashkeel.restoreHamza(text, out)
    }
}

/// Barq (برق), PlanetBlindTech's tashkeel engine by Shamseddin: port of `_Shams` in the
/// add-on's patched `ar_tashkeel.py`.
public final class BarqDiacritizer: DiacritizerBackend, @unchecked Sendable {
    public let id = "shams"
    private let handle: UnsafeMutableRawPointer
    private let lock = NSLock()

    public init?(modelURL: URL) {
        guard let h = modelURL.withUnsafeFileSystemRepresentation({ $0.flatMap { tashkeel_create($0) } }) else { return nil }
        tashkeel_set_restore_spelling(h, 0)   // never change letters, only add marks
        handle = h
        // the add-on warms it up once when loading
        _ = diacritize("نص")
    }

    deinit { tashkeel_destroy(handle) }

    public func diacritize(_ text: String) -> String {
        if text.isEmpty { return text }
        let bytes = Array(text.utf8CString)   // NUL-terminated; the length passed excludes the NUL
        lock.lock()
        defer { lock.unlock() }
        var n = 0
        guard let p = bytes.withUnsafeBufferPointer({ b in
            tashkeel_diacritize(handle, b.baseAddress, b.count - 1, &n)
        }) else { return text }
        defer { tashkeel_free_str(p) }
        // decode("utf-8", "replace")
        return String(decoding: UnsafeRawBufferPointer(start: p, count: n), as: UTF8.self)
    }
}
