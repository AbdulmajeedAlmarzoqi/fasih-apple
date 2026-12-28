import FasihClarity
import Foundation
import FasihTextSupport

/// Port of Fasih's `scripts/en_prep.py` (2.1): the English text front end for Fasih's English
/// voices (Bdl, Evan, Arthur, and the English of bilingual voices).
///
/// RHVoice's English reads plain words and numbers well; what it misses is what screen readers
/// meet all day: money, dates, decades, decimals and percentages (the British language drops
/// the point and the percent sign), abbreviations, keyboard keys, web and e-mail addresses, file
/// names, units and Roman numerals. This rewrites those into the words a person would say,
/// before the text reaches the engine.
public enum EnPrep {
    static let ones = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".pySplit
    static let tens = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".pySplit
    static let months = "January February March April May June July August September October November December".pySplit
    static let ordinals: [String: String] = ["one": "first", "two": "second", "three": "third", "five": "fifth", "eight": "eighth",
                                             "nine": "ninth", "twelve": "twelfth"]

    /// The Python raised (an index or key it does not have, a number too long for `int()`):
    /// `_en` then speaks the text unchanged.
    struct Raised: Error {}

    /// `words`: in words, including millions, billions and trillions, for the
    /// places the engine does not handle (years, dates, Roman numerals). A negative number from
    /// a Roman numeral such as VVVVVX (-15) indexes ONES from its end, as Python does, and below
    /// -20 raises.
    static func words(_ n: Int) throws -> String {
        if n < 20 {
            guard n >= -ones.count else { throw Raised() }
            return ones[n < 0 ? ones.count + n : n]
        }
        if n < 100 { return tens[n / 10] + (n % 10 != 0 ? "-" + ones[n % 10] : "") }
        if n < 1000 { return try ones[n / 100] + " hundred" + (n % 100 != 0 ? " " + words(n % 100) : "") }
        for (size, name) in [(1_000_000_000_000, "trillion"), (1_000_000_000, "billion"), (1_000_000, "million"), (1000, "thousand")]
        where n >= size {
            return try words(n / size) + " " + name + (n % size != 0 ? " " + words(n % size) : "")
        }
        throw Raised()
    }

    /// `words(int(s))` for a run of decimal digits of any length (Python's integers have no
    /// limit; `int()` refuses more than 4,300 digits).
    static func words(digits s: String) throws -> String {
        var d = s.unicodeScalars.map { Int($0.properties.numericValue ?? 0) }
        guard d.count <= 4300 else { throw Raised() }
        while d.count > 1 && d[0] == 0 { d.removeFirst() }
        return try words(digits: d[...])
    }

    static func words(digits d: ArraySlice<Int>) throws -> String {
        if d.count <= 18 { return try words(d.reduce(0) { $0 * 10 + $1 }) }
        let low = d.suffix(12).reduce(0) { $0 * 10 + $1 }
        return try words(digits: d.dropLast(12)) + " trillion" + (low != 0 ? " " + words(low) : "")
    }

    /// `words` for the bilingual voices' numbers (the driver's `_en_bilingual`).
    public static func numberWords(_ n: Int) -> String { (try? words(n)) ?? String(n) }

    /// Python's `str.rpartition`.
    static func rpartition(_ s: String, _ sep: String) -> (String, String, String) {
        guard let r = s.range(of: sep, options: [.literal, .backwards]) else { return ("", "", s) }
        return (String(s[..<r.lowerBound]), sep, String(s[r.upperBound...]))
    }

    /// `ordinal`.
    static func ordinal(_ n: Int) throws -> String {
        let w = try words(n)
        let hyphen = w.pyContains("-")
        var (head, _, last) = hyphen ? rpartition(w, "-") : rpartition(w, " ")
        let sep = hyphen ? "-" : " "
        if let o = ordinals[last] { last = o }
        else if last.pyEndsWith("y") { last = last.py(nil, -1) + "ieth" }
        else { last += "th" }
        if !head.isEmpty { head += sep }
        return head + last
    }

    /// `year`: 1990 -> nineteen ninety, 2026 -> twenty twenty-six, 2005 -> two thousand five,
    /// 1900 -> nineteen hundred.
    static func year(_ n: Int) throws -> String {
        if (2000...2009).contains(n) || n < 1000 || n >= 10000 { return try words(n) }
        let hi = n / 100, lo = n % 100
        if lo == 0 { return try words(hi) + " hundred" }
        return try words(hi) + " " + (lo < 10 ? "oh " + ones[lo] : words(lo))
    }

