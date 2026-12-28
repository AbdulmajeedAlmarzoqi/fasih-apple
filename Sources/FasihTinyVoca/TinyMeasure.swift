import FasihPhonon
import Foundation

extension TinySpeaker {
    /// Fasih 3.2, tinyvoca.py:measure. Run only when the app installs a model without
    /// published measurements. Interactive speech reads the saved result.
    public func measure(_ speaker: TinyModel.Voice) throws -> PhononCalibration {
        let language = model.code
        let text = Self.calibrationText[language] ?? Self.calibrationText["en"]!
        let reading = TinyReading()
        return try Self.measured(
            language: language, gender: speaker.gender,
            syllables: {
                Self.syllables(TinyText(self.model, reading).pieces(text))
            }
        ) { request in
            try Task.checkCancellation()
            var pcm = [Int16]()
            try self.speak(
                text, speaker: speaker, reading: reading,
                rate: 50, pitch: 50, volume: 50, rateBoost: false, ends: true,
                calibrationOnly: request, shouldStop: { Task.isCancelled }
            ) { pcm.append(contentsOf: $0) }
            try Task.checkCancellation()
            guard pcm.count >= 12_000 else { throw TinyError.synthesis }
            return PhononMeasure.floats(pcm)
        }
    }

    /// The reference and tone thresholds are Phonon's. Tiny-voca has its own pace
    /// limits and uses syllables per second for a language without a reference voice.
    static func measured(
        language: String, gender: String?, syllables: () -> Int,
        take: (PhononRequest) throws -> [Float]
    ) throws -> PhononCalibration {
        let (reference, _, sameText) = PhononReference.target(for: language)
        let voiceGender = gender.flatMap { ["M": "male", "F": "female"][$0] }
        let tolerance =
            voiceGender == nil || voiceGender == reference.gender
            ? PhononCalibrator.toneTolerance : PhononCalibrator.toneToleranceOther
        var eq = [0.0, 0.0, 0.0]
        func render() throws -> [Float] {
            let samples = try take(PhononRequest(eq: eq.map(Float.init), maxPause: 0.25))
            guard samples.count >= 12_000, samples.contains(where: { $0 != 0 }) else { throw TinyError.synthesis }
            return samples
        }
        var samples = try render()
        for _ in 0..<2 {
            let bands = PhononMeasure.bands(samples)
            var moved = false
            for i in 0..<3 {
                let delta = reference.bands[i] - bands[i]
                let excess = delta > tolerance ? delta - tolerance : delta < -tolerance ? delta + tolerance : 0
                if excess != 0 {
                    eq[i] = max(-PhononCalibrator.toneMaxCut, min(PhononCalibrator.toneMaxBoost, eq[i] + 0.8 * excess))
                    moved = true
                }
            }
            if !moved { break }
            samples = try render()
        }
        let seconds = PhononMeasure.speakingSeconds(samples)
        var pace = 1.0
        if sameText, let duration = reference.speakingSeconds, duration > 0 {
            pace = max(0.6, min(2.0, seconds / duration))
        } else {
            let n = syllables()
            if n >= 10, seconds > 0.5 {
                pace = max(0.6, min(1.8, (Self.syllablesPerSecond[language] ?? 6) * seconds / Double(n)))
            }
        }
        let gain = max(-18, min(18, reference.lufs - PhononMeasure.lufs(samples)))
        func hundredths(_ n: Double) -> Double { (n * 100).rounded(.toNearestOrEven) / 100 }
        return PhononCalibration(
            gainDB: hundredths(gain), pace: (pace * 1000).rounded(.toNearestOrEven) / 1000,
            eq: eq.map(hundredths))
    }

    /// tinyvoca_text.py:syllables. Count vowel-bearing sounds, including a single
    /// diphthong token, Chinese finals with a tone and English phones beside them.
    static func syllables(_ pieces: [Piece]) -> Int {
        let vowels = Set("aeiouyɐəɪɨʉɛæʌɑɔʊɜɚᵻøœɯɤʏɒɘɵɞãẽĩõũ".unicodeScalars)
        var count = 0
        for piece in pieces {
            switch piece {
            case .word(let sounds):
                for (sound, _) in sounds
                where sound.precomposedStringWithCanonicalMapping.unicodeScalars.contains(where: vowels.contains) {
                    count += 1
                }
            case .symbols(let sounds):
                for (symbol, _) in sounds {
                    if symbol.last?.isNumber == true
                        || (symbol.hasPrefix("en/") && symbol.unicodeScalars.dropFirst(3).contains(where: vowels.contains))
                    {
                        count += 1
                    }
                }
            case .mark, .latin: break
            }
        }
        return count
    }

    static let syllablesPerSecond = [
        "es": 6.9, "tr": 6.6, "ms": 6.6, "ru": 6.3, "pt": 6.3, "de": 5.8,
        "nl": 5.8, "da": 5.5, "zh": 5.0, "hi": 5.8, "ur": 5.8,
    ]

    /// The same calibration sentences as Fasih's Tiny-voca catalogue.
    static let calibrationText = PhononReference.calibrationText.merging([
        "de": "Der Junge ging heute Morgen zur Schule und las ein neues Buch über die Geschichte alter Städte.",
        "es": "El niño fue a la escuela esta mañana y leyó un libro nuevo sobre la historia de las ciudades antiguas.",
        "pt": "O menino foi à escola hoje de manhã e leu um livro novo sobre a história das cidades antigas.",
        "tr": "Bugün hava çok güzel ve çocuklar bahçede oynuyor. Akşam eve dönüp yeni bir kitap okuyacaklar.",
        "ru": "Сегодня очень хорошая погода, и дети играют в саду. Вечером они вернутся домой и будут читать книгу.",
        "nl": "Het weer is vandaag erg mooi en de kinderen spelen in de tuin. Vanavond lezen ze samen een nieuw boek.",
        "da": "Vejret er meget smukt i dag, og børnene leger i haven. I aften læser de en ny bog sammen.",
        "sw": "Hali ya hewa ni nzuri sana leo, na watoto wanacheza bustanini. Jioni watasoma kitabu kipya.",
        "lg": "Leero obudde bulungi nnyo, era abaana bazannyira mu nnimiro. Akawungeezi bajja kusoma ekitabo.",
        "ms": "Cuaca hari ini sangat baik dan kanak-kanak bermain di taman. Malam ini mereka akan membaca buku baharu.",
        "si": "අද කාලගුණය ඉතා හොඳයි. ළමයි වත්තේ සෙල්ලම් කරති.",
        "zh": "今天天气很好，孩子们在花园里玩。晚上他们回家一起读一本新书。",
        "el": "Ο καιρός είναι πολύ όμορφος σήμερα και τα παιδιά παίζουν στον κήπο. Το βράδυ θα διαβάσουν ένα βιβλίο.",
        "uz": "Bugun havo juda yaxshi va bolalar bog'da o'ynashmoqda. Kechqurun ular yangi kitob o'qiydilar.",
        "fa": "امروز هوا خیلی خوب است و بچه‌ها در باغ بازی می‌کنند. شب آنها یک کتاب تازه می‌خوانند.",
        "ur": "آج موسم بہت اچھا ہے اور بچے باغ میں کھیل رہے ہیں۔ شام کو وہ ایک نئی کتاب پڑھیں گے۔",
        "hi": "आज मौसम बहुत अच्छा है और बच्चे बगीचे में खेल रहे हैं। शाम को वे एक नई किताब पढ़ेंगे।",
    ]) { _, tiny in tiny }
}
