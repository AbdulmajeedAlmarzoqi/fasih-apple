import SwiftUI

/// Fasih's privacy policy, in the app's language (the same text as PRIVACY.md).
struct PrivacyPolicyView: View {
    var body: some View {
        PairedSections(kind: .list) {
            Section {
                Text("Fasih does not collect, store on any server, sell or share any personal information. It has no accounts, no advertising, no analytics and no tracking.")
            } header: {
                Text("Data Fasih Collects").headerStyle()
            }
            Section {
                Bulleted("Text you speak, diacritize or open in Fasih is processed entirely on your device and is never sent anywhere.")
                Bulleted("Speech for VoiceOver and other system features is generated on your device by Fasih’s speech extension.")
                Bulleted("Your settings and your pronunciation dictionary are stored on your device, in a container shared only by the Fasih app and its speech extension. Deleting the app deletes them.")
                Bulleted("Voice training on Mac and Convert to Audio run entirely on your device. They read only the files you choose.")
            } header: {
                Text("On Your Device").headerStyle()
            }
            Section {
                Bulleted("If you turn on Sync Voices in Settings, the voices you add are stored in your iCloud account so your other devices can install them. Voices you train or add from a file are stored in full; other voices are stored by name only. Neural, Phonon, and Tiny-voca voices aren’t synced. Sync is off by default, and Fasih’s developer can’t access this data.")
            } header: {
                Text("iCloud").headerStyle()
            }
            Section {
                Bulleted("If you turn on Diagnostics, Fasih keeps a record of how speech performs on this device, such as timings, memory use, and errors. It never includes what Fasih reads, or the names of your files and voices.")
                Bulleted("The record stays on this device. It leaves only if you choose Share Diagnostics, and you can view or delete it at any time.")
            } header: {
                Text("Diagnostics").headerStyle()
            }
        } secondary: {
            Section {
                Bulleted("Fasih gets voice catalogs, download counts, and publication dates from GitHub and the RHVoice voice catalog. It downloads the voices and languages you choose from GitHub, Hugging Face, or the RHVoice catalog. It plays online samples only when you ask.")
                Bulleted("When you open Tiny-voca Voices, Fasih checks Hugging Face for available models. Fasih downloads a model from Hugging Face or the Fasih project’s releases on GitHub only when you choose it.")
                Bulleted("It also checks, once a day or when you ask, whether newer versions of the voices you downloaded are available. You can turn this off in Settings.")
                Bulleted("When it opens, Fasih gets the notes for the installed version from GitHub to show what’s new.")
                Bulleted("Once a day, Fasih asks the App Store whether a newer version of Fasih is available. The request includes only Fasih’s identifier and your region.")
                Bulleted("These requests contain no personal information. The servers that host these files may keep standard connection logs, such as IP addresses, under their own privacy policies.")
            } header: {
                Text("Network Use").headerStyle()
            }
            Section {
                Text("Fasih collects no information from anyone, including children. If this policy changes, the updated version is published with a new date.")
                Link(destination: URL(string: "https://github.com/AbdulmajeedAlmarzoqi")!) {
                    Text("Contact: Abdulmajeed Almarzoqi")
                }
            } header: {
                Text("More").headerStyle()
            } footer: {
                Text("Last updated: December 28, 2026")
                    .footnoteStyle()
            }
        }
        .navigationTitle("Privacy Policy")
        #if os(macOS)
        .listStyle(.inset)
        .accessibilityLabel(Text("Privacy Policy"))
        #endif
    }
}

private struct Bulleted: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "lock.shield").foregroundStyle(Color.fasihAccent) }
    }
}