    /// `decade`: 1990 -> nineteen nineties, 2000 -> two thousands, 80 -> eighties.
    static func decade(_ n: Int) throws -> String {
        if n < 100 { return tens[n / 10].py(nil, -1) + "ies" }
        if n % 100 == 0 { return try year(n) + "s" }
        let w = try year(n)
        return n % 100 == 10 ? w + "s" : w.py(nil, -1) + "ies"
    }

    static let romanValues: [Unicode.Scalar: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000]

    /// `roman`.
    static func roman(_ s: String) -> Int {
        var total = 0, prev = 0
        for c in s.unicodeScalars.reversed() {
            let v = romanValues[c]!
            total = v < prev ? total - v : total + v
            prev = max(prev, v)
        }
        return total
    }

    /// Python's `int()` of a run of decimal digits (any script).
    static func pyInt(_ s: String) -> Int {
        s.unicodeScalars.reduce(0) { $0 &* 10 &+ Int($1.properties.numericValue ?? 0) }
    }

    static let letterSymbols: [String: String] = [
        ".": "dot", "/": "slash", "\\": "backslash", "-": "dash", "_": "underscore", ":": "colon",
        "?": "question mark", "=": "equals", "&": "and", "#": "hash", "~": "tilde", "%": "percent",
        "+": "plus", "@": "at",
    ]
    /// `EXT_SAY`: file extensions read after "dot".
    static let extSay: [String] = ["zip", "exe", "jar", "rar", "pdf", "docx", "doc", "txt", "md", "html", "htm", "css", "js", "py",
                                   "json", "csv", "png", "jpg", "jpeg", "gif", "mp3", "mp4", "wav", "ogg", "xlsx", "pptx", "xml",
                                   "ini", "log", "srt", "epub", "apk", "iso", "dll", "bat", "sh", "nvda-addon"]
    /// `EXT_WORD`: said, not spelled.
    static let extWord: Set<String> = ["zip", "exe", "jar", "rar", "doc", "docx", "gif", "jpeg", "log", "ini", "iso", "bat"]

    /// `_spell`.
    static func spell(_ s: String) -> String { s.pyUpper.unicodeScalars.map { String($0) }.joined(separator: " ") }

    static let rxVowel = re("[aeiouy]")

    /// `_url_part`: one piece between symbols: www and short consonant clusters are spelled,
    /// words left to the engine.
    static func urlPart(_ p: String) -> String {
        if p.pyLower == "www" { return "W W W" }
        if p.pyLen <= 3 && p.pyIsAlpha && rxVowel.search(p.pyLower) == nil { return spell(p) }
        return p
    }

