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
    /// AUInternalRenderBlock may receive a null mData. In that case the host
    /// borrows this storage until the next render or deallocateRenderResources.
    private var renderStorage: AVAudioPCMBuffer?

    /// The request being spoken: its audio queue, and the request for reporting bookmarks.
    private struct Current {
        var id: UInt64 = 0
        var queue: AudioQueue?
        var request: AVSpeechSynthesisProviderRequest?
    }
    private let current = OSAllocatedUnfairLock(initialState: Current())
    /// The answer to the app's request for this extension's diagnostics (`DiagnosticsExchange`), and until when it is
    /// given (uptime, nanoseconds): only by the instance the app made to ask, for a few seconds (the system may read
    /// the state itself between the request and the app's read); the system's own hosts only ever get the unit's state.
    private let diagnosticsReply = OSAllocatedUnfairLock<(lines: [String], until: UInt64)?>(initialState: nil)

    public override init(componentDescription: AudioComponentDescription,
                         options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        outputBus = try AUAudioUnitBus(format: format)
        busses = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        _ = Self.processStarted
        Diagnostics.log(.speech, "audio unit created; \(ProcessMemory.summary)")
        // Load the text pipeline, the engine and the voice about to speak now, so the first
        // utterance is not delayed.
        SynthesisHost.shared.preload(voice: UserDefaults.standard.string(forKey: "lastVoice"))
    }

    /// Once per process (the system makes several audio units at once in it), always: how often
    /// the system starts the extension again, after ending it for its memory, says as much as a
    /// jetsam report.
    private static let processStarted: Void = {
        Diagnostics.always(.system, "speech extension started: \(Diagnostics.versions); \(ProcessMemory.summary)")
        Diagnostics.log(.system, "settings: \(Diagnostics.settingsSummary(SettingsStore.shared.current))")
        Diagnostics.log(.voices, "voices: \(Diagnostics.voicesSummary())")
        Diagnostics.watchMemoryPressure { event in
            if event.contains(.critical) { SynthesisHost.shared.releaseEngine(reason: "critical memory pressure") }
        }
        // lines past 14 days dropped from this extension's diagnostics (on iOS, its own file)
        DispatchQueue.global(qos: .utility).async { DiagnosticsFile.shared.prepare(create: false) }
    }()

    /// The unit's state, and on iOS the app's way to this extension's diagnostics, which the sandbox keeps out of the
    /// App Group: the app sets a request (read, or delete) and reads the answer back (`DiagnosticsExchange`). Read on
    /// the extension's connection, never on the render thread.
    public override var fullState: [String: Any]? {
        get {
            let now = DispatchTime.now().uptimeNanoseconds
            if let lines = diagnosticsReply.withLock({ reply -> [String]? in
                guard let r = reply, now < r.until else {
                    reply = nil
                    return nil
                }
                return r.lines
            }) {
                return DiagnosticsExchange.reply(super.fullState, lines: lines)
            }
            return super.fullState
        }
        set {
            guard let request = DiagnosticsExchange.request(in: newValue) else {
                diagnosticsReply.withLock { $0 = nil }
                super.fullState = newValue
                return
            }
            let lines: [String]
            switch request {
            case .read:
                lines = DiagnosticsFile.shared.lines()
            case .delete:
                DiagnosticsFile.shared.clear()
                lines = []
            }
            let until = DispatchTime.now().uptimeNanoseconds + 10_000_000_000
            diagnosticsReply.withLock { $0 = (lines, until) }
        }
    }

    public override var outputBusses: AUAudioUnitBusArray { busses }

    public override func allocateRenderResources() throws {
        guard let storage = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maximumFramesToRender) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FailedInitialization))
        }
        try super.allocateRenderResources()
        renderStorage = storage
    }

    public override func deallocateRenderResources() {
        cancelSpeechRequest()
        renderStorage = nil
        super.deallocateRenderResources()
    }

    deinit { current.withLock { $0.queue }?.cancel() }

    /// Only the format this unit renders (24 kHz mono float): a host that wants another one
    /// converts it, instead of playing these samples at the wrong speed.
    public override func shouldChange(to format: AVAudioFormat, for bus: AUAudioUnitBus) -> Bool {
        format.sampleRate == self.format.sampleRate && format.channelCount == self.format.channelCount
            && format.commonFormat == self.format.commonFormat && format.isInterleaved == self.format.isInterleaved
    }

    public override var speechVoices: [AVSpeechSynthesisProviderVoice] {
        get {
            let voices = SystemVoices.providerVoices()
            Diagnostics.always(.system, "the system asked for the voices: \(voices.count)")
            return voices
        }
        set {}
    }

    public override func synthesizeSpeechRequest(_ request: AVSpeechSynthesisProviderRequest) {
        // Reserve the request before parsing. A swipe may cancel it, or start
        // another request, while a long document's SSML is being prepared.
        let (id, previous) = current.withLock { c -> (UInt64, AudioQueue?) in
            let previous = c.queue
            c = Current(id: c.id &+ 1, request: request)
            return (c.id, previous)
        }
        previous?.cancel()
        let sequence = SSMLReader.read(request.ssmlRepresentation)
        // the words of the request's text are found as they are spoken, for the markers
        let queue = AudioQueue(id: id, request: sequence, maxBufferedFrames: 4 * 24_000)
        queue.diagnostics = Diagnostics.isOn
        guard current.withLock({ c in
            guard c.id == id, c.request === request else { return false }
            c.queue = queue
            return true
        }) else { return }
        #if DEBUG
        DebugLog.request(ssml: request.ssmlRepresentation, text: sequence.sourceText, unit: self, queue: queue)
        #endif
        // the voice the system chose: one of Fasih's Arabic voices, or one of another language
        // (Bdl, Elise, a catalogue voice) chosen for its language in VoiceOver's rotor
        let name = SystemVoices.engineVoice(forIdentifier: request.voice.identifier) ?? SettingsStore.shared.current.voice
        // what was asked for, never what it says: the voice, the request's shape, the unit's set-up, memory
        Diagnostics.log(if: queue.diagnostics, .speech, "request #\(id): voice \(Diagnostics.voice(name)) "
            + "(\(request.voice.identifier)); \(Diagnostics.shape(of: sequence, ssml: request.ssmlRepresentation)); "
            + "offline \(isRenderingOffline), max frames \(maximumFramesToRender); \(ProcessMemory.summary)")
        SynthesisHost.shared.speak(sequence, voice: name, forSystem: true, sink: queue) { _ in queue.finish() }
        if current.withLock({ $0.queue === queue }), UserDefaults.standard.string(forKey: "lastVoice") != name {
            UserDefaults.standard.set(name, forKey: "lastVoice")
        }
    }

    public override func cancelSpeechRequest() {
        let cancelled = current.withLock { c -> AudioQueue? in
            let q = c.queue
            c = Current(id: c.id)
            return q
        }
        cancelled?.cancel()
        if let q = cancelled, q.diagnostics, q.claimSummary(), let summary = q.takeSummary("cancelled") {
            Diagnostics.log(if: true, .speech, summary)
        }
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        let current = self.current
        return { [weak self] actionFlags, _, frameCount, bus, outputData, _, _ in
            guard let self else { return kAudioUnitErr_Uninitialized }
            guard bus == 0 else { return kAudioUnitErr_InvalidElement }
            guard frameCount <= self.maximumFramesToRender else { return kAudioUnitErr_TooManyFramesToProcess }
            let buffers = UnsafeMutableAudioBufferListPointer(outputData)
            guard !buffers.isEmpty else { return kAudioUnitErr_InvalidParameter }
            let frames = Int(frameCount)
            let out: UnsafeMutablePointer<Float>
            if let raw = buffers[0].mData {
                out = raw.assumingMemoryBound(to: Float.self)
            } else {
                guard let storage = self.renderStorage, storage.frameCapacity >= frameCount,
                      let data = storage.floatChannelData?[0] else { return kAudioUnitErr_Uninitialized }
                out = data
                buffers[0].mData = UnsafeMutableRawPointer(data)
            }
            let (queue, request) = current.withLock { ($0.queue, $0.request) }
            var n = 0
            var complete = request == nil
            if let queue {
                // The system pulls speech faster than real time, so silence handed back is
                // queued in front of the voice: in the middle of a request it is a cut in the
                // speech, heard even when the next sentence was ready in time for playback. So
                // the unit waits for real samples and fills the whole buffer unless the request
                // has ended, as Apple's documentation allows when the host renders offline
                // (`isRenderingOffline`, which the speech system sets: "allowing itself to block
                // at render time if data being generated on secondary work threads is not ready
                // in time"); a real-time host is never held up. A cancelled request stops
                // waiting at once, and a long limit keeps an engine that never answers from
                // holding the system.
                let wait: UInt64 = self.isRenderingOffline ? 5_000_000_000 : 0
                let deadline = DispatchTime.now().uptimeNanoseconds + wait
                var polls = 0
                let renderStart = DispatchTime.now().uptimeNanoseconds
                while true {
                    let r = queue.read(into: out + n, count: frames - n)
                    n += r.frames
                    complete = r.complete
                    if n == frames || complete || wait == 0 || DispatchTime.now().uptimeNanoseconds >= deadline { break }
                    polls += 1
                    // cancelled, or replaced by the next request: this one is over
                    if polls % 8 == 0 && current.withLock({ $0.queue !== queue }) {
                        complete = true
                        break
                    }
                    usleep(500)
                }
                let active = current.withLock { $0.queue === queue }
                if !active {
                    n = 0    // disregard samples read before the swipe
                    complete = true
                }
                if queue.diagnostics {
                    queue.noteRender(asked: frames, given: n, waited: DispatchTime.now().uptimeNanoseconds - renderStart)
                    // the summary is made and written off this thread, once per request
                    if complete, queue.claimSummary() {
                        let how = queue.isFinished ? "finished" : "replaced"
                        DispatchQueue.global(qos: .utility).async {
                            if let summary = queue.takeSummary(how) { Diagnostics.log(if: true, .speech, summary) }
                        }
                    }
                }
                // markers are known before their audio: report them with their position (the
                // system times word highlighting by them, and may hold speech back for them)
                let markers = queue.takeMarkers()
                if active, !markers.isEmpty, let request, let report = self.speechSynthesisOutputMetadataBlock {
                    report(markers.map(Self.systemMarker), request)
                }
            }
            if n < frames { (out + n).update(repeating: 0, count: frames - n) }
            buffers[0].mDataByteSize = UInt32(frames * MemoryLayout<Float>.size)
            // the request ends with its last audio, as Apple's sample synthesizer does, not with
            // a buffer of silence after it (which delayed what is said next)
            if complete {
                actionFlags.pointee.insert(.offlineUnitRenderAction_Complete)
            }
            return noErr
        }
    }

    /// A marker as the system takes it: its offset in bytes of this unit's audio (32-bit float,
    /// mono) from the start of the request.
    static func systemMarker(_ m: AudioQueue.Marker) -> AVSpeechSynthesisMarker {
        let offset = m.frame * MemoryLayout<Float>.size
        switch m.kind {
        case .bookmark(let name): return AVSpeechSynthesisMarker(bookmarkName: name, atByteSampleOffset: offset)
        case .word(let r): return AVSpeechSynthesisMarker(wordRange: r, atByteSampleOffset: offset)
        case .sentence(let r): return AVSpeechSynthesisMarker(sentenceRange: r, atByteSampleOffset: offset)
        case .paragraph(let r): return AVSpeechSynthesisMarker(paragraphRange: r, atByteSampleOffset: offset)
        }
    }
}

