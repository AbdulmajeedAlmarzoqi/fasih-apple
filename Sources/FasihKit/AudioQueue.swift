import FasihEngine
import Foundation

/// The speech of one request between the engine (writing on the speech queue) and the
/// audio unit's render block (reading on the system's audio thread): float samples, the
/// markers (bookmarks, and the words, sentences and paragraphs of the request's text) with the
/// frame each one is reached at, and whether the request has ended.
///
/// The lock is only ever held for a copy, never while computing or allocating on the
/// reading side, so the render block does not wait on the engine.
public final class AudioQueue: SpeechSink, @unchecked Sendable {
    /// The lock, at an address of its own: an os_unfair_lock must not move, which a stored
    /// property passed with & does not promise.
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var samples: [Float] = []
    private var readIndex = 0
    private var framesRead = 0
    private var framesWritten = 0
    private var markers: [Marker] = []
    private var finished = false
    public let id: UInt64
    /// Whether detailed diagnostics are on for this request (read once, when it starts).
    public var diagnostics = false
    /// When the request started (uptime, nanoseconds).
    public let createdAt = DispatchTime.now().uptimeNanoseconds
    // timing, for detailed diagnostics: when the engine wrote its first audio, when the system was
    // given its first frame, the render calls, the longest a call waited, silence given for a late request
    private var firstWriteAt: UInt64 = 0
    private var firstReadAt: UInt64 = 0
    private var renderCalls = 0
    private var longestWait: UInt64 = 0
    private var paddedFrames = 0
    private var summarized = false
    private var summaryClaimed = false
    /// Finds the spoken words in the request's text (used on the engine's side only).
    private let aligner: WordAligner?
    /// Turns a range of the request's text into one of its SSML, as the system takes them.
    private let toSSML: (NSRange) -> NSRange

    /// A point of the speech the system is told about, at the frame it is reached.
    public struct Marker: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case bookmark(String)
            case word(NSRange)
            case sentence(NSRange)
            case paragraph(NSRange)
        }
        public let kind: Kind
        public let frame: Int
    }

    /// `request`: what the system asked for, read from its SSML; its words, sentences and
    /// paragraphs are reported (with no request, only bookmarks).
    public init(id: UInt64, request: SpeechSequence? = nil) {
        self.id = id
        let text = request?.sourceText ?? ""
        aligner = text.isEmpty ? nil : WordAligner(text: text)
        toSSML = { request?.ssmlRange(of: $0) ?? $0 }
        samples.reserveCapacity(24000 * 4)
    }

    deinit {
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    // MARK: SpeechSink (engine side)

    public func write(_ pcm: [Int16]) {
        var f = [Float](repeating: 0, count: pcm.count)
        for i in pcm.indices { f[i] = Float(pcm[i]) / 32768 }
        os_unfair_lock_lock(lock)
        // drop what has been read, now and then, so the array does not grow forever
        if readIndex > 48000 && readIndex > samples.count / 2 {
            samples.removeFirst(readIndex)
            readIndex = 0
        }
        samples.append(contentsOf: f)
        framesWritten += pcm.count
        if firstWriteAt == 0 { firstWriteAt = DispatchTime.now().uptimeNanoseconds }
        os_unfair_lock_unlock(lock)
    }

    public func mark(_ name: String) {
        os_unfair_lock_lock(lock)
        markers.append(Marker(kind: .bookmark(name), frame: framesWritten))
        os_unfair_lock_unlock(lock)
    }

    public func word(_ text: String, atFrame frame: Int) {
        guard let events = aligner?.events(forSpoken: text), !events.isEmpty else { return }
        let found = events.map { e -> Marker in
            switch e {
            case .paragraph(let r): Marker(kind: .paragraph(toSSML(r)), frame: frame)
            case .sentence(let r): Marker(kind: .sentence(toSSML(r)), frame: frame)
            case .word(let r): Marker(kind: .word(toSSML(r)), frame: frame)
            }
        }
        os_unfair_lock_lock(lock)
        markers += found
        os_unfair_lock_unlock(lock)
    }

    /// No more speech will come.
    public func finish() {
        os_unfair_lock_lock(lock)
        finished = true
        os_unfair_lock_unlock(lock)
    }

    // MARK: render side

    /// Copies up to `count` frames; returns how many, and whether the request is complete
    /// (finished and everything read).
    public func read(into out: UnsafeMutablePointer<Float>, count: Int) -> (frames: Int, complete: Bool) {
        os_unfair_lock_lock(lock)
        let n = min(count, samples.count - readIndex)
        if n > 0 {
            samples.withUnsafeBufferPointer { b in
                out.update(from: b.baseAddress! + readIndex, count: n)
            }
            readIndex += n
            framesRead += n
        }
        let complete = finished && readIndex >= samples.count
        os_unfair_lock_unlock(lock)
        return (n, complete)
    }

    /// The markers found so far (they are reported before their audio plays, with their
    /// position, as the system expects: word highlighting is timed by them).
    public func takeMarkers() -> [Marker] {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        if markers.isEmpty { return [] }
        let m = markers
        markers = []
        return m
    }

    /// One render call, for detailed diagnostics: the frames asked for and given, and how long it waited.
    public func noteRender(asked: Int, given: Int, waited: UInt64) {
        os_unfair_lock_lock(lock)
        renderCalls += 1
        if given > 0 && firstReadAt == 0 { firstReadAt = DispatchTime.now().uptimeNanoseconds }
        if waited > longestWait { longestWait = waited }
        if given < asked && !finished { paddedFrames += asked - given }
        os_unfair_lock_unlock(lock)
    }

    /// True the first time only: whoever gets it writes the request's summary (the render thread hands it to another).
    public func claimSummary() -> Bool {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        if summaryClaimed { return false }
        summaryClaimed = true
        return true
    }

    /// The request's timing in one line, once (nil after the first time).
    public func takeSummary(_ how: String) -> String? {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        if summarized { return nil }
        summarized = true
        let ms = { (t: UInt64) -> String in t == 0 ? "-" : String((t - self.createdAt) / 1_000_000) }
        return "request #\(id) \(how): engine's first audio after \(ms(firstWriteAt)) ms, system's after \(ms(firstReadAt)) ms, "
            + "\(framesRead) frames (\(String(format: "%.2f", Double(framesRead) / 24000)) s) in \(renderCalls) render calls, "
            + "longest wait \(longestWait / 1_000_000) ms, silence for late audio \(paddedFrames) frames, "
            + "\(markers.count) markers left, ended after \((DispatchTime.now().uptimeNanoseconds - createdAt) / 1_000_000) ms"
    }

    /// Frames the system has read so far.
    public var framesDelivered: Int {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return framesRead
    }

    public var isFinished: Bool {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return finished
    }
}
