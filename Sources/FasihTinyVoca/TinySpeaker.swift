import Foundation
import CTinyVoca
import FasihPhonon

public enum TinyError: Error { case missing, invalidModel, synthesis, badDownload }

/// One session per open model. Multiple voices can share its weights. During inference ORT is
/// interrupted from outside the run so rapid VoiceOver navigation need not wait for an entire sentence.
public final class TinySpeaker: @unchecked Sendable {
    private let handle: OpaquePointer
    private let lock = NSLock()
    public let model: TinyModel
    private let shortAudio = NSCache<NSString, NSData>()

    public init(model: TinyModel, file: URL, threads: Int = 3) throws {
        guard let session = ftiny_open(file.path, Int32(clamping: threads)) else { throw TinyError.invalidModel }
        handle = session
        self.model = model
        shortAudio.totalCostLimit = 4 * 1024 * 1024
        shortAudio.countLimit = 96
    }
    deinit { ftiny_close(handle) }
    public func stop() { ftiny_stop(handle) }

    static func speed(_ tempo: Float) -> Float {
        if tempo <= 1 { return max(0.75, tempo) }
        return 1 + 0.4 * max(0, min(1, (tempo - 2.4) / 0.6))
    }

    public func speak(
        _ text: String, speaker: TinyModel.Voice, reading: TinyReading,
        rate: Int, pitch: Int, volume: Int, rateBoost: Bool, ends: Bool,
        calibrationOnly: PhononRequest? = nil, shouldStop: () -> Bool, audio: (UnsafeBufferPointer<Int16>) -> Void
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        if shouldStop() { return }
        let key =
            calibrationOnly == nil && text.utf8.count <= 120
            ? "\(speaker.n)/\(rate)/\(pitch)/\(volume)/\(rateBoost)/\(ends)/\(reading)/\(text)" as NSString : nil
        if let key, let cached = shortAudio.object(forKey: key) {
            (cached as Data).withUnsafeBytes { audio($0.bindMemory(to: Int16.self)) }
            return
        }
        let inputs = TinyText(model, reading).inputs(text, ends: ends)
        var params =
            calibrationOnly
            ?? PhononProsody.request(
                rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                calibration: speaker.cal ?? .neutral)
        let speed = Self.speed(params.tempo)
        let shift = model.no_pitch == true ? 0 : log(params.pitch)
        if model.no_pitch != true { params.pitch = 1 }
        params.tempo /= speed
        let range = Float(max(0, min(200, reading.liveliness))) / 100
        let chain = PhononChain()
        chain.hold = false
        var cache = Data()
        for input in inputs {
            if shouldStop() { return }
            var length = 0
            let pcm = withoutActuallyEscaping(shouldStop) { stop in
                let monitor = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
                let ended = DispatchSemaphore(value: 0)
                monitor.schedule(deadline: .now() + .milliseconds(12), repeating: .milliseconds(12))
                monitor.setEventHandler { [self] in if stop() { self.stop() } }
                monitor.setCancelHandler { ended.signal() }
                monitor.resume()
                defer { monitor.cancel(); ended.wait() }
                return ftiny_run(
                    handle, input.ids, input.stress, Int64(input.ids.count), speaker.n, speed, shift, range, &length)
            }
            defer { free(pcm) }
            if shouldStop() { return }
            guard let pcm, length > 0 else { throw TinyError.synthesis }
            let end = try chain.run(
                text, request: params, shouldStop: shouldStop,
                frames: { _, frame in
                    var i = 0
                    while i < length {
                        let n = min(1920, length - i)
                        if !frame(.init(start: pcm + i, count: n)) { return .stopped }
                        i += n
                    }
                    return .done
                },
                audio: { block in
                    if shouldStop() { return false }
                    audio(block)
                    if key != nil { cache.append(contentsOf: UnsafeRawBufferPointer(block)) }
                    return true
                })
            if end == .stopped || shouldStop() { return }
            if end == .silent { throw TinyError.synthesis }
        }
        if let key, !cache.isEmpty, cache.count < 512 * 1024 {
            shortAudio.setObject(cache as NSData, forKey: key, cost: cache.count)
        }
    }
}
