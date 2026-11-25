import AVFoundation
import FasihEngine
import FasihKit
import os

/// Fasih as a system voice: VoiceOver, Spoken Content and AVSpeechSynthesizer send it SSML
/// and pull 24 kHz mono audio from its render block.
public final class FasihSynthAudioUnit: AVSpeechSynthesisProviderAudioUnit {
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private var outputBus: AUAudioUnitBus!
    private var busses: AUAudioUnitBusArray!
    private let log = Logger(subsystem: "com.abdulmajeedalmarzoqi.fasih", category: "synth")

    /// The request being spoken: its audio queue, and the request for reporting bookmarks.
    private struct Current {
        var queue: AudioQueue?
        var request: AVSpeechSynthesisProviderRequest?
    }
    private let current = OSAllocatedUnfairLock(initialState: Current())
    private var nextID: UInt64 = 0

    public override init(componentDescription: AudioComponentDescription,
                         options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        outputBus = try AUAudioUnitBus(format: format)
        busses = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        // Load the text pipeline, the engine and the voice about to speak now, so the first
        // utterance is not delayed.
        SynthesisHost.shared.preload(voice: UserDefaults.standard.string(forKey: "lastVoice"))
    }

    public override var outputBusses: AUAudioUnitBusArray { busses }

    public override var speechVoices: [AVSpeechSynthesisProviderVoice] {
        get {
            let settings = SettingsStore.shared.current
            let voices = SystemVoices.providerVoices(readOtherLanguages: settings.readOtherLanguages)
            log.notice("speechVoices -> \(voices.count)")
            return voices
        }
        set {}
    }

    public override func synthesizeSpeechRequest(_ request: AVSpeechSynthesisProviderRequest) {
        nextID &+= 1
        let queue = AudioQueue(id: nextID)
        current.withLock { $0 = Current(queue: queue, request: request) }
        let sequence = SSMLReader.read(request.ssmlRepresentation)
        let voice = SystemVoices.voice(forIdentifier: request.voice.identifier)
        let name = voice?.name ?? SettingsStore.shared.current.voice
        SynthesisHost.shared.speak(sequence, voice: name, forSystem: true, sink: queue) { _ in queue.finish() }
        if UserDefaults.standard.string(forKey: "lastVoice") != name {
            UserDefaults.standard.set(name, forKey: "lastVoice")
        }
    }

    public override func cancelSpeechRequest() {
        current.withLock { $0 = Current() }
        SynthesisHost.shared.cancel()
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        let current = self.current
        return { [weak self] actionFlags, _, frameCount, _, outputData, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(outputData)
            guard let raw = buffers[0].mData else { return noErr }
            let out = raw.assumingMemoryBound(to: Float.self)
            let frames = Int(frameCount)
            let (queue, request) = current.withLock { ($0.queue, $0.request) }
            var n = 0
            var complete = true
            if let queue {
                // The system pulls speech faster than real time, so silence handed back is
                // queued in front of the voice. Wait briefly for real samples instead of
                // padding: fill the whole request unless the utterance has ended.
                let deadline = DispatchTime.now().uptimeNanoseconds + 400_000_000
                while true {
                    let r = queue.read(into: out + n, count: frames - n)
                    n += r.frames
                    complete = r.complete
                    if n == frames || complete || DispatchTime.now().uptimeNanoseconds > deadline { break }
                    usleep(500)
                }
                // bookmarks are known before their audio: report them with their position
                let marks = queue.takeMarks()
                if !marks.isEmpty, let request, let report = self?.speechSynthesisOutputMetadataBlock {
                    report(marks.map { AVSpeechSynthesisMarker(bookmarkName: $0.name, atByteSampleOffset: $0.frame * 4) }, request)
                }
            }
            if n < frames { (out + n).update(repeating: 0, count: frames - n) }
            buffers[0].mDataByteSize = UInt32(frames * MemoryLayout<Float>.size)
            if complete && n == 0 {
                actionFlags.pointee = .offlineUnitRenderAction_Complete
            }
            return noErr
        }
    }
}
