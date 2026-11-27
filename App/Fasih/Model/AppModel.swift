import AVFAudio
import FasihEngine
import FasihKit
import FasihText
import Foundation
import Observation
import SwiftUI

/// The app's state: the settings (shared with the speech extension), the voices, speech.
/// The menu bar's commands that a section carries out.
enum MenuCommand: Equatable {
    case newEntry, importDictionary, exportDictionary, openText, saveResult

    /// The section that carries the command out.
    var section: AppSection {
        switch self {
        case .newEntry, .importDictionary, .exportDictionary: .dictionary
        case .openText, .saveResult: .diacritize
        }
    }
}

@MainActor @Observable
final class AppModel {
    let speaker = Speaker()
    let voiceStore = VoiceStore()
    let updates = UpdateChecker()

    /// The settings; every change is saved for the extension at once. Quality settings
    /// (which rewrite voice files) are applied 1.5 s after the last change, as in the add-on,
    /// so several quick changes give one write.
    var settings: FasihSettings {
        didSet {
            guard settings != oldValue else { return }
            SettingsStore.shared.save(settings)
            if settings.quality != oldValue.quality { scheduleQuality() }
            if settings.readOtherLanguages != oldValue.readOtherLanguages {
                AVSpeechSynthesisProviderVoice.updateSpeechVoices()
            }
            if settings.diacritizer != oldValue.diacritizer || settings.voice != oldValue.voice
                || settings.secondaryVoice != oldValue.secondaryVoice {
                SynthesisHost.shared.preload(voice: settings.voice)
            }
        }
    }

    /// A command chosen in the menu bar on Mac, for the section it belongs to: the window
    /// shows that section, and the section carries it out and clears it. The commands are
    /// always enabled, so their shortcuts (⌘N, ⌘O, ⌘S) always work: a menu item enabled
    /// through a focused value stayed disabled for its shortcut until the menu was opened.
    var menuCommand: MenuCommand?

    /// The pronunciation dictionary's entries.
    var dictionary: [DictionaryEntry] {
        didSet { if dictionary != oldValue { PronunciationDictionary.shared.save(dictionary) } }
    }

    private(set) var applyingQuality = false
    private var qualityTask: Task<Void, Never>?
    /// The engine's voices (for the secondary-voice choice), refreshed when voices change.
    private(set) var engineVoices: [EngineVoice] = []

    init() {
        settings = SettingsStore.shared.current
        dictionary = PronunciationDictionary.shared.entries
        // a bundled voice moved to a download in an earlier version, or a removed pack
        if !VoiceLibrary.shared.arabicVoices.contains(where: { $0.name == settings.voice }) { settings.voice = "Aseel" }
        SynthesisHost.shared.preload(voice: settings.voice)
        refreshEngineVoices()
    }

    func refreshEngineVoices() {
        let s = settings
        Task.detached(priority: .utility) {
            let voices = SynthesisHost.shared.currentEngine(settings: s)?.voices ?? []
            await MainActor.run { self.engineVoices = voices }
        }
    }

    /// Voices that can read non-Arabic text (Bdl, Elise, Evan, catalogue voices).
    var secondaryChoices: [EngineVoice] { engineVoices.filter { !$0.isArabic } }

    private func scheduleQuality() {
        qualityTask?.cancel()
        let quality = settings.quality
        qualityTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            self.applyingQuality = true
            await Task.detached(priority: .userInitiated) {
                VoiceLibrary.shared.prepareAll(quality: quality)
            }.value
            self.applyingQuality = false
            SynthesisHost.shared.preload(voice: self.settings.voice)
        }
    }

    /// Called after voices are installed or removed.
    func voicesChanged() {
        SettingsStore.shared.save(settings)
        refreshEngineVoices()
        SynthesisHost.shared.preload(voice: settings.voice)
    }

    /// Restores every speech setting to the add-on's defaults (voices and dictionary stay).
    func resetSpeechSettings() {
        var s = FasihSettings()
        s.voice = settings.voice
        s.checkForUpdatesAutomatically = settings.checkForUpdatesAutomatically
        s.lastUpdateCheck = settings.lastUpdateCheck
        settings = s
    }
}
