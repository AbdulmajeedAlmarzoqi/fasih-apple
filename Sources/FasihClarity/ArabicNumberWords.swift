import Foundation
import FasihTextSupport

// Arabic cardinals and ordinals of ar_textnorm.py ("written for Fasih: gender agreement,
// case, joined waw"), and the noun-gender and case guesses that choose between them.

extension ArabicTextNormalizer {
    // MARK: - tables

    static let unitsM = ["صفر", "واحد", "اثنان", "ثلاثة", "أربعة", "خمسة", "ستة", "سبعة", "ثمانية", "تسعة", "عشرة"]
    static let unitsF = ["صفر", "واحدة", "اثنتان", "ثلاث", "أربع", "خمس", "ست", "سبع", "ثماني", "تسع", "عشر"]
    static let tens: [Int: String] = [2: "عشرون", 3: "ثلاثون", 4: "أربعون", 5: "خمسون", 6: "ستون", 7: "سبعون", 8: "ثمانون", 9: "تسعون"]
    /// `_TENS.values()`
    static let tensWords: Set<String> = Set(tens.values)
    static let hundreds: [Int: String] = [1: "مئة", 2: "مئتان", 3: "ثلاثمئة", 4: "أربعمئة", 5: "خمسمئة", 6: "ستمئة", 7: "سبعمئة", 8: "ثمانمئة", 9: "تسعمئة"]

    struct ScaleWords {
        let one: String, two: String, few: String, acc: String
    }

    /// singular, dual, plural (3-10), accusative singular (11-99)
    static let scales: [(size: Int, words: ScaleWords)] = [
        (1_000_000_000_000, ScaleWords(one: "تريليون", two: "تريليونان", few: "تريليونات", acc: "تريليونا")),
        (1_000_000_000, ScaleWords(one: "مليار", two: "ملياران", few: "مليارات", acc: "مليارا")),
        (1_000_000, ScaleWords(one: "مليون", two: "مليونان", few: "ملايين", acc: "مليونا")),
        (1_000, ScaleWords(one: "ألف", two: "ألفان", few: "آلاف", acc: "ألفا")),
    ]

    // MARK: - cardinals

    /// `_below100(n, fem)`
    static func below100(_ n: Int, _ fem: Bool) -> String {
        if n <= 10 {
            return (fem ? unitsF : unitsM)[n]
        }
        if n < 20 {
            let u = n - 10
            if u == 1 {
                return fem ? "إحدى عشرة" : "أحد عشر"
            }
            if u == 2 {
                return fem ? "اثنتا عشرة" : "اثنا عشر"
            }
            return fem ? (unitsF[u] + " عشرة") : (unitsM[u] + " عشر")
        }
        let (t, u) = n.quotientAndRemainder(dividingBy: 10)
        if u == 0 {
            return tens[t]!
        }
        let unit = u == 1 ? (fem ? "إحدى" : "واحد") : (fem ? unitsF : unitsM)[u]
        return unit + " و" + tens[t]!
    }

    /// `_below1000(n, fem)`; nil where the Python raises KeyError (`_HUND[h]` for h > 9,
    /// which happens for 1000 trillions and more).
    static func below1000(_ n: Int, _ fem: Bool) -> String? {
        let (h, r) = n.quotientAndRemainder(dividingBy: 100)
        var parts: [String] = []
        if h != 0 {
            guard let w = hundreds[h] else { return nil }
            parts.append(w)
        }
        if r != 0 || h == 0 {
            parts.append(below100(r, fem))
        }
        return parts.joined(separator: " و")
    }

    /// `_ar_cardinal(n, fem, gen)`: MSA cardinal. fem: the counted noun is feminine (affects
    /// the last group only). gen: genitive/accusative forms (عشرين، اثنين، ألفين).
    /// nil where the Python raises (numbers of 10^15 and more).
    static func arCardinal(_ number: Int, fem: Bool = false, gen: Bool = false) -> String? {
        if number == 0 {
            return "صفر"
        }
        guard number != Int.min else { return nil }
        let neg = number < 0
        var n = abs(number)
        var parts: [String] = []
        for (size, w) in scales {
            let m = n / size
            n = n % size
            if m == 0 {
                continue
            }
            if m == 1 {
                parts.append(w.one)
            } else if m == 2 {
                parts.append(w.two)
            } else {
                let r = m % 100
                let word = (3 <= r && r <= 10) ? w.few : (r >= 11 ? w.acc : w.one)
                guard let b = below1000(m, false) else { return nil }
                parts.append(b + " " + word)
            }
        }
        if n != 0 {
            guard let b = below1000(n, fem) else { return nil }
            parts.append(b)
        }
        var out = parts.joined(separator: " و")
        if gen {
            out = genitive(out)
        }
        return neg ? ("سالب " + out) : out
    }

