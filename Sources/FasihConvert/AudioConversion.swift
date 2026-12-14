import FasihEngine
import Foundation

/// Converts text to an audio file (Fasih 2.2's `convert.run`): several renderers speak the pieces at once, each piece
/// whole on one worker, and the pieces are written in order with a pause after each (longer after a paragraph). Pieces
/// finished ahead of the one to write wait in memory, a few at most: workers wait when they get too far ahead, so a
/// book never is held in memory, only its text.
public final class AudioConversion: @unchecked Sendable {
    public struct Progress: Equatable, Sendable {
        public var piecesDone: Int
        public var piecesTotal: Int
        /// The part of the text's characters written, 0...1.
        public var fraction: Double
        /// Seconds of audio written.
        public var audioSeconds: Double
        /// Seconds since the conversion started.
        public var elapsed: TimeInterval
        /// The seconds still to go, once a few pieces give a rate to go by.
        public var remaining: TimeInterval?
        /// Voices speaking at once.
        public var workers: Int
    }

    public struct Summary: Equatable, Sendable {
        public var audioSeconds: Double
        public var elapsed: TimeInterval
        public var workers: Int
        public var pieces: Int
    }

    public static let paragraphPause = 0.45
    public static let piecePause = 0.12
    /// How long a voice may go without sound in the middle of a piece before the conversion gives up (Fasih 2.2: 120 s).
    public var stallTimeout: TimeInterval = 120

    public let pieces: [TextPiece]
    public let factory: PieceRendererFactory
    public let workerCount: Int
    private let weights: [Int]
    private let totalWeight: Int

    private let cond = NSCondition()
    private var next = 0
    private var written = 0
    private var results: [Int: [Int16]] = [:]
    private var failure: Error?
    private var stopped = false
    private var cancelRequested = false
    private var tokens: [Int: CancelToken] = [:]
    private var activity: [Int: (piece: Int, last: Date)] = [:]
    private var running = 0
    private var started = 0
    private var startFailures = 0

    /// `workers`: at most this many voices at once (also at most the factory's `maximumWorkers` and the pieces).
    public init(pieces: [TextPiece], factory: PieceRendererFactory, workers: Int? = nil) {
        self.pieces = pieces
        self.factory = factory
        workerCount = max(1, min(workers ?? factory.maximumWorkers, factory.maximumWorkers, max(1, pieces.count)))
        weights = pieces.map { max(1, $0.text.unicodeScalars.count) }
        totalWeight = max(1, weights.reduce(0, +))
    }

    /// Text cut into pieces (`TextPieces`), after the line ends are made Unix ones.
    public convenience init(text: String, factory: PieceRendererFactory, workers: Int? = nil) {
        let unix = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        self.init(pieces: TextPieces.split(unix), factory: factory, workers: workers)
    }

    /// Stops the conversion: `run` throws `ConversionError.cancelled` soon after.
    public func cancel() {
        cond.lock()
        stopped = true
        cancelRequested = true
        tokens.values.forEach { $0.cancel() }
        cond.broadcast()
        cond.unlock()
    }

    public var isCancelled: Bool {
        cond.lock()
        defer { cond.unlock() }
        return cancelRequested
    }

