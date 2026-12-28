import AVFAudio
import FasihKit
import Foundation

/// Keeps the system's list of Fasih's voices current after an install or an update.
///
/// Installing or updating Fasih puts it at a new path, by way of a placeholder at another one.
/// The accessibility service that hosts system voices for VoiceOver (axassetsd) was seen keeping
/// the extension at the placeholder's path ("cannot obtain executable path for plug-in
/// com.abdulmajeedalmarzoqi.fasih.synth"), so Fasih's voices were gone until that service started
/// again (a restart of the device, or the system ending it when idle). What an app can do about
/// it, and Fasih does:
///
/// * Its extension's audio component carries the app's version (`AudioComponents` > `version`,
///   checked by `RegistrationTests`), so an update changes the component and the system announces
///   that audio component registrations changed. (An install that changed it was followed at once
///   by the extension starting from its new path; one that kept it was not.)
/// * The first time Fasih opens after an install or an update (its path changed), and whenever the
///   Listen tab finds that the system lists none of Fasih's voices, it asks the system to read its
///   voices again (`AVSpeechSynthesisProviderVoice.updateSpeechVoices()`, as Apple's speech
///   synthesizer sample does when its voices change), and logs what the system then lists.
///
/// (`AudioUnitExtensionSetComponentList`, which re-declares an extension's components, is refused
/// to the app: kAudioComponentErr_NotPermitted.)
enum ExtensionRegistration {
    private static let installationKey = "registeredInstallation"

    /// This install of the app: its path, new at every install and update, and its build.
    static var installation: String {
        Bundle.main.bundleURL.path + " " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
    }

    /// Once per install or update.
    @MainActor static func refreshAfterInstall() {
        guard UserDefaults.standard.string(forKey: installationKey) != installation else { return }
        refresh(reason: "new install")
        UserDefaults.standard.set(installation, forKey: installationKey)
    }

    /// Query off the main actor. System enumeration can wait for the extension to start.
    static func voiceCount() async -> Int {
        await Task.detached(priority: .userInitiated) {
            AVSpeechSynthesisVoice.speechVoices().lazy.filter { $0.identifier.contains(SystemVoices.prefix) }.count
        }.value
    }

    /// Asks the system to read Fasih's voices again, and logs what it lists a moment later.
    @MainActor static func refresh(reason: String) {
        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        // the install's path is redacted to the app's own folder ("<app bundle>/Fasih.app")
        Diagnostics.always(.system, "asked the system for Fasih's voices again (\(reason)): \(installation)")
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            let count = await voiceCount()
            Diagnostics.always(.system, "the system lists \(count) Fasih voices")
        }
    }
}
