import FasihKit
import FasihNeural

/// Convert a neural voice with the same routing and prosody as interactive speech.
/// The selected store and vocoder belong to this conversion. Each worker opens its own
/// neural sessions and shares the conversion's Phonon and Tiny-voca providers.
public final class NeuralRendererFactory: PieceRendererFactory, @unchecked Sendable {
    public let voice: ConversionVoice
    private let store: NeuralStore
    private let vocoder: NeuralItem
    private let sound: NeuralSound
    private let factory: EngineRendererFactory
    let english: (model: NeuralItem, speaker: Int)?

    public init(voice: ConversionVoice, settings: FasihSettings,
                store: NeuralStore = NeuralStore(folder: FasihPaths.shared.neuralVoices),
                vocoder: String? = nil, phonon: ConversionPhononVoices? = nil) throws {
        guard let main = store.voice(voice.voice), main.language == "ar",
              let voc = store.vocoder(preferring: vocoder ?? settings.neuralVocoder) else {
            throw ConversionError.voiceUnavailable
        }
        self.voice = voice
        self.store = store
        self.vocoder = voc
        sound = settings.forFile.neuralSound
        if let sec = voice.secondaryVoice, let en = store.voice(sec), en.model.isEnglish {
            english = (en.model, en.speaker)
        } else {
            english = nil
        }
        factory = EngineRendererFactory(voice: voice, settings: settings, phonon: phonon)
    }

    public var sampleRate: Int { factory.sampleRate }
    public var maximumWorkers: Int { factory.maximumWorkers }
    public var fallback: (voice: String, standIn: String)? { factory.fallback }

    public func makeRenderer() throws -> PieceRenderer {
        let id = vocoder.id, sound = sound
        let host = NeuralHost(store: store, vocoder: { id }, sound: { sound }, skipsFailedPieces: false)
        do {
            // Preserve the conversion contract: fail immediately when the chosen model cannot open.
            try host.start(voice.voice)
            if english != nil, let secondary = voice.secondaryVoice { try host.start(secondary) }
        } catch {
            throw ConversionError.voiceUnavailable
        }
        return try factory.makeRenderer(neural: host)
    }
}
