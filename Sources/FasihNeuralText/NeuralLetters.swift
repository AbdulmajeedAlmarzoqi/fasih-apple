// The text front end of a neural voice trained on the vowelled letters themselves (Khaled Neural, Fasih 3.0): no
// phonetiser, one symbol a character.
//
// Port of neural.py's `fix_chars`, `_sun_article` and `Engine.char_ids`, by Riad Assoum (Fasih, GPL-3.0). Checked
// against the Python, code point for code point, on a fixture (Tests/FasihNeuralTextTests).

import FasihTextSupport

extension NeuralArabic {
    /// `Engine.char_ids`: diacritized Arabic to the ids of a model of the letters, one a character, by the model's own
    /// list (its .json). Arabic punctuation becomes the Latin marks the model was trained with, a text without a full
    /// stop gets one (a clean ending), and a character the model does not know is left out.
    public static func letterIDs(_ text: String, symbols: [Unicode.Scalar: Int64]) -> [Int64] {
        let latin = fixLetters(Array(text.unicodeScalars)).map { c -> Unicode.Scalar in
            switch c {
            case "\u{060C}": ","
            case "\u{061F}": "?"
            case "\u{061B}": ";"
            default: c
            }
        }
        var s = Array(String(scalars: latin).pyStrip.unicodeScalars)
        guard let last = s.last else { return [] }
        if last != "." && last != "!" && last != "?" { s.append(".") }
        // the model was trained with a space before the first word: without it the first sound came cut short
        s.insert(" ", at: 0)
        return s.compactMap { symbols[$0] }
    }

    /// `fix_chars`: what such a model needs: it reads the vowelled text as written and says most hidden long vowels
    /// (هَٰذَا، ٱللَّه، ٱلرَّحْمَٰن) on its own, but drops hamzat al-wasl at the start of speech and after a pause, and
    /// misreads هؤلاء and أولئك; those get the same treatment as for the other neural voices. Alif wasla inside a
    /// sentence stays as written.
    static func fixLetters(_ text: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(text.count + 16)
        var first = true
        for tok in words(text) {
            if tok.isEmpty || tok.first!.pyIsSpace {
                out += tok
                continue
            }
            let (a, z) = withoutPunctuation(tok)
            if a > tok.startIndex { first = true }
            let pause = z < tok.endIndex
            var w = Array(tok[a..<z])
            if theseWords.contains(bare(w)) { w = said(w, pause: pause) }
            w = sunArticle(w)
            if first { w = waslSaid(w) }
            out += tok[tok.startIndex..<a]
            out += w
            out += tok[z..<tok.endIndex]
            first = pause
        }
        return out
    }

    /// هؤلاء and أولئك, without their marks.
    private static let theseWords: Set<[Unicode.Scalar]> = [
        Array("\u{0647}\u{0624}\u{0644}\u{0627}\u{0621}".unicodeScalars),
        Array("\u{0623}\u{0648}\u{0644}\u{0626}\u{0643}".unicodeScalars),
    ]

    /// ت ث د ذ ر ز س ش ص ض ط ظ ل ن
    private static let sunLetters = Set(
        "\u{062A}\u{062B}\u{062F}\u{0630}\u{0631}\u{0632}\u{0633}\u{0634}\u{0635}\u{0636}\u{0637}\u{0638}\u{0644}\u{0646}".unicodeScalars)

    /// `_sun_article`: the article before a sun letter, written as the model was trained to read it: alif, a bare lam
    /// and the sun letter with its vowel and its shadda (وَسَائِلُ ٱلدِفَاعِ, without the shadda that the diacritizer may
    /// leave out, was read with its lam said, as before a moon letter). One of و ف ب ك may come before it.
    static func sunArticle(_ w: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var i = 0
        if let c = w.first, c == A.waw || c == A.fa || c == A.ba || c == A.kaf {
            i = w.count > 1 && (w[1] == A.fatha || w[1] == A.kasra) ? 2 : 1
        }
        guard i + 2 < w.count, w[i] == A.wasla || w[i] == A.alif, w[i + 1] == A.lam else { return w }
        var j = i + 2
        if w[j] == A.sukun { j += 1 }
        guard j < w.count, sunLetters.contains(w[j]) else { return w }
        let letter = w[j], sukunOnLam = j == i + 3
        j += 1
        var vowels: [Unicode.Scalar] = [], shadda = false
        while j < w.count, (0x064B...0x0652).contains(w[j].value) {
            if w[j] == A.shadda { shadda = true }
            if w[j] != A.shadda && w[j] != A.sukun { vowels.append(w[j]) }
            j += 1
        }
        // ٱلْتَقَى، ٱلْتِفَاتٌ: a lam with its sukun before a letter without shadda is no article
        if sukunOnLam && !shadda { return w }
        // the vowel, then the shadda, as Unicode orders them
        return Array(w[..<i]) + [A.alif, A.lam, letter] + vowels + [A.shadda] + w[j...]
    }
}
