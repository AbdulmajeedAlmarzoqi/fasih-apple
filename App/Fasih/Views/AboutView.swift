import SwiftUI

/// About Fasih: who made what, and the licences.
struct AboutView: View {
    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("فصيح").font(.system(size: 40, weight: .bold, design: .serif))
                    Text("Fasih \(version)").font(.headline)
                    Text("Arabic voices for VoiceOver, built on the RHVoice engine: non-neural speech synthesis (statistical HTS models and the WORLD vocoder) with neural diacritization.")
                        .foregroundStyle(.fasihSecondary)
                }
                .accessibilityElement(children: .combine)
                .padding(.vertical, 6)
            }
            Section {
                Credit(title: "Fasih", detail: "Riad Assoum: the voices, the Arabic and French languages for RHVoice, the training recipe, the engine changes and the NVDA add-on this app follows. GPL-3.0.", url: "https://github.com/riadassoum/Fasih")
                Credit(title: "Rawi", detail: "TigreGotico's Rawi v3 diacritizer (Apache-2.0), fine-tuned for Fasih.", url: "https://huggingface.co/TigreGotico/rawi-v3")
                Credit(title: "Barq (برق)", detail: "PlanetBlindTech's tashkeel engine, written by Shamseddin (GPL-3.0).", url: nil)
                Credit(title: "PlanetBlindTech", detail: "The default pronunciation dictionary, user dictionary, emoji and symbol names, text cleanup and the audio filter design (rhvoice-arabic, GPL-3.0); the voices Zayd, Reem, Aisha and Aseel.", url: "https://github.com/PlanetBlindTech/rhvoice-arabic")
                Credit(title: "ClaritySynth", detail: "Riad Assoum: Arabic number, date and currency reading, and keeping your own harakat.", url: "https://github.com/riadassoum/ClaritySynth")
                Credit(title: "RHVoice", detail: "Olga Yakovleva and contributors (LGPL); the English voice Bdl (CMU ARCTIC). WORLD vocoder: Masanori Morise (BSD).", url: "https://github.com/RHVoice/RHVoice")
                Credit(title: "RHVoice Voice Manager", detail: "Alexander Linkov's voice catalogue, used for voices in other languages.", url: nil)
            } header: {
                Text("Credits")
            }
            Section {
                Text("The voices come from public corpora and synthetic speech, each with its own licence (see Fasih's README). Nabil is for non-commercial use only. Evan's voice data is IBM's and is for personal, non-commercial use only.")
                    .font(.footnote)
            } header: {
                Text("Licences")
            }
        }
        .navigationTitle("About Fasih")
    }
}

private struct Credit: View {
    let title: String
    let detail: LocalizedStringKey
    let url: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let url, let u = URL(string: url) {
                Link(destination: u) { Text(title).font(.headline) }
            } else {
                Text(title).font(.headline)
            }
            Text(detail).font(.subheadline).foregroundStyle(.fasihSecondary)
        }
        .padding(.vertical, 2)
    }
}