    /// Converts the text into `writer` (which the caller then finishes, or abandons after an error), calling `progress`
    /// after each piece written. Blocks until done: call it on a thread of its own, not the main thread.
    public func run(into writer: AudioFileWriter, progress: (Progress) -> Void = { _ in }) throws -> Summary {
        guard !pieces.isEmpty else { throw ConversionError.noText }
        let start = Date()
        let maxAhead = workerCount * 2 + 2
        for w in 0..<workerCount {
            let t = Thread { [self] in work(w, maxAhead: maxAhead) }
            t.stackSize = 4 << 20
            t.qualityOfService = .userInitiated
            t.name = "Fasih conversion \(w + 1)"
            cond.lock()
            running += 1
            cond.unlock()
            t.start()
        }
        defer { finishWorkers() }

        var doneWeight = 0
        var firstWritten: (date: Date, weight: Int)?
        let ratePerSecond = Double(writer.sampleRate)
        for i in 0..<pieces.count {
            cond.lock()
            while results[i] == nil && failure == nil && !stopped {
                if running == 0 && failure == nil {
                    failure = ConversionError.voiceUnavailable
                    break
                }
                let now = Date()
                if let stalled = activity.values.first(where: { now.timeIntervalSince($0.last) > stallTimeout }) {
                    failure = ConversionError.voiceStopped(piece: stalled.piece + 1)
                    break
                }
                cond.wait(until: now.addingTimeInterval(0.25))
            }
            if let failure {
                cond.unlock()
                throw failure
            }
            guard let samples = results.removeValue(forKey: i), !stopped else {
                cond.unlock()
                throw ConversionError.cancelled
            }
            let activeWorkers = started
            cond.unlock()

            try samples.withUnsafeBufferPointer { try writer.write($0) }
            if !samples.isEmpty && i < pieces.count - 1 {
                let pause = pieces[i].endsParagraph ? Self.paragraphPause : Self.piecePause
                try writer.writeSilence(frames: Int(ratePerSecond * pause))
            }
            cond.lock()
            written = i + 1
            cond.broadcast()
            cond.unlock()

            doneWeight += weights[i]
            let now = Date()
            var remaining: TimeInterval?
            if let first = firstWritten {
                // the rate since the first piece, which also took the engines' start
                let rate = Double(doneWeight - first.weight) / max(0.001, now.timeIntervalSince(first.date))
                if i >= 2 && rate > 0 { remaining = Double(totalWeight - doneWeight) / rate }
            } else {
                firstWritten = (now, doneWeight)
            }
            progress(Progress(piecesDone: i + 1, piecesTotal: pieces.count, fraction: Double(doneWeight) / Double(totalWeight),
                              audioSeconds: writer.duration, elapsed: now.timeIntervalSince(start),
                              remaining: i == pieces.count - 1 ? 0 : remaining, workers: max(1, activeWorkers)))
        }
        guard writer.framesWritten > 0 else { throw ConversionError.noSpeech }
        return Summary(audioSeconds: writer.duration, elapsed: Date().timeIntervalSince(start), workers: started,
                       pieces: pieces.count)
    }

    /// Stops the workers and waits a little for them (a voice that hangs is left behind, as in Fasih 2.2).
    private func finishWorkers() {
        cond.lock()
        stopped = true
        tokens.values.forEach { $0.cancel() }
        cond.broadcast()
        let deadline = Date().addingTimeInterval(5)
        while running > 0 && Date() < deadline { cond.wait(until: deadline) }
        cond.unlock()
    }

    private func work(_ w: Int, maxAhead: Int) {
        defer {
            cond.lock()
            running -= 1
            tokens[w] = nil
            activity[w] = nil
            cond.broadcast()
            cond.unlock()
        }
        let renderer: PieceRenderer
        do {
            renderer = try factory.makeRenderer()
        } catch {
            cond.lock()
            startFailures += 1
            // the conversion goes on with the voices that started; it fails if none did
            if startFailures == workerCount && failure == nil { failure = error }
            cond.unlock()
            return
        }
        cond.lock()
        started += 1
        cond.unlock()
        while true {
            cond.lock()
            while !stopped && next < pieces.count && next - written >= maxAhead { cond.wait() }
            if stopped || next >= pieces.count {
                cond.unlock()
                return
            }
            let i = next
            next += 1
            let token = CancelToken()
            tokens[w] = token
            activity[w] = (i, Date())
            cond.unlock()

            var samples: [Int16] = []
            var reported = Date()
            do {
                try renderer.render(pieces[i].text, cancel: token) { chunk in
                    samples.append(contentsOf: chunk)
                    let now = Date()
                    if now.timeIntervalSince(reported) > 1 {
                        reported = now
                        cond.lock()
                        activity[w] = (i, now)
                        cond.unlock()
                    }
                }
            } catch {
                cond.lock()
                if failure == nil { failure = error }
                stopped = true
                cond.broadcast()
                cond.unlock()
                return
            }
            cond.lock()
            tokens[w] = nil
            activity[w] = nil
            if !token.isCancelled { results[i] = samples }
            cond.broadcast()
            cond.unlock()
        }
    }
}
