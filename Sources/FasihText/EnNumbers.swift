import Foundation
import FasihTextSupport

/// Additional rules from scripts/en_prep.py (3.1), applied before the dates and abbreviations.
extension EnPrep {
    static let street = [
        "St": "Street", "Ave": "Avenue", "Blvd": "Boulevard", "Rd": "Road", "Dr": "Drive", "Ln": "Lane",
        "Hwy": "Highway", "Pkwy": "Parkway", "Ct": "Court", "Pl": "Place", "Sq": "Square", "Expy": "Expressway",
    ]
    static let scale = [
        "k": "thousand", "m": "million", "mn": "million", "b": "billion", "bn": "billion", "tn": "trillion",
        "t": "trillion",
    ]
    static let per = [
        "mo": "month", "month": "month", "yr": "year", "year": "year", "wk": "week", "week": "week", "d": "day",
        "day": "day", "h": "hour", "hr": "hour", "hour": "hour", "min": "minute", "night": "night",
        "person": "person", "user": "user",
    ]
    static let countries = [
        "US": "U S", "CA": "Canadian", "C": "Canadian", "AU": "Australian", "A": "Australian", "NZ": "New Zealand",
        "HK": "Hong Kong",
    ]
    static let fraction = [
        "2": ("half", "halves"), "3": ("third", "thirds"), "4": ("quarter", "quarters"), "8": ("eighth", "eighths"),
    ]
    static let vulgar = [
        "½": "1/2", "⅓": "1/3", "⅔": "2/3", "¼": "1/4", "¾": "3/4", "⅛": "1/8", "⅜": "3/8", "⅝": "5/8", "⅞": "7/8",
    ]
    static let rxVulgar = re(#"(\d)?\s?([½⅓⅔¼¾⅛⅜⅝⅞])"#)
    static let rxFraction = re(#"(?<![\d/.,-])(?<![Pp]age )(?<![Ss]tep )(?<![Pp]art )(?<![Ss]lide )(?<![Ll]evel )(\d{1,3}[ -])?(\d)/([2348])(?![\d/]|[.,-]\d)(?:th|rd)?\b"#)
    static let rxPhone = re(#"(?<![\w.+/-])(?:\+?1[-. ]?)?(?:\(\d{3}\)[-. ]?\d{3}[-. ]|\d{3}([-. ])\d{3}\1)\d{4}(?:-\d{1,4})?(?![\w/-]|\.\d)"#)
    static let rxLongPhone = re(#"(?<![\w.+])\+\d(?:[ -]?\d){7,14}(?![\w-])"#)
    static let rxGroupedID = re(#"(?<![\w.+/-])\d{3}-\d{2}-\d{4}(?![\w/-])"#)
    static let rxStreet = re(#"\b(\d+[A-Za-z]?\s+(?:[NSEW]\.?\s+)?(?:[A-Z][\w']*\s+|\d+(?:st|nd|rd|th)\s+){1,3})(St|Ave|Blvd|Rd|Dr|Ln|Hwy|Pkwy|Ct|Pl|Sq|Expy)\b(\.?)(?=[\s,;.!?)]|$)"#)
    static let rxCompass = re(#"\b([NSEW])\.?(?=\s)"#)
    static let rxPostCode = re(#"(,\s*[A-Z]{2}\s+)(\d{5})(?:-(\d{4}))?\b"#)
    static let rxYearRange = re(#"\b(1[1-9]\d\d|20\d\d)\s?[-–]\s?(1[1-9]\d\d|20\d\d|\d\d)\b(?![-–/.:]?\d|\s?=)"#)
    static let rxDecadeRange = re(#"(\d{2}s)\s?[-–]\s?(?=(?:\d\d)?\d0s\b)"#)
    static let rxCurrencyRange = re(#"([$£€¥₩₹₺]\s?\d[\d,.]*[kKmMbB]?)\s?[-–]\s?(?=[$£€¥₩₹₺]\s?\d)"#)
    static let rxAmountRange = re(#"([$£€¥₩₹₺])\s?(\d[\d,.]*)\s?[-–]\s?(\d[\d,.]*\d|\d)(?![\w-])"#)
    static let rxClockRange = re(#"(\d\s?[AaPp]\.?[Mm]\b\.?|:\d\d)\s?[-–]\s?(?=\d{1,2}(?::\d\d|\s?[AaPp]\.?[Mm]\b))"#)
    static let rxRange = re(#"(\d%?)\s?–\s?(?=\d)"#)
    static let rxSpan = re(#"(?<![\w.,:/+=–-])(\d{1,2}(?:\.\d+)?|\d{3}(?=-\d+(?:%|\s?(?:mm|cm|km|kg|mg|g|ml|ms|hz|px|w|v)\b)))-(\d{1,3}(?:\.\d+)?)(?=%|\s+[A-Za-z]|\s?(?:"#
                           + unitNames.joined(separator: "|") + #")(?!\w))(?!\s?[-=/+])"#, .ignoreCase)
    static let rxPageRange = re(#"\b([Pp]ages?|pp\.|[Cc]hapters?|[Vv]erses?|[Ll]ines?|[Ii]tems?|[Rr]ows?|[Ss]teps?|[Ss]ections?|[Aa]ges?|[Aa]ged)(\s+)(\d{1,4})-(\d{1,4})(?![\w-])"#)
    static let rxTimes = re(#"(?<=\d)\s*[×x]\s*(?=\d[\d.,]*\s*=)|(?<=\d)\s+×\s+(?=\d)"#)
    static let rxBy = re(#"(?<=\d)\s?[×x]\s?(?=\d)"#)
    static let rxDivide = re(#"(?<=\d)\s*÷\s*(?=\d)"#)
    static let rxPlus = re(#"(?<=\d)\s*\+\s*(?=\d)|(?<=\b[a-z])\s+\+\s*(?=\d)"#)
    static let rxMinus = re(#"(?<=\d)\s*[-−]\s*(?=\d[\d.,]*\s*=)|(?<=\d)\s+[-−]\s+(?=\d)|(?<=\d)−(?=\d)"#)
    static let rxEquals = re(#"(?<=\d)\s*=\s*(?=[-−]?\d)|(?<=\b[a-z])\s*=\s*(?=[a-z]?\b)(?=\w)|(?<=\d)\s+=\s+(?=[a-z]\b)"#)
    static let rxPoint = re(#"(?<![\w.\\/$£€¥₩₹₺])\.(\d+)\b(?!\.\d)"#)
    static let rxHeight = re(#"\b(\d)['′]\s?(\d{1,2})(?:\"|″|'')"#)
    static let rxBig = re(#"(?:\b(US|CA|C|AU|A|NZ|HK)\s?(?=\$))?([$£€¥₩₹₺])\s?(\d[\d,]*(?:\.\d+)?)\s?(thousand|million|billion|trillion|bn|mn|tn|[kKmMbBT])\b(?!\.\w)"#)
    static let rxScale = re(#"\b(\d[\d,]*(?:\.\d+)?)\s?(million|billion|trillion|bn|[kKM])\s?([$£€¥₩₹₺])"#)
    static let rxDollars = re(#"\b(US|CA|C|AU|A|NZ|HK)\$\s?(\d[\d,]*)(?:\.(\d+))?\b"#)
    static let rxSubunit = re(#"([$£€¥₩₹₺])\.(\d+)\b"#)
    static let rxViews = re(#"\b(\d[\d,]*(?:\.\d+)?)([KMB])(?=\+?\s+[a-z]+s\b)"#)
    static let rxDomain = re(#"(?<![\w@./\\-])(?:[A-Za-z0-9-]+\.)+(?:com|org|net|edu|gov|io|co|uk|info|tv|app|dev|ai|eu|biz|lb|fr|de|es|ca|au|nz|ie|sa|ae|eg)(?:/[^\s<>\"]*[^\s<>\".,;:!?)]|/)?(?![\w-]|\.\w)"#)
    static let rxPer = re(#"\b(dollars?|pounds?|euros?|cents?|pence|yen|won|rupees?|lira)\s?/\s?(person|month|night|year|week|hour|user|day|min|mo|yr|wk|hr|d|h)\b"#)
    static let rxDashedDate = re(#"(?<![\w-])(\d{1,2})-(\d{1,2})-(\d{4})(?![\w-])"#)
    static let rxHourAmPm = re(#"(?<![\d:.,])(\d{1,2})\s?([AaPp])(\.?)[Mm]\b(\.?)"#)
    static let rxMonthCase = re(#"\b(jan|feb|apr|jun|jul|aug|sept?|oct|nov|dec)\.?(?=\s+\d)|(?<=\d )(jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec)\.?(?=\s+\d{4}\b)"#, .ignoreCase)
    static let rxMonthLow = re(#"\b(January|February|April|June|July|August|September|October|November|December)\b(?=\s+\d)|(?<=\d)(\s+)("# + months.joined(separator: "|") + #")\b(?=,?\s+\d{4}\b|\W*$)"#, .ignoreCase)
    static let rxDayMonth: PyRegex = {
        let days = (1...31).reversed().compactMap { try? ordinal($0) }.joined(separator: "|")
        return re(#"\b(the\s+)?(?<![\d:.,/-])(\d{1,2}|"# + days + #")\s+("# + months.joined(separator: "|") + #")\b"#)
    }()
    static let rxMonthDay = re(#"\b("# + months.joined(separator: "|") + #")\s+(\d{1,2})\b(?![:.,/-]?\d|\s*(?:%|percent))"#)
    static let rxCopyrightYear = re(#"(?<=\()(1[1-9]\d\d|20\d\d)(?=\))|(?<=© )(1[1-9]\d\d|20\d\d)\b"#)
    static let rxDegrees = re(#"(?<=\d) degrees ([CF])\b"#)
    static let rxLetterA = re(#"(?<![\w'])(?<!^)A(?= [B-Z]\b(?!'))|(?<=\b[A-Z] )A\b(?!')|(?<=[a-z\d] )A(?=\s*(?:$|[,;:!?)/]|\.(?!\w))|\s+[a-z\d])"#)
    static let rxDigits = re(#"\d+"#)
    static let rxStreetEnd = re(#"\s*(?:$|[A-Z])"#)
    static let rxHourEnd = re(#"\s*(?:$|[A-Z\"'(])"#)
    static let rxHex = re(#"\b0x"#)
    static let rxPartOfNumber = re(#"(?:point(?: \d)*|and) $"#)

    /// _said_digits and _long_phone: a short pause between groups. An international
    /// number given in one block is grouped in threes, with two to four digits at the end.
    static func saidDigits(_ s: String, groupInternational: Bool = false) -> String {
        var groups = rxDigits.findall(s)
        if groupInternational, groups.count == 1 {
            let digits = groups[0].scalars
            groups = stride(from: 0, to: digits.count, by: 3).map { String(scalars: digits[$0..<min($0 + 3, digits.count)]) }
            if groups.count > 1 && groups.last?.pyLen == 1 {
                let last = groups.removeLast()
                groups[groups.count - 1] += last
            }
        }
        return groups.map { $0.unicodeScalars.map { ones[Int($0.properties.numericValue ?? 0)] }.joined(separator: " ") }.joined(separator: ", ")
    }

    /// _fractions: only read reduced proper fractions. Keep page and step numbers intact.
    static func fractions(_ text: String) -> String {
        let t = rxVulgar.sub(text) { m in
            let prefix = m.group(1).map { $0 + " " } ?? (m.value.unicodeScalars.first!.pyIsSpace ? " " : "")
            return prefix + vulgar[m.group(2)!]!
        }
        return rxFraction.sub(t) { m in
            let n = pyInt(m.group(2)!), d = m.group(3)!
            guard n > 0, n < pyInt(d), d == "3" || !n.isMultiple(of: 2) else { return m.value }
            let names = fraction[d]!
            let unit = n == 1 ? names.0 : names.1
            if let whole = m.group(1) { return whole.pyStrip + " and " + (n == 1 ? "a" : ones[n]) + " " + unit }
            return ones[n] + " " + unit
        }
    }

    /// _maths: telephone numbers, ranges and units must be recognized before sums.
    static func maths(_ text: String) -> String {
        func phone(_ m: PyMatch) -> String { (m.value.hasPrefix("+") ? "plus " : "") + saidDigits(m.value) }
        var t = rxPhone.sub(text, phone)
        t = rxLongPhone.sub(t) { "plus " + saidDigits($0.value, groupInternational: true) }
        t = rxGroupedID.sub(t, phone)
        t = rxStreet.sub(t) { m in
            let prefix = rxCompass.sub(m.group(1)!) { ["N": "North", "S": "South", "E": "East", "W": "West"][$0.group(1)!]! }
            return prefix + street[m.group(2)!]! + (m.group(3) == "." && rxStreetEnd.match(m.after) != nil ? "." : "")
        }
        t = rxPostCode.sub(t) { $0.group(1)! + saidDigits($0.group(2)! + " " + ($0.group(3) ?? "")) }
        t = rxYearRange.sub(t) { m in
            let a = pyInt(m.group(1)!), b = pyInt(m.group(2)!), short = m.group(2)!.pyLen == 2
            guard short ? (a % 100 < b && b > 12) : a <= b else { return m.value }
            return (try? year(a) + " to " + (short ? words(b) : year(b))) ?? m.value
        }
        t = rxDecadeRange.sub(#"\1 to "#, t)
        t = rxCurrencyRange.sub(#"\1 to "#, t)
        t = rxAmountRange.sub(#"\2 to \1\3"#, t)
        t = rxClockRange.sub(#"\1 to "#, t)
        t = rxRange.sub(#"\1 to "#, t)
        t = rxSpan.sub(t) { m in
            let a = m.group(1)!, b = m.group(2)!
            if (a.hasPrefix("0") && !a.contains(".")) || (Double(a) ?? 0) >= (Double(b) ?? 0)
                || b == "800" || b == "888" || (b == "11" && (a == "9" || a == "7")) { return m.value }
            return a + " to " + b
        }
        t = rxPageRange.sub(t) { m in
            let a = m.group(3)!, b = m.group(4)!
            return m.group(1)! + m.group(2)! + a + (pyInt(a) < pyInt(b) ? " to " : "-") + b
        }
        t = fractions(t)
        t = rxTimes.sub(" times ", t)
        if rxHex.search(t) == nil { t = rxBy.sub(" by ", t) }
        t = rxDivide.sub(" divided by ", t)
        t = rxPlus.sub(" plus ", t)
        t = rxMinus.sub(" minus ", t)
        t = rxEquals.sub(" equals ", t)
        t = rxPoint.sub(t) { "point " + saidDigits($0.group(1)!) }
        return rxHeight.sub(t) { m in
            let feet = m.group(1)!, inches = m.group(2)!
            return feet + (feet == "1" ? " foot " : " feet ") + inches + (inches == "1" ? " inch" : " inches")
        }
    }

    /// _amounts: preserve scales on amounts before splitting the currency and fractional unit.
    static func amounts(_ text: String, guarding guarded: (@escaping (PyMatch) throws -> String) -> (PyMatch) -> String) -> String {
        var t = rxBig.sub(text) { m in
            let many = currencies[m.group(2)!]!.1
            let country = countries[m.group(1) ?? ""].map { $0 + " " } ?? ""
            let suffix = m.group(4)!.pyLower
            return m.group(3)! + " " + (scale[suffix] ?? suffix) + " " + country + many
        }
        t = rxScale.sub(t) { m in
            let suffix = m.group(2)!
            return m.group(1)! + " " + (scale[suffix.pyLower] ?? suffix) + " " + currencies[m.group(3)!]!.1
        }
        t = rxDollars.sub(t, guarded { m in
            let said = try money("$", m.group(2)!, m.group(3))
            return said.pyReplace("dollar", countries[m.group(1)!]! + " dollar", 1)
        })
        t = rxSubunit.sub(#"\g<1>0.\2"#, t)
        return rxViews.sub(t) { m in
            let amount = m.group(1)!, suffix = m.group(2)!
            if (amount == "4" || amount == "8") && suffix == "K" { return m.value }
            return amount + " " + scale[suffix.pyLower]!
        }
    }
}
