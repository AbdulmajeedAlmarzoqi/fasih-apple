import AVFAudio
import FasihEngine
import FasihKit
import FasihNeural
import FasihPhonon
import FasihText
import Foundation
import Observation
import SwiftUI

/// The app's state: the settings (shared with the speech extension), the voices, speech.
/// The menu bar's commands that a section carries out.
enum MenuCommand: Equatable {
    case newEntry, importDictionary, exportDictionary, openText, saveResult, installVoiceFile, trainVoice
    /// Voices' inspector for the selected voice (Mac).
    case getInfo

    /// The section that carries the command out.
    var section: AppSection {
        switch self {
        case .newEntry, .importDictionary, .exportDictionary: .dictionary
        case .openText, .saveResult: .diacritize
        case .installVoiceFile, .getInfo: .voices
        case .trainVoice: .trainer
        }
    }
}

@MainActor @Observable
final class AppModel {
    /// The welcome, What's New and Help Improve Fasih: made first, so it reads what an earlier install left before
    /// anything else in this launch writes.
    let launch = LaunchFlow()
    let speaker = Speaker()
    let voiceStore = VoiceStore()
    let updates = UpdateChecker()
    /// A newer Fasih on the App Store.
    let appUpdate = AppUpdateModel()
    /// Voices kept in the user's iCloud for their other devices (off unless turned on).
    let voiceSync = VoiceSyncModel()
    /// Premium voices' join networks (Fasih 2.2's Voice Networks).
    let voiceNetworks = VoiceNetworks()
    #if os(macOS)
    /// The voice trainer: the trainings on this Mac and the one running, kept while other sections are shown.
    let trainer = TrainerModel()
    #endif

    /// The settings; every change is saved for the extension at once, so what VoiceOver says
    /// next (the new value itself) is spoken with it. A change of voice quality first writes
    /// the voices for it, side by side (tens of milliseconds), and is saved with them ready
    /// (`preparedQuality`).
    var settings: FasihSettings {
        didSet {
            guard settings != oldValue else { return }
            if settings.preparedQuality != settings.quality {
                VoiceLibrary.shared.prepareAll(quality: settings.quality)
                let commits = self.commits
                settings.preparedQuality = settings.quality
                // the assignment runs this observer again (Observation), which saved it
                if self.commits != commits { return }
            }
            commit(from: oldValue)
        }
    }

    @ObservationIgnored private var commits = 0

    private func commit(from old: FasihSettings) {
        commits += 1
        SettingsStore.shared.save(settings)
        if settings.diacritizer != old.diacritizer || settings.voice != old.voice
            || settings.secondaryVoice != old.secondaryVoice || settings.engineQuality != old.engineQuality
            || settings.neuralVocoder != old.neuralVocoder {
            SynthesisHost.shared.preload(voice: settings.voice)
        }
    }

    /// A command chosen in the menu bar on Mac, for the section it belongs to: the window
    /// shows that section, and the section carries it out and clears it. The commands are
    /// always enabled, so their shortcuts (⌘N, ⌘O, ⌘S) always work: a menu item enabled
    /// through a focused value stayed disabled for its shortcut until the menu was opened.
    var menuCommand: MenuCommand?
    #if os(macOS)
    /// The narrowest the section beside the sidebar can be (Voices with its inspector open): the
    /// window doesn't get narrower than this, or the inspector would be pushed out of it.
    var sectionMinWidth: CGFloat = 0
    #endif

    /// The pronunciation dictionary's entries.
    var dictionary: [DictionaryEntry] {
        didSet { if dictionary != oldValue { PronunciationDictionary.shared.save(dictionary) } }
    }

    /// The engine's voices (for the secondary-voice choice), refreshed when voices change.
    private(set) var engineVoices: [EngineVoice] = []