    static let genitiveForms: [String: String] = [
        "اثنان": "اثنين", "اثنتان": "اثنتين", "اثنا": "اثني", "اثنتا": "اثنتي",
        "مئتان": "مئتين", "ألفان": "ألفين", "مليونان": "مليونين",
        "ملياران": "مليارين", "تريليونان": "تريليونين",
    ]

    /// `_genitive(s)`
    static func genitive(_ s: String) -> String {
        let w = s.pySplit(" ")
        var out: [String] = []
        out.reserveCapacity(w.count)
        for x in w {
            let startsWithWaw = x.pyStartsWith("و")
            let rest = startsWithWaw ? x.py(1) : ""
            let pre = (startsWithWaw && genitiveForms[rest] != nil) || (startsWithWaw && tensWords.contains(rest)) ? "و" : ""
            var core = pre.isEmpty ? x : rest
            if let g = genitiveForms[core] {
                core = g
            } else if tensWords.contains(core) {
                core = core.py(nil, -2) + "ين"
            }
            out.append(pre + core)
        }
        return out.joined(separator: " ")
    }

    /// `_cardinal(n, fem, gen)` for an int argument: `str(n)` when the Python fails.
    static func cardinal(_ n: Int, fem: Bool = false, gen: Bool = false) -> String {
        arCardinal(n, fem: fem, gen: gen) ?? String(n)
    }

    /// `_cardinal(n, fem, gen)` for a string argument (`int(n)` first; the string itself
    /// when that or the cardinal fails).
    static func cardinal(_ s: String, fem: Bool = false, gen: Bool = false) -> String {
        guard let n = pyInt(s), let w = arCardinal(n, fem: fem, gen: gen) else { return s }
        return w
    }

    // MARK: - noun gender and case

    /// Plurals in -ات whose singular is masculine (ثلاثة ملفات), and broken
    /// plurals whose singular is feminine (ثلاث دقائق).
    static let mascAt: Set<String> = Set("""
        ملفات حسابات مطارات فيديوهات مستشفيات حيوانات مشروعات منتجات مسلسلات
        مليارات مستويات سجلات مجلدات مؤتمرات مكونات محركات متغيرات مخططات قطارات جنيهات دولارات
        كيلومترات سنتيمترات مترات بايتات ميغابايتات جيجابايتات ميجابايتات تيرابايتات مقررات
        مهرجانات معسكرات مختبرات مسدسات موتورات تلفزيونات تليفونات باصات أوتوبيسات بنطلونات
        إعلانات حمامات نباتات ملحقات مرفقات مقترحات مواعيد
        """.pySplit)
    static let femBroken: Set<String> = Set("""
        دقائق رسائل مدن دول نساء ليال ليالي جوائز وسائل قصص صور غرف نقاط
        قطع مدارس قرى سور أعين أيد أرجل حروب شمس أنفس نفوس أرض أراض أراضي طرق مرات سنين
        سيوف حقائب جزر ذخائر ركائز فرائض شرائح خرائط حدائق كنائس مساجد بطاقات نجوم
        """.pySplit)

