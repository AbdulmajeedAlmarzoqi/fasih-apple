import XCTest
import FasihKit
@testable import FasihTinyVoca

final class TinyVocaTests: XCTestCase {
    func testCatalog() {
        XCTAssertEqual(TinyModel.all.count, 39)
        XCTAssertEqual(TinyModel.all.flatMap(\.voices).count, 139)
        XCTAssertEqual(Set(TinyModel.all.map(\.code)).count, 20)
        XCTAssertEqual(Set(TinyModel.all.filter(\.bilingual).map(\.key)), ["arcs", "sacs", "sacsn", "levn", "arzn"])
        for m in TinyModel.all {
            XCTAssertEqual(m.source?.scheme, "https")
            XCTAssertEqual(m.sha256.count, 64)
            XCTAssertTrue(m.voices.allSatisfy { $0.cal != nil })
        }
    }

    func testArabicAndDialects() throws {
        func say(_ input: String, _ key: String = "ar21") throws -> String {
            let text = TinyText(try XCTUnwrap(TinyModel.all.first { $0.key == key }), TinyReading())
            return text.arabic(input).compactMap { p -> String? in
                if case .word(let w) = p { return w.map(\.0).joined() }
                return nil
            }.joined(separator: " ")
        }
        let samples = [
            ("كَسَّر", "kassar"), ("مِنۡهُم", "minhum"), ("كِتَابࣰا", "kitaːban"), ("هَٰذَا", "haːðaː"),
            ("ٱلصَّلَوٰةِ", "ʔasˤsˤalaːti"), ("مَآرِب", "maʔaːrib"), ("حَقًّا", "ħaqqan"), ("جَمِيلٌ كِتَابُهُ", "dʒamiːlun kitaːbuhu"),
        ]
        for (input, expected) in samples { XCTAssertEqual(try say(input), expected, input) }
        let given = "جَمِيلٌ كِتَابُهُ قَلْبٌ ٱلْقَاهِرَةُ ثَلَاثَةٌ"
        for (key, expected) in [
            ("arzn", "ɡamiːl kitaːbu ʔalb ilqaːhira talaːta"), ("levn", "ʒamiːl ktaːbo ʔalbi lqaːhira tlaːte"),
            ("sacs", "dʒamiːl kitaːbah ɡalb ilqaːhira θalaːθa"),
        ] {
            XCTAssertEqual(try say(given, key), expected.replacingOccurrences(of: "ktaːb", with: "kitaːb"), key)
            XCTAssertEqual(try say("جميل كتابه قلب القاهرة ثلاثة", key), expected, key)
        }
        for (key, words) in [
            (
                "arzn",
                [
                    "بطاطا": "bɑtɑːtɑ", "مصر": "mɑsr", "صباح": "sɑbɑːħ", "كتاب": "kitaːb", "للتفعيل": "littafʕiːl",
                    "بالمئة": "bilmijja",
                ]
            ),
            (
                "levn",
                [
                    "متصلة": "muttasˤile", "اجتماع": "ʔiʒtimaːʕ", "متصفح": "mutasˤaffiħ", "سعودي": "suʕuːdi",
                    "ربعا": "rubʕ", "خمسه": "xamse",
                    "زعلانة": "zaʕlaːne", "منروح": "mnruːħ", "كتابه": "ktaːbo", "سيارتهم": "sajjaːrithon",
                    "بيتهم": "beːthon", "قلب": "ʔalb", "قانون": "qaːnuːn",
                ]
            ),
            (
                "sacs",
                [
                    "يعرف": "jiʕrif", "شربت": "ʃiribt", "بدري": "badri", "الاحد": "ʔalʔaħad", "جواله": "dʒawwaːlah",
                    "الله": "ʔalˤlˤaːh", "شلونك": "ʃloːnik",
                ]
            ),
        ] {
            for (w, expected) in words { XCTAssertEqual(try say(w, key), expected, w) }
        }
        XCTAssertEqual(
            Arabic.fit("عندي 3 كُتبٍ هنا", "عِنْدِي ثَلَاثَة كُتُب هُنَا", pausal: true, dialect: nil, harakat: .own),
            "عِنْدِي ثَلَاثَة كُتُبٍ هُنَا")
    }

