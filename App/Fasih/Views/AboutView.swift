import FasihNeural
import FasihPhonon
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Who made what, and the licenses.
enum Credits {
    struct Credit: Identifiable {
        let title: String
        let detail: String
        let url: URL?
        var id: String { title }
    }

    static var summary: String {
        String(localized: "Arabic voices for VoiceOver, built on the RHVoice engine: compact voices of statistical speech synthesis (HTS models and the WORLD vocoder), premium voices of real recordings joined unit by unit, and neural diacritization.")
    }

    /// The credit Riad Assoum asked for, in his words: what this app is built on.
    static var basedOn: String {
        String(localized: "Based on Fasih for NVDA by Riad Assoum, github.com/riadassoum/Fasih.")
    }

    /// Who developed this app.
    static var developer: Credit {
        Credit(title: "Abdulmajeed Almarzoqi",
               detail: String(localized: "Developer of Fasih for iPhone, iPad and Mac: the app and its system voices for VoiceOver."),
               url: URL(string: "https://github.com/AbdulmajeedAlmarzoqi"))
    }

    static var all: [Credit] {
        [
            Credit(title: String(localized: "Fasih"),
                   detail: String(localized: "By Riad Assoum: the voices, the premium voices’ unit-selection engine, the Arabic and French languages for RHVoice, the training recipe and the engine improvements. GPL-3.0."),
                   url: URL(string: "https://github.com/riadassoum/Fasih")),
            Credit(title: "Rawi",
                   detail: String(localized: "The Rawi v3 diacritizer by TigreGotico, fine-tuned for Fasih. Apache-2.0."),
                   url: URL(string: "https://huggingface.co/TigreGotico/rawi-v3")),
            Credit(title: String(localized: "Barq"),
                   detail: String(localized: "Barq 3, the tashkeel engine Shamseddin wrote at PlanetBlindTech, tuned for Fasih by Riad Assoum. GPL-3.0."),
                   url: URL(string: "https://github.com/PlanetBlindTech/barq")),
            Credit(title: "PlanetBlindTech",
                   detail: String(localized: "The default pronunciation dictionary, the names of emoji and symbols, text cleanup and the audio filter design (rhvoice-arabic, GPL-3.0), the voices Zayd, Reem, Aisha and Aseel, and the Aseel and Leen datasets they published for BayanTTS."),
                   url: URL(string: "https://github.com/PlanetBlindTech/rhvoice-arabic")),
            Credit(title: "Unicode CLDR",
                   detail: String(localized: "Localized symbol names by Unicode, Inc. Unicode License v3."),
                   url: URL(string: "https://cldr.unicode.org/")),
            Credit(title: "ClaritySynth",
                   detail: String(localized: "By Riad Assoum: reading of Arabic numbers, dates and currencies, and keeping the diacritics you type. With num2words (LGPL-2.1 or later) and hijridate (MIT)."),
                   url: URL(string: "https://github.com/riadassoum/ClaritySynth")),
            Credit(title: String(localized: "Elise"),
                   detail: String(localized: "The French voice, trained on the SIWIS French Speech Synthesis Database by Pierre-Edouard Honnet, Alexandros Lazaridis, Philip N. Garner and Junichi Yamagishi (Idiap Research Institute and the University of Edinburgh). CC BY 4.0."),
                   url: nil),
            Credit(title: "RHVoice",
                   detail: String(localized: "By Olga Yakovleva and contributors, with the English voice Bdl (CMU ARCTIC). LGPL. The WORLD vocoder is by Masanori Morise, and the HTS speech parameter generation by the HTS Working Group. BSD."),
                   url: URL(string: "https://github.com/RHVoice/RHVoice")),
            Credit(title: "Wikipedia Homograph Data",
                   detail: String(localized: "English pronunciation in context, trained on data from Google. Apache-2.0."),
                   url: URL(string: "https://github.com/google-research-datasets/WikipediaHomographData")),
            Credit(title: "Lexique 3",
                   detail: String(localized: "French pronunciations by Boris New and Christophe Pallier. CC BY-SA 4.0."),
                   url: URL(string: "https://www.lexique.org/")),
            Credit(title: String(localized: "Pronunciation Lexicons"),
                   detail: String(localized: "English: the CMU Pronouncing Dictionary (Carnegie Mellon University, BSD), American pronunciations from Wiktionary through WikiPron (CUNY-CL; Wiktionary text CC BY-SA), and eSpeak NG (GPL-3.0 or later). French: ipa-dict (open-dict-data, MIT), corrected and extended from Wiktionary and eSpeak NG."),
                   url: URL(string: "https://github.com/CUNY-CL/wikipron")),
            Credit(title: String(localized: "German, Norwegian, and Turkish"),
                   detail: String(localized: "Fasih’s language packs, made by Riad Assoum for Fasih with PlanetBlindTech. German pronunciations from ipa-dict (MIT) and WikiPron (CC BY-SA 4.0, from Wiktionary). Norwegian pronunciations from NB Uttale, the National Library of Norway’s pronunciation lexicon (Språkbanken, CC0). Turkish rules written for Fasih by Riad Assoum, from the standard descriptions of Turkish phonology."),
                   url: URL(string: "https://github.com/riadassoum/Fasih/tree/main/lang_more")),
            Credit(title: "Opus",
                   detail: String(localized: "The audio codec of the premium voices’ recordings and of Convert to Audio’s Opus files, by the Xiph.Org Foundation and contributors. BSD."),
                   url: URL(string: "https://opus-codec.org")),
            Credit(title: "shine",
                   detail: String(localized: "The MP3 encoder of Convert to Audio, by Gabriel Bouvigne, Pete Everett, Romain Beauxis and contributors. LGPL."),
                   url: URL(string: "https://github.com/toots/shine")),
            Credit(title: "Sonic",
                   detail: String(localized: "Changes the premium voices’ rate and pitch, by Bill Cox. Apache-2.0. Also miniz, by Rich Geldreich. MIT."),
                   url: URL(string: "https://github.com/waywardgeek/sonic")),
            Credit(title: "Boost",
                   detail: String(localized: "String functions of the RHVoice engine, by the Boost contributors. BSL-1.0. Also in the engine: RapidXml, by Marcin Kalicinski (BSL-1.0 or MIT), and UTF8-CPP, by Nemanja Trifunovic (BSL-1.0)."),
                   url: URL(string: "https://www.boost.org")),
            Credit(title: "NumPy and SciPy",
                   detail: String(localized: "Numerical methods of Voice Training on Mac, by the NumPy and SciPy Developers. BSD-3-Clause. Also PCG, by Melissa O’Neill. MIT."),
                   url: URL(string: "https://numpy.org")),
            Credit(title: "scikit-learn",
                   detail: String(localized: "The regression trees of Voice Training on Mac, by the scikit-learn developers. BSD-3-Clause."),
                   url: URL(string: "https://scikit-learn.org")),
            Credit(title: String(localized: "RHVoice Voice Manager"),
                   detail: String(localized: "The voice catalog by Alexander Linkov, used for voices in other languages."),
                   url: nil),
            neural,
            Credit(title: "Tiny-voca",
                   detail: String(localized: "Tiny-voca by Muhammed Nazeem. Dialects by oddadmix, with the Maknuune lexicon by Shahd Dibas and the CAMeL Lab. The Voice Store lists each model’s author and license."),
                   url: URL(string: "https://github.com/n4ze3m/tiny-voca")),
            Credit(title: "ONNX Runtime",
                   detail: String(localized: "Microsoft ONNX Runtime runs Tiny-voca models on this device. MIT."),
                   url: URL(string: "https://github.com/microsoft/onnxruntime")),
            phonon,
            Credit(title: "Kyutai",
                   detail: String(localized: "Pocket TTS and the Mimi codec, on which Gradium’s Phonon builds."),
                   url: URL(string: "https://github.com/kyutai-labs/pocket-tts")),
            Credit(title: "OnjLouis",
                   detail: String(localized: "The Phonon packs for NVDA, from which Fasih’s Phonon models were converted. His Arabic work showed that Phonon reads diacritics."),
                   url: URL(string: "https://github.com/OnjLouis/phononNVDA")),
        ]
    }