    init() {
        settings = SettingsStore.shared.current
        dictionary = PronunciationDictionary.shared.entries
        // a bundled voice moved to a download in an earlier version, or a removed pack (2.2: or neural voice; 2.23: or
        // Phonon voice, or one an Intel Mac cannot speak)
        if !VoiceLibrary.shared.arabicVoices.contains(where: { $0.name == settings.voice })
            && !NeuralHost.shared.isArabicVoice(settings.voice) && PhononHost.shared.voice(settings.voice)?.isArabic != true
            && TinyHost.shared.voice(settings.voice)?.isMain != true {
            settings.voice = "Aseel"
        }
        // voices not yet written for the quality chosen (settings from a version without
        // `preparedQuality`, or voices removed): written off the main thread
        if settings.preparedQuality != settings.quality {
            let quality = settings.quality
            Task { [weak self] in
                await Task.detached(priority: .userInitiated) { VoiceLibrary.shared.prepareAll(quality: quality) }.value
                guard let self, self.settings.quality == quality else { return }
                self.settings.preparedQuality = quality
            }
        }
        // `-FasihDiagnostics YES`: diagnostics on, for a development install (launched with devicectl)
        if UserDefaults.standard.bool(forKey: "FasihDiagnostics") && !settings.detailedDiagnostics {
            settings.detailedDiagnostics = true
            SettingsStore.shared.save(settings)
        }
        // `-FasihDiagnosticsCheck YES` (support, with devicectl): the report is put together as Share Diagnostics does,
        // and only its counts are logged (pulled with Tools/diagnostics/pull.sh): that the speech extension answered
        if UserDefaults.standard.bool(forKey: "FasihDiagnosticsCheck") {
            Task.detached(priority: .utility) {
                let text = await DiagnosticsReport.text()
                let lines = text.split(separator: "\n")
                let app = lines.filter { $0.contains("\tapp\t") }.count
                let ext = lines.filter { $0.contains("\textension\t") }.count
                let requests = lines.filter { $0.contains("\textension\tspeech\trequest") }.count
                let unread = text.contains("its events could not be read")
                Diagnostics.always(.system, "diagnostics check: \(app) app lines, \(ext) speech extension lines "
                    + "(\(requests) requests), extension \(unread ? "not read" : "read")")
            }
        }
        // the diagnostics files: made for the speech extension to write into, and kept to their last 14 days
        let diagnosticsOn = settings.detailedDiagnostics
        DispatchQueue.global(qos: .utility).async {
            DiagnosticsFile.shared.prepare(create: diagnosticsOn)
            #if os(iOS)
            // 2.2 (10, 11) made one for the speech extension in the App Group, where it may not write: never used
            try? FileManager.default.removeItem(at: DiagnosticsFile.shared.url(for: .extension))
            #endif
        }
        Diagnostics.log(.app, "app started: \(Diagnostics.versions), language \(Bundle.main.preferredLocalizations.first ?? "-"); "
            + "\(ProcessMemory.summary)")
        Diagnostics.log(.app, "settings: \(Diagnostics.settingsSummary(settings))")
        Diagnostics.log(.voices, "voices: \(Diagnostics.voicesSummary())")
        SynthesisHost.shared.preload(voice: settings.voice)
        ExtensionRegistration.refreshAfterInstall()
        // files shared with Fasih that it was quit before taking
        Task.detached(priority: .utility) { SharedFiles.clean() }
        // premium voices installed before Fasih mapped their unit tables get theirs now, once
        Task.detached(priority: .utility) { VoiceLibrary.shared.prepareUnitMaps() }
        refreshEngineVoices()
        voiceSync.attach(self)
        voiceNetworks.attach(self)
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


    /// Called after voices are installed or removed.
    func voicesChanged() {
        voiceSync.localChanged()
        voiceNetworks.refresh()
        SettingsStore.shared.save(settings)
        refreshEngineVoices()
        SynthesisHost.shared.preload(voice: settings.voice)
    }

    /// Restores every speech setting to the add-on's defaults (voices and dictionary stay).
    func resetSpeechSettings() {
        var s = FasihSettings()
        s.voice = settings.voice
        // the voices stay as written until they are written again for the default quality
        s.preparedQuality = settings.engineQuality
        s.checkForUpdatesAutomatically = settings.checkForUpdatesAutomatically
        s.lastUpdateCheck = settings.lastUpdateCheck
        // not a speech setting
        s.diagnosticsOn = settings.diagnosticsOn
        s.diagnosticsUntil = settings.diagnosticsUntil
        settings = s
    }
}