#if DEBUG
/// Development check: what the system sent and how it set this unit up, handed back to the
/// app's self-test as bookmarks at the start of the request (the extension cannot write to the
/// App Group).
enum DebugLog {
    static func request(ssml: String, text: String, unit: AUAudioUnit, queue: AudioQueue) {
        let bus = unit.outputBusses[0].format
        queue.mark("debug-ssml:" + ssml)
        queue.mark("debug-text:" + text)
        queue.mark("debug-unit:offline \(unit.isRenderingOffline), max frames \(unit.maximumFramesToRender), "
                   + "\(bus.sampleRate) Hz \(bus.channelCount) ch format \(bus.commonFormat.rawValue), allocated \(unit.renderResourcesAllocated)")
        queue.mark("debug-mem:" + memory())
    }

    /// This process's memory as the system counts it against the extension's limit, before this
    /// request: the footprint now, its peak, and how much more it may use (`os_proc_available_memory`).
    static func memory() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return "unknown" }
        let mb = { (b: UInt64) in String(format: "%.0f", Double(b) / 1_048_576) }
        #if os(iOS)
        let available = mb(UInt64(os_proc_available_memory()))
        #else
        let available = "-"
        #endif
        return "footprint \(mb(info.phys_footprint)) MB, peak \(mb(UInt64(max(0, info.ledger_phys_footprint_peak)))) MB, available \(available) MB"
    }
}
#endif