    /// Fasih 2.23's Phonon voices: Gradium's model, voices and voice catalogue, converted to Core ML, with their licences
    /// (`PhononCatalog.licenses`), and the notice that they are for noncommercial use only. The models are downloads, but
    /// one part of each comes with the app: its speaker projection (FasihPhononImport), for the voices the user adds.
    static var phonon: Credit {
        let arabic = VoiceDescriptions.arabicInterface
        let lines = PhononCatalog.licenses.map { "• " + (arabic ? $0.summaryArabic : $0.summary) }
        return Credit(title: String(localized: "Phonon Voices"),
                      detail: ([String(localized: "Optional downloads by Gradium, not part of Fasih: the Phonon model, its voices, and its voice catalog, converted to Core ML. For noncommercial use only."),
                                String(localized: "Fasih includes one part of each Phonon model, its speaker projection, to add voices from files.")]
                               + lines).joined(separator: "\n"),
                      url: URL(string: "https://github.com/gradium-ai/xn-ptts"))
    }

    /// Fasih 2.2's neural voices: the models, vocoders and text front end, each with its licence, as the catalogue
    /// records them (`NeuralItem.licenses`, `NeuralCatalog.frontEndLicenses`), and the notice that they are for
    /// noncommercial use only.
    static var neural: Credit {
        let arabic = VoiceDescriptions.arabicInterface
        var seen = Set<String>()
        let lines = (NeuralCatalog.items.flatMap(\.licenses) + NeuralCatalog.frontEndLicenses).compactMap { l -> String? in
            guard seen.insert(l.summary).inserted else { return nil }
            return "• " + (arabic ? l.summaryArabic : l.summary)
        }
        return Credit(title: String(localized: "Neural Voices"),
                      detail: ([String(localized: "Optional downloads by nipponjo and others, not part of Fasih. For noncommercial use only.")]
                               + lines).joined(separator: "\n"),
                      url: URL(string: "https://github.com/nipponjo/tts_arabic"))
    }