    /// `_noun_gender(word, n)`: guess whether the noun counted by n is feminine.
    ///
    /// It runs for every counted number, on one word, so its three small patterns are
    /// done by hand: `re.sub("[ً-ْـ]", "", word)` drops U+064B..U+0652 and the tatweel,
    /// `re.sub("^(?:ال)", "", w)` drops one leading ال, and `re.match("^(?:است|ا.ت)", w)`
    /// tests the start of the word (`.` is any character but a newline).
    static func nounGender(_ word: String, _ n: Int) -> Bool {
        var sc = Array(word.unicodeScalars.filter { !((0x064B...0x0652).contains($0.value) || $0.value == 0x0640) })
        if sc.count >= 2 && sc[0] == "\u{0627}" && sc[1] == "\u{0644}" {
            sc.removeFirst(2)
        }
        let w = String(scalars: sc)
        if w.isEmpty {
            return false
        }
        if mascAt.contains(w) {
            return false
        }
        if femBroken.contains(w) {
            return true
        }
        if w.pyEndsWith("ات") && w.pyLen > 3 {
            // تفعيلات / افتعالات / استفعالات are verbal nouns, masculine
            let verbalNoun = w.pyStartsWith("است") || (sc.count >= 3 && sc[0] == "\u{0627}" && sc[1] != "\n" && sc[2] == "\u{062A}")
            if (w.pyStartsWith("ت") && w.pyLen >= 7) || verbalNoun {
                return false
            }
            return true
        }
        let r = pyMod(n, 100)
        if w.pyEndsWith("ة") {
            // 3-10 take a plural; a plural in ة (طلبة، أساتذة) is masculine
            return !(3 <= r && r <= 10)
        }
        return false
    }

    /// `_SINGULAR`: what a count of one or two is said with: the singular of plurals screens
    /// write after 1 and 2.
    static let singular: [String: String] = [
        "رسائل": "رسالة", "دقائق": "دقيقة", "ساعات": "ساعة", "أيام": "يوم", "ايام": "يوم", "أسابيع": "أسبوع",
        "أشهر": "شهر", "شهور": "شهر", "سنوات": "سنة", "سنين": "سنة", "مكالمات": "مكالمة", "ملفات": "ملف",
        "صور": "صورة", "مرات": "مرة", "نقاط": "نقطة", "ثوان": "ثانية", "ثواني": "ثانية", "تعليقات": "تعليق",
        "إشعارات": "إشعار", "طلبات": "طلب", "مشاركات": "مشاركة", "أشخاص": "شخص", "أعضاء": "عضو",
        "متابعين": "متابع", "مقاطع": "مقطع", "تحديثات": "تحديث", "رسالات": "رسالة", "صفحات": "صفحة",
        "كلمات": "كلمة", "أحرف": "حرف", "حروف": "حرف", "عناصر": "عنصر", "مجلدات": "مجلد", "تطبيقات": "تطبيق",
        "جهات": "جهة", "محادثات": "محادثة", "مجموعات": "مجموعة", "قنوات": "قناة", "فيديوهات": "فيديو",
        "دقيقتان": "دقيقة", "ساعتان": "ساعة", "يومان": "يوم", "أجهزة": "جهاز", "طلاب": "طالب", "نجوم": "نجمة",
    ]
    /// `_FEM_SING`: feminine singulars without ة.
    static let femSing: Set<String> = Set("شمس أرض نفس عين يد رجل حرب دار ريح نار".pySplit)
    /// The values of `_SINGULAR`, as `_is_dual` looks them up (`stem in _SINGULAR.values()`).
    static let singularValues: Set<String> = Set(singular.values)
    /// `_NOT_DUAL` (2.1.1): words ending in ان or ين that are not a dual.
    static let notDual: Set<String> = Set("""
        بستان فستان كتان سلطان شيطان بركان عنوان إنسان ديوان ميدان لسان
        مكان زمان بيان سكان أمان إيمان ميزان حيوان عدوان طوفان إحسان برهان
        فنان عثمان سليمان رمضان شعبان لبنان عمان بنيان دين طين تين سنين
        مسكين ياسمين بساتين سكين تنين قانون يقين حين عجين تخمين جنين سجين
        """.pySplit)
    /// `_MASC_COUNTED` (2.1.1): masculine singulars counted on screens, whose dual is the singular and ان/ين.
    static let mascCounted: Set<String> = Set("""
        كتاب ملف يوم شهر عام أسبوع تعليق إشعار طلب منشور مقطع فيديو
        رابط تحديث خطأ تطبيق جهاز حساب مستخدم عضو شخص صديق مجلد برنامج
        سطر حرف رقم اتصال موعد درس سؤال جواب رد متابع مشترك ألبوم مرفق
        """.pySplit)

