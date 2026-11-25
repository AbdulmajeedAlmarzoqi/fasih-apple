import CBarq
import CRawi
import Foundation
import FasihTextSupport

/// A diacritizer backend: text in, the same text with harakat added out.
/// It returns its input unchanged when it cannot do better (never throws), as the
/// add-on's backends do, so speech never stops because of tashkeel.
public protocol DiacritizerBackend: AnyObject, Sendable {
    /// The add-on's identifier ("rawi" or "shams", which is Barq).
    var id: String { get }
    func diacritize(_ text: String) -> String
}

/// The diacritizers Fasih offers (the add-on's `_DIAC` list).
public enum DiacritizerKind: String, CaseIterable, Codable, Sendable {
    /// Rawi, the most accurate (the default).
    case rawi
    /// Barq, PlanetBlindTech's engine, the fastest. "shams" is the add-on's internal id.
    case barq = "shams"
}

/// Rawi (TigreGotico's Rawi v3, fine-tuned for Fasih): port of `_Rawi` in the add-on's
/// `ar_tashkeel.py` (rawi_client.py), with the model computed in process by CRawi.
public final class RawiDiacritizer: DiacritizerBackend, @unchecked Sendable {
    public let id = "rawi"
    private let model: OpaquePointer
    private let charToIdx: [Unicode.Scalar: Int32]
    private let multiCharToIdx: [String: Int32]
    private let idxToDiac: [Int32: String]
    private let unkID: Int32
    private let lock = NSLock()
    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []

    /// `modelURL`: rawi_fasih.bin (Tools/rawi/export_rawi.py); `vocabURL`: Rawi's vocab.json.
    public init?(modelURL: URL, vocabURL: URL) {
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

    /// `_encode`: one id per code point (unknown characters looked up again in NFC).
    func encode(_ text: String) -> [Int32] {
        text.unicodeScalars.map { ch in
            if let i = charToIdx[ch] { return i }
            let nfc = String(ch).nfc
            let sc = Array(nfc.unicodeScalars)
            if sc.count == 1, let i = charToIdx[sc[0]] { return i }
            return multiCharToIdx[nfc] ?? unkID
        }
    }

    /// `_decode`: each character followed by the mark its class stands for.
    func decode(_ base: String, _ classes: [Int32]) -> String {
        var out = String.UnicodeScalarView()
        for (i, ch) in base.unicodeScalars.enumerated() {
            out.append(ch)
            if i < classes.count, classes[i] != 0, let s = idxToDiac[classes[i]], !s.isEmpty {
                out.append(contentsOf: s.unicodeScalars)
            }
        }
        return String(out)
    }

    /// The model's raw mark classes for some ids (exposed for tests).
    func classes(_ ids: [Int32]) -> [Int32]? {
        var out = [Int32](repeating: 0, count: ids.count)
        let rc = ids.withUnsafeBufferPointer { inp in
            out.withUnsafeMutableBufferPointer { o in rawi_run(model, inp.baseAddress, ids.count, o.baseAddress) }
        }
        return rc == 0 ? out : nil
    }

    /// `_Rawi.__call__`.
    public func diacritize(_ text: String) -> String {
        if text.isEmpty || text.pyStrip.isEmpty { return text }
        lock.lock()
        let hit = cache[text]
        lock.unlock()
        if let hit { return hit }
        let stripped = Tashkeel.strip(text.nfd)
        if stripped.isEmpty { return text }
        let ids = encode(stripped)
        if ids.isEmpty { return text }
        guard let cls = classes(ids) else { return text }
        let result = Tashkeel.restoreHamza(text, decode(stripped, cls))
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
