import Foundation
import FasihTextSupport

/// Port of Fasih 2.2's `scripts/tr_prep.py`: the Turkish text front end. Numbers with thousands dots and decimal commas,
/// ordinals (3. → üçüncü), dates, times, percentages (%50 → yüzde elli), currencies (₺, TL), common abbreviations, and a
/// case ending written after a number with an apostrophe (2023'te → iki bin yirmi üçte), in words before the engine
/// reads the text. Used for Turkish voices, and by the trainer.
public enum TrPrep {
    static let units = ["sıfır", "bir", "iki", "üç", "dört", "beş", "altı", "yedi", "sekiz", "dokuz"]
    static let tens = ["", "on", "yirmi", "otuz", "kırk", "elli", "altmış", "yetmiş", "seksen", "doksan"]
    static let months = ["Ocak", "Şubat", "Mart", "Nisan", "Mayıs", "Haziran", "Temmuz", "Ağustos", "Eylül", "Ekim", "Kasım", "Aralık"]
    static let abbreviations: [(PyRegex, String)] = [
        (#"\bvb\."#, "ve benzeri"), (#"\bvs\."#, "vesaire"), (#"\bDr\."#, "doktor"), (#"\bProf\."#, "profesör"),
        (#"\bDoç\."#, "doçent"), (#"\börn\."#, "örneğin"), (#"\byy\."#, "yüzyıl"), (#"\bNo\."#, "numara"), (#"\bTel\."#, "telefon"),
        (#"\bsn\."#, "sayın"), (#"\bkm/sa\b"#, "kilometre saat"), (#"\bkm\b"#, "kilometre"), (#"\bkg\b"#, "kilogram"),
        (#"\bcm\b"#, "santimetre"), (#"\bTL\b"#, "lira"), (#"\bTBMM\b"#, "Türkiye Büyük Millet Meclisi"), (#"\bABD\b"#, "A B D"),
    ].map { (re($0.0), $0.1) }
    static let vowels = Set("aeıioöuü".unicodeScalars)

    /// `below1000`; also given the thousand millions of a number (Python's `U[h]` fails from 1,000 of them on).
    static func below1000(_ n: Int) throws -> String {
        let h = n / 100, r = n % 100, t = r / 10, u = r % 10
        var out: [String] = []
        if h != 0 {
            guard h == 1 || h < units.count else { throw EnPrep.Raised() }
            out.append(h == 1 ? "yüz" : units[h] + " yüz")
        }
        if t != 0 { out.append(tens[t]) }
        if u != 0 { out.append(units[u]) }
        return out.joined(separator: " ")
    }

    static func number(_ value: PyNatural) throws -> String {
        if value.isZero { return "sıfır" }
        var out: [String] = []
        let (bn, rest) = value.divmod(pow10: 9)
        let m = rest / 1_000_000, t = rest / 1000 % 1000, n = rest % 1000
        if !bn.isZero {
            guard let b = bn.small else { throw EnPrep.Raised() }
            out.append(try below1000(b) + " milyar")
        }
        if m != 0 { out.append(try below1000(m) + " milyon") }
        if t != 0 { out.append(t == 1 ? "bin" : try below1000(t) + " bin") }
        if n != 0 { out.append(try below1000(n)) }
        return out.joined(separator: " ")
    }

    public static func number(_ n: Int) -> String { (try? number(PyNatural(n))) ?? String(n) }

    /// `_harmony`: the vowel of a suffix by four-way harmony; the last vowel of the word decides (i ı ü u).
    static func harmony(_ word: String) -> String {
        let last = word.unicodeScalars.reversed().first { vowels.contains($0) }.map(String.init) ?? "e"
        return ["e": "i", "i": "i", "a": "ı", "ı": "ı", "o": "u", "u": "u", "ö": "ü", "ü": "ü"][last]!
    }

    /// `ordinal`: 3 → üçüncü, -(I)ncI after the number's last word, by vowel harmony.
    static func ordinal(_ n: Int) throws -> String {
        let w = try number(PyNatural(n))
        let last = w.pySplit.last ?? ""
        let v = harmony(last)
        return w + (last.unicodeScalars.last.map { vowels.contains($0) } == true ? "nc" + v : v + "nc" + v)
    }

    /// `_num`: a number written with thousands dots.
    static func num(_ s: String) throws -> PyNatural { try PyNatural(digits: s.pyReplace(".", "")) }

    static let rxDate = re(#"\b(\d{1,2})[./](\d{1,2})[./](\d{4})\b"#)
    static let rxTime = re(#"\b(\d{1,2}):(\d{2})\b"#)
    static let rxOrdinal = re(#"\b(\d{1,4})\.(?=\s+\w)"#)
    static let rxPercent = re(#"%\s?(\d+(?:,\d+)?)"#)
    static let rxLira = re(#"(\d[\d.]*)\s*(₺|TL)"#)
    static let rxDollar = re(#"(\d[\d.]*)\s*\$"#)
    static let rxEuro = re(#"(\d[\d.]*)\s*€"#)
    static let rxSuffix = re(#"\b(\d{1,3}(?:\.\d{3})+|\d+)['’]([a-zçğıöşü]+)"#)
    static let rxDecimal = re(#"\b(\d{1,3}(?:\.\d{3})+|\d+),(\d+)\b"#)
    static let rxThousands = re(#"\b\d{1,3}(?:\.\d{3})+\b"#)
    static let rxCardinal = re(#"\b\d{1,12}\b"#)

    /// `prepare`, as the driver calls it (`_other_prep`): the text unchanged where the Python raises.
    public static func prepare(_ text: String) -> String { (try? prepareChecked(text)) ?? text }

    /// `prepare`: throws where the Python raises (a thousand thousand millions or more, more than 4,300 digits).
    static func prepareChecked(_ input: String) throws -> String {
        let guarded = MoreLanguages.Guard()
        func small(_ s: String?) -> Int { MoreLanguages.small(s ?? "") }
        var text = input.nfc.pyReplace("’", "'")
        for (rx, rep) in abbreviations { text = rx.sub(rep, text) }
        text = rxDate.sub(text, guarded { m in
            let d = small(m.group(1)), mo = small(m.group(2))
            guard (1...31).contains(d), (1...12).contains(mo) else { return m.value }
            let y = m.group(3) ?? ""
            return "\(try number(PyNatural(d))) \(months[mo - 1]) \(y.isEmpty ? "" : try number(PyNatural(small(y))))"
        })
        try guarded.check()
        text = rxTime.sub(text, guarded { m in
            guard small(m.group(1)) < 25 && small(m.group(2)) < 60 else { return m.value }
            return "\(try number(PyNatural(small(m.group(1))))) \(m.group(2) != "00" ? try number(PyNatural(small(m.group(2)))) : "")"
        })
        try guarded.check()
        // ordinal: 3. sınıf, 21. yüzyıl
        text = rxOrdinal.sub(text, guarded { m in try ordinal(small(m.group(1))) })
        try guarded.check()
        text = rxPercent.sub(text) { m in "yüzde " + m.group(1)! }
        text = rxLira.sub(text, guarded { m in try number(try num(m.group(1)!)) + " lira" })
        try guarded.check()
        text = rxDollar.sub(text, guarded { m in try number(try num(m.group(1)!)) + " dolar" })
        try guarded.check()
        text = rxEuro.sub(text, guarded { m in try number(try num(m.group(1)!)) + " avro" })
        try guarded.check()
        // a suffix after a number: 2023'te, 5'i → the number in words with the suffix on its last word
        text = rxSuffix.sub(text, guarded { m in try number(try num(m.group(1)!)) + m.group(2)! })
        try guarded.check()
        text = rxDecimal.sub(text, guarded { m in
            "\(try number(try num(m.group(1)!))) virgül \(try number(try PyNatural(digits: m.group(2)!)))"
        })
        try guarded.check()
        text = rxThousands.sub(text, guarded { m in try number(try num(m.value)) })
        try guarded.check()
        text = rxCardinal.sub(text, guarded { m in try number(PyNatural(small(m.value))) })
        try guarded.check()
        return text
    }
}