    /// `_is_dual(w)` (2.1.1): a noun already in the dual, as WhatsApp writes a count of two
    /// (2 رسالتان، 2 ساعتين، 2 كتابان).
    static func isDual(_ w: String) -> Bool {
        if notDual.contains(w) || w.pyLen < 4 { return false }
        if (w.pyEndsWith("تان") || w.pyEndsWith("تين")) && w.pyLen >= 5 {
            return true  // رسالتان، ساعتين، دقيقتان
        }
        if w.pyEndsWith("انان") || w.pyEndsWith("ينين") || w.pyEndsWith("انين") || w.pyEndsWith("ينان") {
            return true  // already doubled once: never again
        }
        if w.pyEndsWith("ان") || w.pyEndsWith("ين") {
            // كتابان، يومين: a known singular + ان/ين
            let stem = w.py(nil, -2)
            return singularValues.contains(stem) || femSing.contains(stem) || mascCounted.contains(stem)
        }
        return false
    }
    /// `_COUNT_STOP`: words that follow a number without being what it counts (1 من 10, 2 إلى 5, 3 و4)
    static let countStop: Set<String> = Set("""
        ونصف وربع وثلث وثلثان وثلاثة من إلى الى في على عن أو او و ثم مع بين حتى ـ نقطة فاصلة زائد ناقص ضرب على قسمة بالمئة بالمائة
        في المئة ألف آلاف مليون ملايين مليار مليارات صفر
        """.pySplit)

    static let genBefore: Set<String> = Set("""
        في من إلى الى على عن حتى منذ مذ بعد قبل خلال حوالي حوالى نحو لمدة مدة
        عام سنة العام السنة بين أكثر أقل أي كل بحوالي بنحو وفي ومن وإلى وعلى وعن وبعد وقبل وخلال وحوالي
        فمن ففي لكل بكل
        """.pySplit)

    /// `[\u0621-\u064A]`
    @inline(__always)
    static func isArabicLetter(_ c: Unicode.Scalar) -> Bool {
        c.value >= 0x0621 && c.value <= 0x064A
    }

    /// `_gen_at(t, start)`: genitive when the word just before position `start` is a
    /// preposition etc. `prefix` is `t[:start]`.
    ///
    /// The Python searches `([\u0621-\u064A]+)\s*$` in the prefix; the leftmost match is
    /// the whole run of Arabic letters that only whitespace separates from the end, so the
    /// run is found here by scanning back from the end instead of from every position.
    static func genAt(_ prefix: String) -> Bool {
        let sc = prefix.unicodeScalars
        var end = sc.endIndex
        while end > sc.startIndex {
            let p = sc.index(before: end)
            guard sc[p].pyIsSpace else { break }
            end = p
        }
        var start = end
        while start > sc.startIndex {
            let p = sc.index(before: start)
            guard isArabicLetter(sc[p]) else { break }
            start = p
        }
        guard start < end else { return false }
        return genBefore.contains(String(sc[start..<end]))
    }

    // MARK: - ordinals

    static let ordM = ["", "الأول", "الثاني", "الثالث", "الرابع", "الخامس", "السادس", "السابع", "الثامن", "التاسع", "العاشر"]
    static let ordF = ["", "الأولى", "الثانية", "الثالثة", "الرابعة", "الخامسة", "السادسة", "السابعة", "الثامنة", "التاسعة", "العاشرة"]

    /// `_ordinal_def(n, fem)`: الأول ... التاسع والتسعون (definite), otherwise ال + cardinal.
    static func ordinalDef(_ n: Int, fem: Bool = false, gen: Bool = false) -> String {
        let tbl = fem ? ordF : ordM
        if 1 <= n && n <= 10 {
            return tbl[n]
        }
        if n < 20 {
            if n == 11 {
                return fem ? "الحادية عشرة" : "الحادي عشر"
            }
            // Python quirk kept: for n == 0, tbl[n - 10] is tbl[-10], that is tbl[1]
            // ("ال0" reads الأول عشر). Callers never pass a negative n.
            let u = tbl.pyItem(n - 10) ?? ""
            return u + (fem ? " عشرة" : " عشر")
        }
        if n < 100 {
            let (t, u) = n.quotientAndRemainder(dividingBy: 10)
            let tensWord = "ال" + (gen ? tens[t]!.py(nil, -2) + "ين" : tens[t]!)
            if u == 0 {
                return tensWord
            }
            let unit = u == 1 ? (fem ? "الحادية" : "الحادي") : tbl[u]
            return unit + " و" + tensWord
        }
        if n == 100 {
            return "المئة"
        }
        return "ال" + (arCardinal(n) ?? String(n))
    }

