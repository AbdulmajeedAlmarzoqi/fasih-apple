import Foundation
import FasihTextSupport

/// The text helpers of Fasih's NVDA driver (`addon_src/patch_driver.py`): which voice reads
/// which part of a text, and how long texts are cut into utterances.
public enum Segmentation {
    /// `_is_ar`: the Arabic blocks, presentation forms included.
    public static func isArabic(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return true
        default: return false
        }
    }

    /// One run of text for one voice.
    public struct Run: Equatable, Sendable {
        public var isArabic: Bool
        public var text: String
        public init(isArabic: Bool, text: String) { self.isArabic = isArabic; self.text = text }
    }

    /// `_split_by_script`: (is_arabic, chunk) runs, after ClaritySynth. Spaces and punctuation
    /// ride with the current run; marks (tashkeel) always belong to Arabic. A number placed
    /// between Arabic and Latin text goes with the Latin word that follows it (5 PM, 11 Pro),
    /// otherwise with the current run.
    public static func splitByScript(_ text: String) -> [Run] {
        var runs: [Run] = []
        var cur: [Unicode.Scalar] = [], pend: [Unicode.Scalar] = []
        var curAr: Bool?
        for ch in text.unicodeScalars {
            let want: Bool
            if ch.properties.generalCategory == .nonspacingMark && isArabic(ch) {
                want = true
            } else if ch.pyIsAlpha {
                want = isArabic(ch)
            } else {
                pend.append(ch)
                continue
            }
            if curAr == nil { curAr = want }
            if want != curAr {
                var give: [Unicode.Scalar] = []
                if !want, let k = pend.firstIndex(where: { $0.pyIsDigit }) {
                    give = Array(pend[k...])
                    pend = Array(pend[..<k])
                }
                cur += pend
                runs.append(Run(isArabic: curAr!, text: String(scalars: cur)))
                cur = give
                curAr = want
                pend = []
            }
            cur += pend
            pend = []
            cur.append(ch)
        }
        cur += pend
        if !cur.isEmpty { runs.append(Run(isArabic: curAr ?? true, text: String(scalars: cur))) }
        return runs
    }

    static let rxSentEnd = re("[.!?\u{061f}\u{06d4}]+[\"'\u{00bb}\u{201d})\\]]*(?:\\s+|$)|\n\\s*")
    static let rxSoftCut = re("[,;:\u{060c}\u{061b}]\\s+|\\s+")
    /// 2.23: a dot right after a digit is not a place to cut: it is often an ordinal's (21. yüzyıl, 3. Oktober) or a
    /// number's, and each piece is prepared on its own, so the ordinal lost its ending and the sentence was broken in two.
    /// 7255e18: only when what follows is a small letter or a month; a sentence that ends with a number (عام 1990. ثم عاد،
    /// item 4. Then) ends there again, in every language, as it did before 2.23
    static let ordinalNext = "[a-z\u{00DF}-\u{00F6}\u{00F8}-\u{00FF}\u{0131}\u{011F}\u{015F}]|(?:Januar|Februar|M\u{00E4}rz|April|Mai|"
        + "Juni|Juli|August|September|Oktober|November|Dezember|Ocak|\u{015E}ubat|Mart|Nisan|May\u{0131}s|Haziran|Temmuz|"
        + "A\u{011F}ustos|Eyl\u{00FC}l|Ekim|Kas\u{0131}m|Aral\u{0131}k)\\b"
    static let rxSentEndRun = re("(?:(?<![0-9])\\.|(?<=[0-9])\\.(?!\\s*(?:" + ordinalNext + "))|[!?\u{061f}\u{06d4}])(?:\\s*[.!?\u{061f}\u{06d4}])*[\"'\u{00bb}\u{201d})\\]]*(?:\\s+|$)|\n\\s*")

    /// `_sentence_groups`: pieces of about `size` characters, cut after a sentence end or a
    /// line break when there is one, else at a comma or space before `most` characters,
    /// else (one huge word) at `most`. Joined back, the pieces are the text.
    public static func sentenceGroups(_ text: String, size: Int = 200, most: Int = 400) -> [String] {
        let sc = text.scalars
        let n = sc.count
        var out: [String] = []
        var start = 0
        while n - start > most {
            var cut: Int?
            for m in rxSentEnd.finditer(text, start + 1, start + most) where m.end() - start >= size {
                cut = m.end()
                break
            }
            if cut == nil {
                let soft = rxSoftCut.finditer(text, start + 1, start + most).map { $0.end() }.filter { $0 - start >= size / 2 }
                cut = soft.last ?? start + most
            }
            out.append(String(scalars: sc[start..<cut!]))
            start = cut!
        }
        out.append(String(scalars: sc[start...]))
        return out.filter { !$0.isEmpty }
    }

    /// The longest piece of a sentence given to a voice at once, unless the user chose otherwise (Fasih 2.23's
    /// `piece_limit`, 400 characters as before).
    public static let defaultPieceLimit = 400

    /// `_sentences`: one sentence per piece, so every sentence is its own utterance (the voices
    /// were trained one sentence per recording; deep into a long utterance some lose their
    /// pitch). A piece shorter than `shortest` joins the next; one over `limit` characters is cut
    /// further, at a sentence end, a comma or a space (`sentenceGroups` with half the limit as
    /// its size, at least 50). 2.23: `limit` is the user's ("Longest piece of a sentence"); 0 leaves
    /// every sentence whole.
    public static func sentences(_ text: String, shortest: Int = 25, limit: Int = defaultPieceLimit) -> [String] {
        let sc = text.scalars
        var out: [String] = []
        var start = 0
        for m in rxSentEndRun.finditer(text) where m.end() - start >= shortest {
            out.append(String(scalars: sc[start..<m.end()]))
            start = m.end()
        }
        if start < sc.count {
            if !out.isEmpty && sc.count - start < shortest {
                out[out.count - 1] += String(scalars: sc[start...])
            } else {
                out.append(String(scalars: sc[start...]))
            }
        }
        var res: [String] = []
        for piece in out {
            res += limit > 0 && piece.pyLen > limit ? sentenceGroups(piece, size: max(50, limit / 2), most: limit) : [piece]
        }
        return res.filter { !$0.isEmpty }
    }
}