    static let rxScheme = re("(https?|ftp|file)://", .ignoreCase)
    static let rxAddressSplit = re(#"([./\\\-_:?=&#~%+@])"#)

    /// `say_address`.
    public static func sayAddress(_ input: String) -> String {
        var s = input
        var out: [String] = []
        if let m = rxScheme.match(s) {
            out.append((m.group(1)!.pyLower == "file" ? "file" : spell(m.group(1)!)) + " colon slash slash")
            s = m.after
        }
        for piece in rxAddressSplit.split(s) where !piece.isEmpty {
            out.append(letterSymbols[piece] ?? urlPart(piece))
        }
        return out.joined(separator: " ")
    }

    /// `_ext`.
    static func ext(_ input: String) -> String {
        let e = input.pyLower
        if extWord.contains(e) { return e }
        if e.pyContains("-") {
            // nvda-addon: each part on its own (N V D A addon), not one long spelling
            return e.pySplit("-").filter { !$0.isEmpty }.map(ext).joined(separator: " ")
        }
        return e.pyLen <= 4 ? spell(e) : e      // pdf, docx: spelled; longer ones are words (addon, sqlite)
    }

    static let keys: [String: String] = [
        "ctrl": "Control", "control": "Control", "alt": "Alt", "shift": "Shift", "del": "Delete", "delete": "Delete",
        "esc": "Escape", "escape": "Escape", "ins": "Insert", "insert": "Insert", "pgup": "Page Up", "pgdn": "Page Down",
        "pageup": "Page Up", "pagedown": "Page Down", "win": "Windows", "windows": "Windows", "cmd": "Command",
        "tab": "Tab", "enter": "Enter", "space": "Space", "home": "Home", "end": "End", "backspace": "Backspace",
        "nvda": "N V D A", "capslock": "Caps Lock", "numpad": "Num Pad", "fn": "F N", "up": "Up", "down": "Down",
        "left": "Left", "right": "Right", "applications": "Applications", "apps": "Applications", "prtsc": "Print Screen",
    ]
    /// `UNITS`, in the Python dict's order (the order of the alternatives built from it).
    static let unitList = [
        ("km", "kilometres"), ("kg", "kilograms"), ("g", "grams"), ("mg", "milligrams"), ("cm", "centimetres"),
        ("mm", "millimetres"), ("km/h", "kilometres per hour"), ("mph", "miles per hour"), ("mi", "miles"),
        ("ft", "feet"), ("lb", "pounds"), ("lbs", "pounds"), ("oz", "ounces"), ("ml", "millilitres"),
        ("l", "litres"), ("kb", "kilobytes"), ("mb", "megabytes"), ("gb", "gigabytes"), ("tb", "terabytes"),
        ("kbps", "kilobits per second"), ("mbps", "megabits per second"), ("ghz", "gigahertz"), ("mhz", "megahertz"),
        ("khz", "kilohertz"), ("hz", "hertz"), ("ms", "milliseconds"), ("°c", "degrees Celsius"),
        ("°f", "degrees Fahrenheit"), ("mah", "milliamp hours"), ("w", "watts"), ("kw", "kilowatts"), ("v", "volts"),
        ("gbps", "gigabits per second"), ("kwh", "kilowatt hours"), ("db", "decibels"), ("fps", "frames per second"),
        ("px", "pixels"), ("kcal", "kilocalories"), ("min", "minutes"), ("mins", "minutes"), ("sec", "seconds"),
        ("secs", "seconds"), ("hr", "hours"), ("hrs", "hours"), ("m²", "square metres"), ("m³", "cubic metres"),
        ("km²", "square kilometres"), ("km³", "cubic kilometres"), ("cm²", "square centimetres"),
        ("cm³", "cubic centimetres"), ("ft²", "square feet"), ("°", "degrees"), ("º", "degrees"),
    ]
    static let units = Dictionary(uniqueKeysWithValues: unitList)
    static let unitNames = unitList.map(\.0).sorted { $0.pyLen > $1.pyLen }
    static let unitsOne = [
        "kilometres": "kilometre", "kilograms": "kilogram", "grams": "gram", "milligrams": "milligram",
        "centimetres": "centimetre", "millimetres": "millimetre", "miles": "mile", "feet": "foot", "pounds": "pound",
        "ounces": "ounce", "millilitres": "millilitre", "litres": "litre", "kilobytes": "kilobyte",
        "megabytes": "megabyte", "gigabytes": "gigabyte", "terabytes": "terabyte", "hertz": "hertz",
        "milliseconds": "millisecond", "degrees Celsius": "degree Celsius",
        "degrees Fahrenheit": "degree Fahrenheit", "watts": "watt", "kilowatts": "kilowatt", "volts": "volt",
        "decibels": "decibel", "pixels": "pixel", "kilocalories": "kilocalorie", "minutes": "minute",
        "seconds": "second", "hours": "hour", "degrees": "degree", "square metres": "square metre",
        "cubic metres": "cubic metre", "square kilometres": "square kilometre",
        "cubic kilometres": "cubic kilometre", "square centimetres": "square centimetre",
        "cubic centimetres": "cubic centimetre", "square feet": "square foot",
        "kilobits per second": "kilobit per second", "megabits per second": "megabit per second",
        "gigabits per second": "gigabit per second", "kilowatt hours": "kilowatt hour",
        "frames per second": "frame per second", "milliamp hours": "milliamp hour",
        "kilometres per hour": "kilometre per hour", "miles per hour": "mile per hour",
    ]
    static let abbreviations: [(PyRegex, String)] = [
        (re(#"\bDr\.(?=\s+[A-Z])"#), "Doctor"), (re(#"\bProf\.(?=\s+[A-Z])"#), "Professor"), (re(#"\bMrs\."#), "Missus"),
        (re(#"\bMs\.(?=\s+[A-Z])"#), "Miz"), (re(#"\bJr\."#), "Junior"), (re(#"\bSr\."#), "Senior"), (re(#"\bvs\.?(?=\s)"#), "versus"),
        (re(#"\bapprox\."#), "approximately"), (re(#"\b[Nn]o\.\s?(?=\d)"#), "number "), (re(#"\be\.g\."#), "for example"),
        (re(#"\bi\.e\."#), "that is"), (re(#"\bSt\.(?=\s+[A-Z])"#), "Saint"), (re(#"\bAve\."#), "Avenue"), (re(#"\bDept\."#), "Department"),
        (re(#"\bFig\.\s?(?=\d)"#), "figure "), (re(#"\bVol\.\s?(?=\d)"#), "volume "), (re(#"\bpp\.\s?(?=\d)"#), "pages "),
        (re(#"\bp\.\s?(?=\d)"#), "page "), (re(#"\bca\.\s?(?=\d)"#), "circa "), (re(#"\betc\.?"#), "et cetera"),
    ]
    static let regnal = "Henry|Louis|Elizabeth|George|Edward|Charles|James|William|Richard|John|Pope|King|Queen|Pius|Leo|Benedict|"
        + "Gregory|Peter|Philip|Frederick|Napoleon|Mary|Anne|Victoria|Ramses|Mehmed|Suleiman|Selim|Murad|Alexander|Nicholas"
    static let counted = "War|Chapter|Part|Volume|Book|Act|Scene|Section|Phase|Episode|Season|Article|Appendix|Unit|Level|Grade"
    static let currencies = [
        "$": ("dollar", "dollars", "cent", "cents"), "£": ("pound", "pounds", "penny", "pence"),
        "€": ("euro", "euros", "cent", "cents"), "¥": ("yen", "yen", "", ""), "₩": ("won", "won", "", ""),
        "₹": ("rupee", "rupees", "paisa", "paise"), "₺": ("lira", "lira", "", ""),
    ]
    static let rxDecimalComma = re(#"\d{1,3},\d{2}"#)

    /// `str(int(s))` of a run of decimal digits (any script): ASCII digits, no leading zero. Throws where Python's
    /// int() refuses (over 4,300 digits).
    static func pyIntString(_ s: String) throws -> String {
        let digits = s.unicodeScalars.map { Int($0.properties.numericValue ?? 0) }
        guard digits.count <= 4300 else { throw Raised() }
        let significant = digits.drop { $0 == 0 }
        return significant.isEmpty ? "0" : significant.map(String.init).joined()
    }

    /// `_money` (2.2: an amount is never deleted or scaled: £0.00 is zero pounds, ¥0.50 is zero point five yen, the
    /// yen having no minor unit, and a comma before exactly two final digits, 2,50 €, is a decimal comma).
    static func money(_ sym: String, _ wholeIn: String, _ fracIn: String?) throws -> String {
        let (one, many, sub1, subn) = currencies[sym]!
        var whole = wholeIn, frac = fracIn
        if frac == nil && rxDecimalComma.fullmatch(whole) != nil {
            let parts = whole.pySplit(",")
            whole = parts[0]
            frac = parts[1]
        }
        whole = whole.pyReplace(",", "")
        let w = whole.isEmpty ? "0" : try pyIntString(whole)
        let frac2: String? = frac.flatMap { $0.isEmpty ? nil : $0 }
        if let frac2, frac2.pyRStrip("0").pyLen > 2 { return w + "." + frac2 + " " + many }
        let f: Int
        if let frac2 {
            let padded = frac2.pyLen < 2 ? frac2 + String(repeating: "0", count: 2 - frac2.pyLen) : frac2
            f = Int(try pyIntString(padded.py(nil, 2)))!
        } else {
            f = 0
        }
        if sub1.isEmpty {   // no minor unit: the decimal is read as a decimal
            var num = w
            if let frac2, try pyIntString(frac2) != "0" {
                var kept = Array(frac2.unicodeScalars)
                while kept.last == "0" { kept.removeLast() }
                num += " point " + kept.map { String($0) }.joined(separator: " ")
            }
            return "\(num) \(w == "1" && f == 0 ? one : many)"
        }
        var out: [String] = []
        if w != "0" || f == 0 { out.append("\(w) \(w == "1" ? one : many)") }
        if f != 0 {
            out.append("\(f) \(f == 1 ? sub1 : subn)")
        }
        return out.joined(separator: " and ")
    }

    // web and e-mail addresses, Windows paths, file names
    static let rxURL = re(#"(?:(?:https?|ftp|file)://|www\.)[^\s<>\"]+[^\s<>\".,;:!?)]"#, .ignoreCase)
    static let rxEmail = re(#"\b[\w.+-]+@[\w-]+(?:\.[\w-]+)+\b"#)
    static let rxWindowsPath = re(#"\b([A-Za-z]):\\((?:[^\\\s]+\\?)*)"#)
    /// The extensions longest first (ties in any order: two of the same length never match the same text).
    static let rxFileName = re(#"\b([\w-]+)\.("# + extSay.enumerated().sorted { a, b in
        a.element.pyLen != b.element.pyLen ? a.element.pyLen > b.element.pyLen : a.offset < b.offset
    }.map { $0.element.pyReplace("-", "\\-") }.joined(separator: "|") + #")\b"#, .ignoreCase)
    // keyboard shortcuts: Ctrl+Alt+Del, Alt+F4, NVDA+Shift+B
    static let rxKeys = re(#"\b(?:[A-Za-z]+\d*\s*\+\s*)+[A-Za-z0-9]+\b"#)
    static let rxPlusSplit = re(#"\s*\+\s*"#)
    static let rxFunctionKey = re(#"^F(\d{1,2})$"#)
    static let rxCtrl = re(#"\bCtrl\b"#)
    // money: $12.50, £5, €1,000, 12.50 €
    static let rxMoneyBefore = re(#"([$£€¥₩₹₺])\s?(\d[\d,]*)(?:\.(\d+))?\b"#)
    static let rxMoneyAfter = re(#"\b(\d[\d,]*)(?:\.(\d{1,2}))?\s?([€$£¥₩₹₺])(?!\s?\d)"#)
    // dates: 2026-12-04, 04/12/2026, 12/04/2026 (American)
    static let rxIsoDate = re(#"(?<![\w/-])(\d{4})([-/])(\d{1,2})\2(\d{1,2})(?![\w/]|-\d)"#)
    static let rxSlashDate = re(#"\b(\d{1,2})[/.](\d{1,2})[/.](\d{4}|\d{2})\b"#)
    // 2.22: ordinals, clock times, short weekday and month names in dates, a year after a month
    static let rxOrdinal = re(#"(?<![\d,.])\b(\d{1,3}(?:,\d{3})+|\d{1,15})(st|nd|rd|th|ST|ND|RD|TH)\b"#)
    static let rxClock = re(#"(?<![\d:.])([01]?\d|2[0-3]):([0-5]\d)(?![\d:])(?:\s?([AaPp])\.?\s?[Mm]\.?(?![A-Za-z]))?"#)
    /// 2.23: what follows a clock time whose AM. or p.m. ends a sentence: the end of the text, or a capital, a quote or a
    /// bracket that starts the next sentence
    static let rxClockSentenceEnd = re("\\s*(?:$|[A-Z\"'(\u{2018}\u{201C}])")
    /// `dot`: an abbreviation's full stop, kept where it ends a sentence.
    static let abbreviationDot = #"(?:\.(?=,|\s*\d|\s+[a-z]))?"#
    static let shortMonth = "(Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sept?|Oct|Nov|Dec)"
    static let shortMonths: [String: String] = {
        var full = Dictionary(uniqueKeysWithValues: zip("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".pySplit, months))
        full["Sept"] = "September"
        return full
    }()
    static let shortDays: [String: String] = ["Mon": "Monday", "Tue": "Tuesday", "Tues": "Tuesday", "Wed": "Wednesday",
                                              "Thu": "Thursday", "Thur": "Thursday", "Thurs": "Thursday", "Fri": "Friday",
                                              "Sat": "Saturday", "Sun": "Sunday"]
    static let shortDay = "(Mon|Tues?|Wed|Thu(?:rs?)?|Fri|Sat|Sun)"
    static let rxMonthBeforeNumber = re(#"\b"# + shortMonth + #"\.?(?=\s+\d)"#)
    static let rxMonthAfterNumber = re(#"(?<=\d)(\s+)"# + shortMonth + #"\b"# + abbreviationDot)
    static let rxDayInDate = re(#"\b"# + shortDay + #"\.?(?=,?\s*(?:\d|(?:"# + months.joined(separator: "|") + #")\b))"#)
    static let rxDayRange = re(#"\b"# + shortDay + #"\.?(\s*(?:-|\u2013|to|through)\s*)"# + shortDay + #"\b"# + abbreviationDot)
    static let rxDayAlone = re(#"\b(Tues?|Thu(?:rs?)?|Fri)\b"# + abbreviationDot)
    static let rxDayInList = re(#"(day(?:,| and| or|, and|, or)\s+)(Mon|Wed|Sat|Sun)\b"# + abbreviationDot)
    static let rxYearAfterMonth = re(#"\b("# + months.joined(separator: "|") + #")(\s+(?:\d{1,2}(?:st|nd|rd|th)?|[a-z]+(?:-[a-z]+)?(?:st|nd|rd|th)),?|,)?\s+(1[1-9]\d\d|20\d\d)\b(?![\d:.,]\d)"#)
    // decades and years
    static let rxDecade = re(#"\b(1[1-9]\d0|20[0-9]0)s\b"#)
    static let rxShortDecade = re(#"(?:'|\b)([2-9]0)s\b"#)
    static let rxYearAfter = re(#"\b(in|since|by|until|till|from|to|of|year|before|after|around|circa|during|early|late|mid|born|class|copyright|summer|winter|spring|autumn|fall)\s+(1[1-9]\d\d|20[1-9]\d)\b(?!\s*(?:%|percent|[a-z]))"#, .ignoreCase)
    static let rxYearEra = re(#"\b(1[1-9]\d\d|20\d\d)\s*(BC|BCE|AD|CE)\b"#)
    // Roman numerals: World War II, Chapter IV, Henry VIII, Louis XIV
    static let rxCounted = re(#"\b("# + counted + #")\s+([IVXLC]{1,6})\b"#)
    static let rxRegnal = re(#"\b("# + regnal + #")\s+([IVXLC]{1,6})\b"#)
    // numbers: percentages, decimals, IP-style dotted numbers
    static let rxPercent = re(#"(\d)\s?%"#)
    /// (2.2: also right after a letter: v1.12.20 is a version, not 1.12 point 2 0)
    static let rxDotted = re(#"(?<![\d.])(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?\b"#)
    static let rxDecimal = re(#"\b(\d+)\.(\d+)\b"#)
    // units after a number
    static let rxUnit: PyRegex = {
        let plain = unitNames.filter { !["km/h", "°c", "°f"].contains($0) }
        return re(#"\b(\d[\d,]*|\d[\d,]*\s(?:thousand|million|billion|trillion)|a half|quarters?|thirds?)\s?(km/h|°[CF]|"#
                  + plain.joined(separator: "|") + #")(?![\w/])"#, .ignoreCase)
    }()
    // symbols between words
    static let rxAmpersand = re(#"(?<=\w)\s*&\s*(?=\w)"#)
    static let rxAt = re(#"(?<![\w.])@(?=\w)"#)
    static let rxHashtag = re(#"(?<![\w&])#(?=[A-Za-z])"#)
    // identifiers: snake_case and camelCase are read as separate words
    static let rxSnake = re(#"(?<=[A-Za-z])_(?=[A-Za-z])"#)
    static let rxCamel = re(#"\b([a-z]+)((?:[A-Z][a-z]+){1,})\b"#)
    static let rxCapital = re("([A-Z])")

    /// `prepare`, as the driver calls it (`_en`): the text unchanged where the Python raises.
    /// `dayFirst`: 04/12/2026 is 4 December (Britain, the Arab world); false for the American
    /// month first. `homographs`: the reading of words spelled alike is written (en_homographs),
    /// only for a language whose lexicon has the keys (American English).
    public static func prepare(_ text: String, dayFirst: Bool = true, homographs: EnHomographs? = nil) -> String {
        (try? prepareChecked(text, dayFirst: dayFirst, homographs: homographs)) ?? text
    }

    /// `prepare`: throws where the Python raises.
    static func prepareChecked(_ text: String, dayFirst: Bool = true, homographs: EnHomographs? = nil) throws -> String {
        var failure: Error?
        /// A replacement that may raise: the first failure is kept, and the whole call fails.
        func guarded(_ fn: @escaping (PyMatch) throws -> String) -> (PyMatch) -> String {
            { m in
                if failure != nil { return m.value }
                do { return try fn(m) } catch { failure = error; return m.value }
            }
        }
        func check() throws { if let failure { throw failure } }

        var t = text
        // web and e-mail addresses, Windows paths, file names
        t = rxURL.sub(t) { sayAddress($0.value) }
        t = rxEmail.sub(t) { sayAddress($0.value) }
        t = rxDomain.sub(t) { sayAddress($0.value) }
        t = rxWindowsPath.sub(t) { m in
            m.group(1)!.pyUpper + " colon backslash " + m.group(2)!.pySplit("\\").filter { !$0.isEmpty }.joined(separator: " backslash ")
        }
        t = rxFileName.sub(t) { m in m.group(1)! + " dot " + ext(m.group(2)!) }
        // keyboard shortcuts: Ctrl+Alt+Del, Alt+F4, NVDA+Shift+B
        t = rxKeys.sub(t, guarded { m in
            let parts = rxPlusSplit.split(m.value)
            guard parts.contains(where: { keys[$0.pyLower] != nil }) else { return m.value }
            return try parts.map { p in
                if let k = keys[p.pyLower] { return k }
                var err: Error?
                let out = rxFunctionKey.sub(p) { f in
                    do { return try "F " + words(digits: f.group(1)!) } catch { err = error; return f.value }
                }
                if let err { throw err }
                return out
            }.joined(separator: " ")
        })
        try check()
        t = rxCtrl.sub("Control", t)
        if t.unicodeScalars.contains(where: { $0.pyIsDecimal || vulgar[String($0)] != nil }) {
            t = amounts(maths(t), guarding: guarded)
            try check()
        }
        // abbreviations
        for (rx, rep) in abbreviations { t = rx.sub(rep, t) }
        // money: $12.50, £5, €1,000, 12.50 €
        t = rxMoneyBefore.sub(t, guarded { m in try money(m.group(1)!, m.group(2)!, m.group(3)) })
        try check()
        t = rxMoneyAfter.sub(t, guarded { m in try money(m.group(3)!, m.group(1)!, m.group(2)) })
        try check()
        t = rxPer.sub(t) { $0.group(1)! + " per " + per[$0.group(2)!]! }
        // dates: 2026-12-04, 04/12/2026, 12/04/2026 (American)
        func date(_ d: Int, _ mo: Int, _ y: String) throws -> String? {
            if !((1...12).contains(mo) && (1...31).contains(d)) { return nil }
            if d > ArabicTextNormalizer.daysInMonth(pyInt(y), mo) { return nil }  // 2.2: 31/02 and 29/02/2025 are not dates
            return try !dayFirst ? months[mo - 1] + " " + ordinal(d) + ", " + year(pyInt(y))
                                 : "the " + ordinal(d) + " of " + months[mo - 1] + " " + year(pyInt(y))
        }
        t = rxIsoDate.sub(t, guarded { m in
            try date(pyInt(m.group(4)!), pyInt(m.group(3)!), m.group(1)!) ?? m.value
        })
        try check()
        let slash = guarded { m in
            let a = pyInt(m.group(1)!), b = pyInt(m.group(2)!)
            var y = m.group(3)!
            if y.pyLen == 2 { y = pyInt(y) < 50 ? "20" + y : "19" + y }
            let (d, mo) = (dayFirst && b > 12 && 12 >= a) || (!dayFirst && a <= 12) ? (b, a) : (a, b)
            return try date(d, mo, y) ?? m.value
        }
        t = rxSlashDate.sub(t, slash)
        t = rxDashedDate.sub(t, slash)
        try check()
        // 2.22: ordinals (1st, 22nd, 103rd) when the ending fits the number; a bilingual voice said "one st"
        t = rxOrdinal.sub(t, guarded { m in
            let number = try pyIntString(m.group(1)!.pyReplace(",", ""))
            guard number.pyLen <= 15 else { return m.value }
            let n = pyInt(number), suffix = m.group(2)!.pyLower
            let want = (10...20).contains(n % 100) ? "th" : ([1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th")
            return try suffix == want ? ordinal(n) : m.value
        })
        try check()
        // 2.22: clock times (10:45, 3:05 pm, 9:00 a.m.); a bilingual voice read them in pieces
        t = rxClock.sub(t, guarded { m in
            let h = pyInt(m.group(1)!), mi = pyInt(m.group(2)!), ap = m.group(3)
            let said: String
            if mi == 0 {
                said = try words(h) + (ap == nil && h <= 12 ? " o'clock" : ap == nil ? " hundred" : "")
            } else {
                said = try words(h) + " " + (mi < 10 ? "oh " + ones[mi] : words(mi))
            }
            // 2.23: the dot of AM. / p.m. that ends the sentence stays a full stop, or the sentence ran into the next
            let end = ap != nil && m.value.pyEndsWith(".") && rxClockSentenceEnd.match(m.after) != nil ? "." : ""
            return said + (ap.map { " " + $0.py(nil, 1).pyUpper + " M" } ?? "") + end
        })
        try check()
        t = rxHourAmPm.sub(t, guarded { m in
            let dot = m.group(4) == "." && (m.group(3) != "." || rxHourEnd.match(m.after) != nil)
            return try words(pyInt(m.group(1)!)) + " " + m.group(2)!.pyUpper + " M" + (dot ? "." : "")
        })
        try check()
        // 2.22: short weekday and month names in dates (Mon, 5 Jan; Fri. Dec 18; Mon-Fri): the dictionary said "mohn"
        // and "deck"
        t = rxMonthBeforeNumber.sub(t) { m in shortMonths[m.group(1)!]! }
        t = rxMonthCase.sub(t) { m in shortMonths[m.value.pyStrip(".").capitalized] ?? m.value }
        t = rxMonthAfterNumber.sub(t) { m in m.group(1)! + shortMonths[m.group(2)!]! }
        t = rxDayInDate.sub(t) { m in shortDays[m.group(1)!]! }
        t = rxDayRange.sub(t) { m in
            let between = m.group(2)!
            return shortDays[m.group(1)!]! + (["-", "\u{2013}"].contains(between.pyStrip) ? " to " : between) + shortDays[m.group(3)!]!
        }
        t = rxDayAlone.sub(t) { m in shortDays[m.group(1)!]! }
        for _ in 0..<2 {      // Mon, Wed and Sat in a list of days
            t = rxDayInList.sub(t) { m in m.group(1)! + shortDays[m.group(2)!]! }
        }
        // 3.1: the day is an ordinal, with or without a year.
        t = rxMonthLow.sub(t) { m in m.group(1)?.capitalized ?? (m.group(2)! + m.group(3)!.capitalized) }
        t = rxDayMonth.sub(t, guarded { m in
            let day = m.group(2)!
            if day.pyIsDigit && !(1...31).contains(pyInt(day)) { return m.value }
            let spoken = day.pyIsDigit ? try ordinal(pyInt(day)) : day
            return (m.group(1) ?? "the ") + spoken + " of " + m.group(3)!
        })
        t = rxMonthDay.sub(t, guarded { m in
            let d = pyInt(m.group(2)!)
            return try (1...31).contains(d) ? m.group(1)! + " " + ordinal(d) : m.value
        })
        try check()
        // a year after a month (December 2026, December 16, 2026, 16 December 2026) is said as a year
        t = rxYearAfterMonth.sub(t, guarded { m in try m.group(1)! + (m.group(2) ?? "") + " " + year(pyInt(m.group(3)!)) })
        try check()
        // decades and years
        t = rxDecade.sub(t, guarded { m in try decade(pyInt(m.group(1)!)) })
        t = rxShortDecade.sub(t, guarded { m in try decade(pyInt(m.group(1)!)) })
        t = rxYearAfter.sub(t, guarded { m in try m.group(1)! + " " + year(pyInt(m.group(2)!)) })
        t = rxCopyrightYear.sub(t, guarded { m in try year(pyInt(m.value)) })
        t = rxYearEra.sub(t, guarded { m in try year(pyInt(m.group(1)!)) + " " + spell(m.group(2)!) })
        try check()
        // Roman numerals: World War II, Chapter IV, Henry VIII, Louis XIV
        t = rxCounted.sub(t, guarded { m in try m.group(1)! + " " + words(roman(m.group(2)!)) })
        try check()
        t = rxRegnal.sub(t, guarded { m in try m.group(1)! + " the " + ordinal(roman(m.group(2)!)) })
        try check()
        // numbers: percentages, decimals, IP-style dotted numbers
        t = rxPercent.sub(#"\1 percent"#, t)
        t = rxDotted.sub(t) { m in (1...4).compactMap { m.group($0) }.filter { !$0.isEmpty }.joined(separator: " dot ") }
        t = rxDecimal.sub(t) { m in m.group(1)! + " point " + m.group(2)!.unicodeScalars.map { String($0) }.joined(separator: " ") }
        // units after a number
        t = rxUnit.sub(t, guarded { m in
            let n = m.group(1)!
            if m.group(2) == "G" { return m.value } // 5G is a network.
            // a unit matched without regard to case whose lowercase is no key (mſ: ſ matches s) raises KeyError
            guard var u = units[m.group(2)!.pyLower] else { throw Raised() }
            if n.pyReplace(",", "") == "1" && rxPartOfNumber.search(m.before) == nil { u = unitsOne[u] ?? u }
            return n + " " + u
        })
        try check()
        t = rxDegrees.sub(t) { $0.group(1) == "C" ? " degrees Celsius" : " degrees Fahrenheit" }
        // symbols between words
        t = rxAmpersand.sub(" and ", t)
        t = rxAt.sub("at ", t)
        t = rxHashtag.sub("hashtag ", t)
        if let homographs { t = homographs.disambiguate(rxLetterA.sub("ay", t)) }
        // identifiers: snake_case and camelCase are read as separate words
        t = rxSnake.sub(" ", t)
        t = rxCamel.sub(t) { m in
            m.group(1)!.pyLen > 2 ? m.group(1)! + rxCapital.sub(#" \1"#, m.group(2)!) : m.value
        }
        return t
    }
}
