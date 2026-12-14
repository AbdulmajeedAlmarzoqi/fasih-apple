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
            } header: {
                Text("On Your Device").headerStyle()
            }
            Section {
                Bulleted("If you turn on Sync Voices with iCloud in Settings (it is off unless you do), the voices you add are kept in your own iCloud account, in a private folder that only Fasih on your devices uses, so that your other devices can install them. Voices you trained or added from a file are stored there; voices from the Voice Store and RHVoice are recorded by name only. Nothing else is stored there, and Fasih’s developer has no access to it.")
            } header: {
                Text("iCloud").headerStyle()
            }
        } secondary: {
            Section {
                Bulleted("Fasih connects to the internet only to download the voices you choose, and the list of available voices, from the Fasih project’s releases on GitHub and from the RHVoice voice catalog, and to play, when you ask, the sample published with a voice.")
                Bulleted("It also checks, once a day or when you ask, whether newer versions of the voices you downloaded are available. You can turn this off in Settings.")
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
                Text("Last updated: December 14, 2026")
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