/// Latin text read by the Arabic voice when no other voice is installed at all
/// (`arabic_pipeline.latin_to_arabic`): a rough, fully vowelled Arabic transliteration.
public enum LatinTransliteration {
    static let fatha = "\u{064E}", kasra = "\u{0650}", damma = "\u{064F}", sukun = "\u{0652}"
    static let digraphs: [String: String] = ["sh": "ش", "ch": "تش", "th": "ث", "ph": "ف", "gh": "غ", "kh": "خ", "ck": "ك",
                                             "qu": "كو", "wh": "و"]
    static let consonants: [Unicode.Scalar: String] = [
        "b": "ب", "c": "ك", "d": "د", "f": "ف", "g": "گ", "h": "ه", "j": "ج", "k": "ك", "l": "ل", "m": "م",
        "n": "ن", "p": "پ", "q": "ك", "r": "ر", "s": "س", "t": "ت", "v": "ڤ", "w": "و", "x": "كْس", "z": "ز",
    ]
    /// vowel letter -> (haraka on the consonant before, long-vowel letter or "")
    static let vowels: [Unicode.Scalar: (String, String)] = [
        "a": (fatha, "ا"), "e": (kasra, "ي"), "i": (kasra, "ي"), "o": (damma, "و"), "u": (damma, "و"),
        "y": (kasra, "ي"), "à": (fatha, "ا"), "é": (kasra, "ي"), "è": (kasra, "ي"), "ê": (kasra, "ي"),
    ]
    static let start: [String: String] = [fatha: "أَ", kasra: "إِ", damma: "أُ"]
    /// `LATIN_NAMES`: letter names for acronyms and single letters.
    public static let names: [Unicode.Scalar: String] = [
        "a": "إِيه", "b": "بِي", "c": "سِي", "d": "دِي", "e": "إِي", "f": "إِف", "g": "جِي", "h": "إِتْش",
        "i": "آي", "j": "جِيه", "k": "كِيه", "l": "إِل", "m": "إِم", "n": "إِن", "o": "أُو", "p": "پِي",
        "q": "كْيُو", "r": "آر", "s": "إِس", "t": "تِي", "u": "يُو", "v": "ڤِي", "w": "دَبْلْيُو", "x": "إِكْس",
        "y": "وَاي", "z": "زِد",
    ]
    static let rxDoubled = re(#"(.)\1+"#)
    static let rxLatinWord = re("[A-Za-zÀ-ÿ]+")

    /// `_latin_word`.
    static func word(_ input: String) -> String {
        if input.pyIsUpper && input.pyLen > 1 && input.pyLen <= 5 {  // an acronym (NVDA, OK, PDF): letter by letter
            return input.pyLower.unicodeScalars.map { names[$0] ?? "" }.joined(separator: " ")
        }
        var w = rxDoubled.sub(#"\1"#, input.pyLower).scalars
        if w.count > 3 && w.last == "e" && !"aeiouy".unicodeScalars.contains(w[w.count - 2]) {
            w.removeLast()  // silent final e (file, make)
        }
        if w.count == 1, let n = names[w[0]] { return n }
        var out: [String] = []
        var i = 0
        while i < w.count {
            let two = i + 1 < w.count ? String(scalars: w[i...(i + 1)]) : ""
            var cons: String
            if let d = digraphs[two] {
                cons = d
                i += 2
            } else if let c = consonants[w[i]] {
                cons = c
                i += 1
                if cons == "ك" && w[i - 1] == "c" && i < w.count && "eiy".unicodeScalars.contains(w[i]) { cons = "س" }
            } else if let (h, long) = vowels[w[i]] {
                i += 1
                while i < w.count && vowels[w[i]] != nil { i += 1 }  // a vowel group is one vowel
                out.append(out.isEmpty ? start[h]! + long : long)
                continue
            } else {
                i += 1
                continue
            }
            // the consonant takes the vowel that follows it, or a sukun
            if i < w.count, let (h, long) = vowels[w[i]] {
                i += 1
                while i < w.count && vowels[w[i]] != nil { i += 1 }
                let last = i >= w.count
                out.append(cons + h + ((last || w.count <= 3) ? long : ""))
            } else {
                out.append(cons + sukun)
            }
        }
        return out.joined()
    }

    /// `latin_to_arabic`.
    public static func toArabic(_ text: String) -> String {
        rxLatinWord.sub(text) { word($0.value) }
    }
}