    static let feminineOrdinals: [String: String] = [
        "أول": "أولى", "ثاني": "ثانية", "ثالث": "ثالثة",
        "رابع": "رابعة", "خامس": "خامسة", "سادس": "سادسة",
        "سابع": "سابعة", "ثامن": "ثامنة", "تاسع": "تاسعة",
        "عاشر": "عاشرة",
    ]

    /// `_ordinal(n, feminine)`: plain ordinal (num2words gives masculine; light feminine touch).
    static func ordinal(_ n: Int, feminine: Bool = false) -> String {
        guard let w = Num2WordsArabic.toOrdinal(n), !w.isEmpty else { return String(n) }
        if feminine && !w.pyEndsWith("ة") {
            return feminineOrdinals[w] ?? w
        }
        return w
    }

    static let datesUnitsM = ["", "الأول", "الثاني", "الثالث", "الرابع", "الخامس",
                              "السادس", "السابع", "الثامن", "التاسع", "العاشر"]
    static let datesUnitsF = ["", "الأولى", "الثانية", "الثالثة", "الرابعة", "الخامسة",
                              "السادسة", "السابعة", "الثامنة", "التاسعة", "العاشرة"]
    static let datesTens: [Int: String] = [20: "العشرون", 30: "الثلاثون"]

    /// `_ordinal_definite(n, feminine)`: definite ordinal for dates: 25 -> الخامس والعشرون.
    ///
    /// num2words gives the cardinal-style compound for >10 ('واحد وعشرون'); for
    /// dates Arabic uses an ordinal on the units joined to the tens, all made
    /// definite. We build 1..10 from a table and compose the tens.
    static func ordinalDefinite(_ n: Int, feminine: Bool = true) -> String {
        let tbl = feminine ? datesUnitsF : datesUnitsM
        if 1 <= n && n <= 10 {
            return tbl[n]
        }
        if n == 11 || n == 12 {
            if feminine {
                return n == 11 ? "الحادية عشرة" : "الثانية عشرة"
            }
            return n == 11 ? "الحادي عشر" : "الثاني عشر"
        }
        if 13 <= n && n <= 19 {
            let u = tbl[n - 10].pyReplace("ال", "", 1)
            return !feminine ? "ال\(u) عشر" : "ال\(u) عشرة"
        }
        if n == 20 || n == 30 {
            return datesTens[n]!
        }
        if 21 <= n && n <= 39 {
            let u = tbl[n % 10]
            let t10 = datesTens[(n / 10) * 10]!
            return "\(u) و\(t10)"
        }
        // fall back to plain ordinal
        return ordinal(n, feminine: feminine)
    }

    // MARK: - digits

    static let digitNames: [Unicode.Scalar: String] = [
        "0": "صِفْرْ", "1": "وَاحِدْ", "2": "اِثْنَانْ", "3": "ثَلَاثَهْ",
        "4": "أَرْبَعَهْ", "5": "خَمْسَهْ", "6": "سِتَّهْ", "7": "سَبْعَهْ",
        "8": "ثَمَانِيَهْ", "9": "تِسْعَهْ",
    ]

    /// `_spell_digits(digits)`: read a run of digits one by one (phone numbers, codes, IDs).
    static func spellDigits(_ digits: String) -> String {
        digits.unicodeScalars.map { digitNames[$0] ?? String($0) }.joined(separator: " ")
    }
}

/// Python's `a % b` (the result takes the sign of b).
@inline(__always)
func pyMod(_ a: Int, _ b: Int) -> Int {
    let r = a % b
    return (r != 0 && (r < 0) != (b < 0)) ? r + b : r
}
