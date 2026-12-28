import FasihConvert
import FasihKit
import FasihNeural
import FasihPhonon
import Foundation
import Observation
import SwiftUI

/// Convert to Audio (Fasih 2.2): typed or pasted text, or a book or document, made into an audio file with a Fasih
/// voice and the voice settings chosen here. One conversion at a time, for the whole app: it goes on when its screen
/// or window is closed, and they show it again when opened.
@MainActor @Observable
final class ConvertModel {
    static let shared = ConvertModel()

    enum Source: String { case text, file }

    /// A book or document whose text was read.
    struct Document: Equatable {
        let name: String
        let text: String
        let words: Int
    }

    /// The file a conversion made, until it is saved or shared (it stays in the app's temporary folder).
    struct Output: Equatable {
        let url: URL
        let title: String
        let format: AudioFileFormat
        let duration: TimeInterval
        let size: Int64
        /// The sentences the voice could not read, left out (3.0).
        var missing: [String] = []
    }

    /// What is kept of a conversion of this text with these settings that stopped (3.0): the person chooses whether to go
    /// on from there.
    struct Unfinished: Equatable {
        /// The part of the text converted, 0...1.
        let fraction: Double
    }

    /// An alert: a title and a short message.
    struct Problem: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
    }

    var source: Source = .text
    var text = ""
    private(set) var document: Document?
    /// The name of the file being read.
    private(set) var reading: String?
    @ObservationIgnored private var readGeneration = 0

    /// The window's own voice settings, kept between conversions (Fasih 2.2's `convert_*` settings).
    var voice = ConversionVoice(voice: "Aseel") { didSet { save() } }
    /// The Phonon voices that can speak (2.23: installed and compiled; none on an Intel Mac), for the voice menus: the
    /// Arabic ones are voices, the others voices for other languages. Looked at again when the window is shown.
    private(set) var phononVoices: [PhononVoiceInfo] = []
    var format: AudioFileFormat = .mp3 { didSet { save() } }
    /// The silence between sentences and between paragraphs (Fasih 2.22); nil in either: the voice's own pauses.
    var pauses = AudioConversion.Pauses.standard { didSet { save() } }
    private var bitrates: [String: Int] = [:]
    /// The bit rate of the format chosen, in kbps; nil for WAV.
    var bitrate: Int? {
        get { format.bitrate(near: bitrates[format.rawValue]) }
        set { bitrates[format.rawValue] = newValue; save() }
    }

    private(set) var isConverting = false
    private(set) var progress: AudioConversion.Progress?
    private(set) var output: Output?
    var problem: Problem?
    /// Set when the text to convert was partly converted before: asked about (`resume`, `startOver`).
    var unfinished: Unfinished?
    /// Whether the conversion that just stopped can go on where it stopped.
    private(set) var canResume = false
    /// The converted file's player (the Audio File section).
    let preview = AudioPreview()
    /// The window the conversion is shown in (Mac), whose being in front lets VoiceOver hear its progress.
    let progressWindow = ProgressWindow()

    @ObservationIgnored private var job: Job?
    @ObservationIgnored private var spoken = SpokenProgress()
    @ObservationIgnored private let activity = ConversionActivity()
    @ObservationIgnored private var loadedSaved = false

    private init() {
        activity.onExpire = { [weak self] in self?.cancel() }
        preview.host = PreviewAudioHost.shared
    }

    // MARK: - settings

    private static let voiceKey = "convertVoice", formatKey = "convertFormat", bitratesKey = "convertBitrates",
                       pausesKey = "convertPauses"

    /// The saved choices, or the app's own voice settings the first time; a voice no longer installed is replaced by
    /// the app's voice, a voice for other languages by Automatic.
    func prepare(settings: FasihSettings) {
        if !loadedSaved {
            // read before anything is saved (each assignment saves them all once `loadedSaved` is set)
            let d = UserDefaults.standard
            if let data = d.data(forKey: Self.voiceKey), let v = try? JSONDecoder().decode(ConversionVoice.self, from: data) {
                voice = v
            } else {
                voice = ConversionVoice(settings: settings)
            }
            format = d.string(forKey: Self.formatKey).flatMap(AudioFileFormat.init(rawValue:)) ?? .mp3
            bitrates = d.dictionary(forKey: Self.bitratesKey) as? [String: Int] ?? [:]
            pauses = d.data(forKey: Self.pausesKey).flatMap { try? JSONDecoder().decode(AudioConversion.Pauses.self, from: $0) }?.valid
                ?? .standard
            loadedSaved = true
        }
        refreshVoices(settings: settings)
    }

    /// The Phonon voices looked at again (one installed or removed since), and the voices chosen checked against what
    /// is installed.
    func refreshVoices(settings: FasihSettings) {
        PhononHost.shared.refresh()
        let phonon = PhononHost.shared.voices
        if phonon != phononVoices { phononVoices = phonon }
        guard loadedSaved else { return }
        func isArabicPhonon(_ v: String) -> Bool { phonon.contains { $0.id == v && $0.isArabic } }
        if !VoiceLibrary.shared.arabicVoices.contains(where: { $0.name == voice.voice }) && !NeuralHost.shared.isArabicVoice(voice.voice)
            && !isArabicPhonon(voice.voice) && TinyHost.shared.voice(voice.voice)?.isMain != true {
            voice.voice = settings.voice
        }
        // 2.2: an English neural secondary voice that was deleted: Automatic; 2.23: a Phonon one too
        if let sv = voice.secondaryVoice, sv.hasPrefix(NeuralVoiceInfo.prefix), NeuralHost.shared.voice(sv) == nil {
            voice.secondaryVoice = nil
        }
        if let sv = voice.secondaryVoice, sv.hasPrefix("tinyvoca:"), TinyHost.shared.voice(sv) == nil {
            voice.secondaryVoice = nil
        }
        if let sv = voice.secondaryVoice, sv.hasPrefix(PhononVoiceInfo.prefix), !phonon.contains(where: { $0.id == sv && !$0.isArabic }) {
            voice.secondaryVoice = nil
        }
    }

    private func save() {
        guard loadedSaved else { return }
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(voice), forKey: Self.voiceKey)
        d.set(format.rawValue, forKey: Self.formatKey)
        d.set(bitrates, forKey: Self.bitratesKey)
        d.set(try? JSONEncoder().encode(pauses), forKey: Self.pausesKey)
    }

    // MARK: - the text

    /// The text to convert.
    var sourceText: String { source == .text ? text : document?.text ?? "" }

    var canConvert: Bool {
        !isConverting && reading == nil && !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Text from Listen: converted as typed there.
    func use(text: String) {
        guard !isConverting, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        self.text = text
        source = .text
    }

    /// Reads a book or document chosen in the file picker, off the main thread.
    func open(_ url: URL) {
        guard !isConverting else { return }
        readGeneration += 1
        let generation = readGeneration
        let name = url.lastPathComponent
        reading = name
        source = .file
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return Result { try DocumentText.read(url) }
            }.value
            guard readGeneration == generation else { return }
            reading = nil
            switch result {
            case .success(let text):
                document = Document(name: name, text: text, words: text.split(whereSeparator: \.isWhitespace).count)
                AccessibilityNotification.Announcement(String(localized: "“\(name)” is ready to convert.")).post()
            case .failure(let error):
                problem = Problem(title: String(localized: "Couldn’t Open “\(name)”"), message: Self.message(reading: error))
            }
        }
    }

    static func message(reading error: Error) -> String {
        switch error as? DocumentText.ReadError {
        case .unsupported: String(localized: "Fasih can’t read this kind of file.")
        case .damaged: String(localized: "The file is damaged or isn’t in the format its name suggests.")
        case .locked: String(localized: "The PDF is protected with a password.")
        case .noText: String(localized: "The file has no text to read. A scanned document contains only images.")
        case nil: error.localizedDescription
        }
    }

    /// The title of the file: the document's name, or the first words of the text.
    var title: String {
        if source == .file, let document { return (document.name as NSString).deletingPathExtension }
        // the first sentence of the first line, up to six words and 40 characters
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var words: [Substring] = []
        for w in firstLine.split(whereSeparator: \.isWhitespace) where words.count < 6 {
            if (words + [w]).joined(separator: " ").count > 40 { break }
            words.append(w)
            if let last = w.last, ".!?؟:;؛".contains(last) { break }
        }
        let t = words.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        return t.isEmpty ? String(localized: "Fasih Audio") : t
    }

    // MARK: - converting

    /// The conversion running on its thread: the model holds it to cancel it.
    final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var conversion: AudioConversion?
        private var cancelled = false

        func attach(_ c: AudioConversion) {
            lock.lock()
            conversion = c
            let stop = cancelled
            lock.unlock()
            if stop { c.cancel() }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let c = conversion
            lock.unlock()
            c?.cancel()
        }

        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }

    /// Converts the text, or asks first (`unfinished`) when a conversion of it with these settings stopped before its end.
    func convert(settings: FasihSettings) {
        guard canConvert else { return }
        let kept = ConversionJournal(key: journalKey(settings)).kept()
        if kept.pieces > 0 {
            unfinished = Unfinished(fraction: kept.fraction)
        } else {
            start(settings: settings)
        }
    }

    /// Goes on with a conversion that stopped.
    func resume(settings: FasihSettings) {
        start(settings: settings)
    }

    /// Converts the text from its beginning, what was kept of it removed.
    func startOver(settings: FasihSettings) {
        ConversionJournal(key: journalKey(settings)).remove()
        start(settings: settings)
    }

    private func journalKey(_ settings: FasihSettings) -> String {
        ConversionJournal.key(text: sourceText, voice: voice, pauses: pauses, settings: settings,
                              dictionary: PronunciationDictionary.shared.entries.map { ($0.original, $0.replacement) })
    }

    private func start(settings: FasihSettings) {
        guard canConvert else { return }
        let text = sourceText, key = journalKey(settings)
        let title = title
        let file = AudioFileSettings(format: format, bitrate: bitrate, title: title)
        let voice = voice
        let pauses = pauses
        discardOutput()
        let folder = Self.outputFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(Self.fileName(title) + "." + format.fileExtension)
        let job = Job()
        self.job = job
        isConverting = true
        canResume = false
        progress = nil
        spoken = SpokenProgress()
        activity.begin(title: title)

        let thread = Thread {
            let result: Result<AudioConversion.Summary, Error>
            // the voice chosen, when it could not start and another read instead
            var fallback: (voice: String, standIn: String)?
            // each finished piece is kept until the file is complete, so a conversion that stops can go on
            ConversionJournal.removeOld()
            let journal = ConversionJournal(key: key)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                // the voice library is read here, off the main thread; a neural voice (2.2) with its own renderers; a
                // Phonon voice (2.23) through Fasih's engines, as the app speaks it
                let factory: PieceRendererFactory = NeuralVoiceInfo.parse(voice.voice) != nil
                    ? try NeuralRendererFactory(voice: voice, settings: settings, vocoder: settings.neuralVocoder)
                    : EngineRendererFactory(voice: voice, settings: settings)
                func voiceFallback() -> (voice: String, standIn: String)? {
                    (factory as? EngineRendererFactory)?.fallback ?? (factory as? NeuralRendererFactory)?.fallback
                }
                let conversion = AudioConversion(text: text, factory: factory, pauses: pauses, speed: voice.speed,
                                                 pieceLimit: settings.pieceLimit)
                conversion.journal = journal
                job.attach(conversion)
                let writer = try AudioFileWriters.make(file, url: url, sampleRate: factory.sampleRate)
                do {
                    // progress and the end reach the main thread in the order they come (a queue, not tasks)
                    let summary = try conversion.run(into: writer) { p in
                        DispatchQueue.main.async { MainActor.assumeIsolated { ConvertModel.shared.update(p, job: job) } }
                    }
                    try writer.finish()
                    journal.remove()
                    result = .success(summary)
                    fallback = voiceFallback()
                } catch {
                    writer.abandon()
                    // another voice read instead of the one chosen: not to be gone on with the one chosen
                    if voiceFallback() != nil { journal.remove() }
                    throw error
                }
            } catch {
                try? FileManager.default.removeItem(at: folder)
                result = .failure(job.isCancelled ? ConversionError.cancelled : error)
            }
            let canResume = journal.kept().pieces > 0
            if !canResume { journal.remove() }
            let fellBack = fallback
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    ConvertModel.shared.finish(result, url: url, title: title, format: file.format, job: job, fallback: fellBack,
                                               canResume: canResume)
                }
            }
        }
        thread.qualityOfService = .userInitiated
        thread.name = "Fasih conversion"
        thread.start()
    }

    func cancel() {
        job?.cancel()
    }

    private func update(_ p: AudioConversion.Progress, job: Job) {
        guard job === self.job, isConverting else { return }
        progress = p
        activity.update(fraction: p.fraction, status: Self.status(p))
        // VoiceOver hears the progress every tenth, at most every 20 seconds, without interrupting; 2.23: only while
        // the conversion's window is in front (Fasih in front on iPhone and iPad), so working elsewhere you are not
        // interrupted, and back in it the next line says where it is. Its end is said wherever you are.
        if spoken.isDue(fraction: p.fraction, inFront: progressWindow.isInFront) {
            var text = AttributedString(Self.status(p))
            text.accessibilitySpeechAnnouncementPriority = .low
            AccessibilityNotification.Announcement(text).post()
        }
    }

    private func finish(_ result: Result<AudioConversion.Summary, Error>, url: URL, title: String, format: AudioFileFormat,
                        job: Job, fallback: (voice: String, standIn: String)?, canResume: Bool) {
        guard job === self.job else { return }
        self.job = nil
        isConverting = false
        self.canResume = canResume
        switch result {
        case .success(let summary):
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
            output = Output(url: url, title: title, format: format, duration: summary.audioSeconds, size: size,
                            missing: summary.missing)
            activity.end(success: true)
            AccessibilityNotification.Announcement(
                String(localized: "Conversion complete. \(Self.duration(summary.audioSeconds)) of audio.")).post()
            // 2.23: the voice chosen could not start (a Phonon model that does not load): the engine had another read
            if let fallback {
                problem = Problem(title: String(localized: "Couldn’t Load “\(voiceName(fallback.voice))”"),
                                  message: String(localized: "The text was read with “\(voiceName(fallback.standIn))” instead."))
            } else if !summary.missing.isEmpty {
                problem = Problem(title: String(localized: "Some Text Wasn’t Converted"),
                                  message: String(localized: "The voice couldn’t read some sentences, so they were left out. They’re listed with the audio file."))
            }
        case .failure(let error):
            progress = nil
            activity.end(success: false)
            if (error as? ConversionError) == .cancelled {
                AccessibilityNotification.Announcement(String(localized: "Conversion canceled.")
                    + (canResume ? " " + Self.resumeHint : "")).post()
            } else {
                problem = Problem(title: String(localized: "Couldn’t Convert Text"),
                                  message: Self.message(converting: error) + (canResume ? " " + Self.resumeHint : ""))
            }
        }
    }

    /// How a conversion that stopped goes on.
    static var resumeHint: String {
        String(localized: "To continue where it stopped, convert the text again with the same settings.")
    }

    /// A voice's name as the voice menu shows it.
    private func voiceName(_ id: String) -> String {
        if let v = TinyHost.shared.voice(id) { return v.label }
        if let v = phononVoices.first(where: { $0.id == id }) { return VoiceDescriptions.arabicInterface ? v.nameArabic : v.name }
        if let v = NeuralHost.shared.voice(id) { return v.displayName }
        return VoiceLibrary.shared.arabicVoices.first { $0.name == id }?.displayName ?? id
    }

    static func message(converting error: Error) -> String {
        switch error {
        case ConversionError.voiceUnavailable:
            return String(localized: "The voice couldn’t be loaded. Try again, or choose another voice.")
        case ConversionError.voiceStopped:
            return String(localized: "The voice stopped responding. Try again, or choose another voice.")
        case ConversionError.notSaid:
            return String(localized: "The voice couldn’t read the text. Try again, or choose another voice.")
        case ConversionError.noText, ConversionError.noSpeech:
            return String(localized: "The text has nothing that can be read aloud.")
        case is AudioFileError:
            return String(localized: "The audio couldn’t be encoded. Choose another format and try again.")
        default:
            let ns = error as NSError
            if (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError)
                || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC)) {
                return String(localized: "There isn’t enough storage space.")
            }
            return error.localizedDescription
        }
    }

    /// Removes the last file made (once saved or shared, or when another conversion starts), its player stopped first.
    func discardOutput() {
        preview.unload()
        if let output { try? FileManager.default.removeItem(at: output.url.deletingLastPathComponent()) }
        output = nil
    }

    /// Converted files wait here until they are saved; what an earlier launch left is removed at the first conversion.
    static let outputFolder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Converted Audio", isDirectory: true)
        try? FileManager.default.removeItem(at: url)
        return url
    }()

    /// A file name for a title: no path separators or characters Windows refuses, and no dot at either end (a hidden
    /// file, or one Windows refuses). Never empty: the file exporter throws on an empty name.
    static func fileName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters).union(.newlines)
        let ends = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "."))
        let name = title.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: ends)
        return name.isEmpty ? "Fasih" : String(name.prefix(80)).trimmingCharacters(in: ends)
    }

    // MARK: - words for the progress

    /// "45% complete, about 3 minutes remaining".
    static func status(_ p: AudioConversion.Progress) -> String {
        let percent = p.fraction.formatted(.percent.precision(.fractionLength(0)))
        guard let left = p.remaining else { return String(localized: "\(percent) complete") }
        return String(localized: "\(percent) complete, \(remaining(left))")
    }

    /// "about 3 minutes remaining", "less than a minute remaining".
    static func remaining(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return String(localized: "less than a minute remaining") }
        let minutes = (seconds / 60).rounded()
        let d = Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
        return String(localized: "about \(d) remaining")
    }

    /// "1 hour, 12 minutes", "45 seconds".
    static func duration(_ seconds: TimeInterval) -> String {
        let allowed: Set<Duration.UnitsFormatStyle.Unit> = seconds >= 3600 ? [.hours, .minutes] : [.minutes, .seconds]
        return Duration.seconds(seconds.rounded()).formatted(.units(allowed: allowed, width: .wide))
    }
}