    let phrases = [
        "ar": "مَرْحَبًا بِكُمْ فِي فَصِيح.", "en": "Hello, how are you?", "fr": "Bonjour tout le monde.", "zh": "你好世界",
        "de": "Hallo, guten Tag.", "es": "Buenos días.", "pt": "Bom dia.", "tr": "Merhaba dünya.", "ru": "Доброе утро.",
        "nl": "Goede morgen.", "da": "God morgen.", "ms": "Selamat pagi.", "sw": "Habari za asubuhi.", "lg": "Wasuze otya.",
        "el": "Καλημέρα κόσμε.", "uz": "Salom dunyo.", "fa": "سلام دنیا", "ur": "السلام علیکم", "hi": "सुप्रभात दुनिया",
        "si": "සුබ උදෑසනක්",
    ]
    func testPunctuationAndNumbers() {
        for (input, phrases, marks) in [
            ("Wait...what?!  A.B. 10:30pm?", ["Wait", "what", "A.B", "10:30pm"], [".", "?", ".", "?"]),
            ("A:1,000.50?!  .", ["A:1,000.50"], ["."]),
            ("hello, ?!", ["hello"], ["?"]),
            ("one...2.5", ["one","2.5"], [".",""]),
            ("Hola, ,, adiós!?", ["Hola","adiós"], [",","?"]),
            ("नमस्ते।दुनिया!!", ["नमस्ते","दुनिया"], [".","!"]),
            ("Bonjour\t\nle monde — salut", ["Bonjour le monde","salut"], [",",""]),
        ] {
            let got = TinyText.clauses(input)
            XCTAssertEqual(got.map(\.text), phrases, input)
            XCTAssertEqual(got.map(\.mark), marks, input)
        }
        XCTAssertTrue(TinyText.clauses("  , !!!  ").isEmpty)
    }

    func testNumbersNextToEnglishInMandarin() throws {
        let model = try XCTUnwrap(TinyModel.all.first { $0.code == "zh" })
        let text = TinyText(model, TinyReading())
        let split = TinyText.chineseLatin.split("你好 Windows 11 世界")
        XCTAssertEqual(split, ["你好 ", "Windows", " 11 世界"])
        let phones = text.pieces("你好 Windows 11 世界").flatMap { piece -> [String] in
            if case .symbols(let units) = piece { return units.map(\.0) }
            return []
        }
        XCTAssertTrue(phones.contains { $0.hasPrefix("en/") })
        XCTAssertTrue(phones.contains { $0.hasPrefix("zh/") })
    }

    func testEveryLanguage() throws {
        for model in TinyModel.all {
            let t = TinyText(model, TinyReading())
            let inputs = t.inputs(try XCTUnwrap(phrases[model.code]), ends: true)
            XCTAssertFalse(inputs.isEmpty, model.key)
            for input in inputs {
                XCTAssertEqual(input.ids.count, input.stress.count)
                XCTAssertTrue(input.ids.allSatisfy { $0 >= 0 && $0 < model.symbols.count })
            }
        }
        let long = TinyText(try XCTUnwrap(TinyModel.all.first), TinyReading()).inputs(
            String(repeating: "بَ", count: 700), ends: true)
        XCTAssertGreaterThan(long.count, 2)
        XCTAssertTrue(long.allSatisfy { $0.ids.count <= 512 })
    }

    func testDownloadedModels() throws {
        guard let path = ProcessInfo.processInfo.environment["FASIH_TINY_MODELS"] else {
            throw XCTSkip("Set FASIH_TINY_MODELS")
        }
        for m in TinyModel.all {
            try autoreleasepool {
                let file = URL(fileURLWithPath: path).appendingPathComponent(m.key + ".onnx")
                XCTAssertTrue(try DownloadSafety.matches(file, [.sha256(m.sha256)]), m.key)
                let session = try TinySpeaker(model: m, file: file)
                for v in m.voices {
                    var count = 0, peak = 0
                    try session.speak(
                        try XCTUnwrap(phrases[m.code]), speaker: v, reading: TinyReading(), rate: 50, pitch: 50, volume: 50,
                        rateBoost: false, ends: true, shouldStop: { false }
                    ) { block in
                        count += block.count
                        peak = max(peak, block.reduce(0) { max($0, abs(Int($1))) })
                    }
                    XCTAssertGreaterThan(count, 1200, m.name(v))
                    XCTAssertGreaterThan(peak, 25, m.name(v))
                }
                print("Tiny-voca \(m.key) · \(m.voices.count)")
            }
        }
    }
}
