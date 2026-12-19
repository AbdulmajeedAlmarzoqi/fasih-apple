import FasihEngine
import FasihKit
import FasihNeural
import FasihText
import Foundation

/// Convert to Audio with a neural voice (Fasih 2.2's "neural:<model>:<speaker>", `NeuralStore.voices()`), as upstream's
/// driver speaks one: the text goes through Fasih's Arabic pipeline (diacritized), its Arabic runs are spoken by the
/// neural voice, and its Latin runs by the secondary voice: an English neural voice when that is the one chosen, else
/// Fasih's own voice for other languages or a Phonon voice (2.23; through a Fasih engine, as `EngineRendererFactory`
/// speaks). Everything is at 24 kHz, the neural sound resampled.
public final class NeuralRendererFactory: PieceRendererFactory, @unchecked Sendable {
    public let sampleRate = 24000
    public let voice: ConversionVoice
    let store: NeuralStore
    let model: NeuralItem
    let speaker: Int
    let vocoder: NeuralItem
    /// The English neural voice for Latin text, when the secondary voice is one.
    let english: (model: NeuralItem, speaker: Int)?
    /// Fasih's own voices for Latin text otherwise.
    let latin: EngineRendererFactory
    let pipeline: ArabicPipeline
    let pipelineOptions: ArabicPipeline.Options
    /// The longest piece of a sentence the neural voices read at once (2.23: the user's; 0: whole sentences).
    let pieceLimit: Int
    /// The neural voices' own settings (3.0.1).
    let sound: NeuralSound

    /// `voice.voice` is a neural voice's id; `vocoder` the vocoder chosen (nil: the first installed, Vocos 22 kHz before
    /// 44 kHz). Throws `ConversionError.voiceUnavailable` when the voice or a vocoder is not installed. Reads the voice
    /// library: call it off the main thread. `phonon`: the Phonon voices for a Phonon secondary voice (tests); nil: the
    /// app's.
    public init(voice: ConversionVoice, settings: FasihSettings, store: NeuralStore = NeuralStore(folder: FasihPaths.shared.neuralVoices),
                vocoder: String? = nil, phonon: ConversionPhononVoices? = nil) throws {
        guard let id = NeuralVoiceInfo.parse(voice.voice), let info = store.voice(NeuralVoiceInfo.id(model: id.model, speaker: id.speaker)),
              let voc = store.vocoder(preferring: vocoder) else {
            throw ConversionError.voiceUnavailable
        }
        self.voice = voice
        self.store = store
        model = info.model
        speaker = info.speaker
        self.vocoder = voc
        if let sec = voice.secondaryVoice, let e = NeuralVoiceInfo.parse(sec),
           let en = store.voice(NeuralVoiceInfo.id(model: e.model, speaker: e.speaker)), en.model.isEnglish {
            english = (en.model, en.speaker)
        } else {
            english = nil
        }
        // Latin text with Fasih's own voices or a Phonon voice: the engine reads it with the secondary voice whatever
        // Arabic voice it starts with (the first installed one, as the add-on's fallback)
        latin = EngineRendererFactory(voice: ConversionVoice(voice: "", secondaryVoice: english == nil ? voice.secondaryVoice : nil,
                                                            rate: voice.rate, pitch: voice.pitch, volume: voice.volume,
                                                            rateBoost: voice.rateBoost), settings: settings, phonon: phonon)
        pipelineOptions = settings.speakOptions(forSystem: false).pipeline
        pieceLimit = settings.pieceLimit
        sound = settings.forFile.neuralSound
        pipeline = SynthesisHost.shared.textPipeline()
        let dict = PronunciationDictionary.shared
        pipeline.setUserDictionary(dict.entries.map { ($0.original, $0.replacement) }, stamp: dict.stamp)
    }

    /// A neural renderer's weights are mapped from the files and shared; it holds its working memory (up to about
    /// 60 MB with FastPitch) and a Fasih engine for Latin text, so it counts as a compact voice's engine. A Phonon
    /// secondary voice's model is shared by the workers (2.23; one copy on iPhone and iPad, whose memory counts once).
    public var maximumWorkers: Int { ConversionWorkers.recommended(premium: false, phononModels: latin.phononModels.count) }

    public func makeRenderer() throws -> PieceRenderer {
        do {
            let arabic = try NeuralSpeaker(store: store, model: model, vocoder: vocoder)
            let en = try english.map { try NeuralSpeaker(store: store, model: $0.model, vocoder: vocoder) }
            return NeuralRenderer(factory: self, arabic: arabic, english: en)
        } catch {
            throw ConversionError.voiceUnavailable
        }
    }
}

/// One worker's neural voice (and English neural voice), and a Fasih engine for Latin text, made when first needed.
final class NeuralRenderer: PieceRenderer {
    let factory: NeuralRendererFactory
    let arabic: NeuralSpeaker
    let english: NeuralSpeaker?
    private var latin: PieceRenderer?

    init(factory: NeuralRendererFactory, arabic: NeuralSpeaker, english: NeuralSpeaker?) {
        self.factory = factory
        self.arabic = arabic
        self.english = english
    }

    func render(_ text: String, cancel: CancelToken, output: (UnsafeBufferPointer<Int16>) -> Void) throws {
        let v = factory.voice
        let prepared = factory.pipeline.process(text, diacritize: true, options: factory.pipelineOptions,
                                                isCancelled: { cancel.isCancelled })
        for run in Segmentation.splitByScript(prepared) {
            if cancel.isCancelled { return }
            guard !run.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if run.isArabic {
                let r = try arabic.speak(run.text, speaker: factory.speaker, rate: v.rate, pitch: v.pitch, volume: v.volume,
                                         rateBoost: v.rateBoost, outputRate: factory.sampleRate, sound: factory.sound,
                                         pieceLimit: factory.pieceLimit, shouldStop: { cancel.isCancelled }, audio: output)
                if !r.failures.isEmpty { throw ConversionError.notSaid }
            } else if let english, let e = factory.english {
                let r = try english.speak(run.text, speaker: e.speaker, rate: v.rate, pitch: v.pitch, volume: v.volume,
                                          rateBoost: v.rateBoost, outputRate: factory.sampleRate, sound: factory.sound,
                                          pieceLimit: factory.pieceLimit, shouldStop: { cancel.isCancelled }, audio: output)
                if !r.failures.isEmpty { throw ConversionError.notSaid }
            } else {
                if latin == nil { latin = try factory.latin.makeRenderer() }
                try latin?.render(run.text, cancel: cancel, output: output)
            }
        }
    }
}