    static var licenses: String {
        String(localized: "Each voice is made from public recordings or synthetic speech and has its own license, given in its description and in Fasih’s documentation. Nabil, Ahmed and Ahmed Premium are for noncommercial use only. Evan’s voice data belongs to IBM (Embedded ViaVoice, as in OpenEVV) and is for personal, noncommercial use only; see the NOTICE in its voice pack.")
    }

    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return String(localized: "Version \(v) (\(b))")
    }
}

/// About Fasih (Settings on iPhone and iPad; the standard About panel on Mac).
struct AboutView: View {
    var body: some View {
        PairedSections(kind: .list) {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    // the app's name in the app's language
                    Text("Fasih").font(.system(size: 40, weight: .bold, design: .serif))
                    Text(Credits.version).font(.headline)
                    Text(Credits.summary)
                        .foregroundStyle(.fasihSecondary)
                    Text(Credits.basedOn)
                        .foregroundStyle(.fasihSecondary)
                }
                .accessibilityElement(children: .combine)
                .padding(.vertical, 6)
            }
            Section {
                CreditRow(credit: Credits.developer)
            } header: {
                Text("Developer").headerStyle()
            }
        } secondary: {
            Section {
                ForEach(Credits.all) { CreditRow(credit: $0) }
            } header: {
                Text("Acknowledgments").headerStyle()
            }
            Section {
                Text(Credits.licenses)
                    .font(.footnote)
            } header: {
                Text("Licenses").headerStyle()
            }
            Section {
                NavigationLink("Privacy Policy") { PrivacyPolicyView() }
            }
        }
        .navigationTitle("About Fasih")
    }
}

private struct CreditRow: View {
    let credit: Credits.Credit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let url = credit.url {
                Link(destination: url) { Text(credit.title).font(.headline) }
                    .accessibilityHint("Opens the website.")
            } else {
                Text(credit.title).font(.headline)
            }
            Text(credit.detail).font(.subheadline).foregroundStyle(.fasihSecondary)
        }
        .padding(.vertical, 2)
    }
}

#if os(macOS)
/// The standard Mac About panel, with the acknowledgments as its credits.
enum AboutPanel {
    @MainActor static func show() {
        let credits = NSMutableAttributedString()
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                                   .foregroundColor: NSColor.labelColor]
        let bold: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize),
                                                   .foregroundColor: NSColor.labelColor]
        credits.append(NSAttributedString(string: Credits.summary + "\n\n" + Credits.basedOn + "\n\n", attributes: body))
        for c in [Credits.developer] + Credits.all {
            var title = bold
            if let url = c.url { title[.link] = url }
            credits.append(NSAttributedString(string: c.title, attributes: title))
            credits.append(NSAttributedString(string: "\n" + c.detail + "\n\n", attributes: body))
        }
        credits.append(NSAttributedString(string: Credits.licenses, attributes: body))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .natural
        paragraph.baseWritingDirection = .natural
        credits.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: credits.length))
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: String(localized: "Fasih"),
            .credits: credits,
        ])
        NSApplication.shared.activate()
    }
}
#endif
