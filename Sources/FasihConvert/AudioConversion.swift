import FasihEngine
import FasihText
import Foundation

/// Converts text to an audio file (Fasih 2.2's `convert.run`): several renderers speak the pieces at once, each piece
/// whole on one worker, and the pieces are written in order with the pause chosen after each (`Pauses`, Fasih 2.22),
/// none after the last. Pieces finished ahead of the one to write wait in memory, a few at most: workers wait when they
/// get too far ahead, so a book never is held in memory, only its text.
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

    /// The silence between sentences and between paragraphs (Fasih 2.22): nil leaves the pauses the voice makes when it
    /// speaks (its own silence at the end of a sentence, nothing added); a number of milliseconds is the whole silence
    /// heard there: the voice's own trailing silence is trimmed and exactly that much is put in its place. With a pause
    /// between sentences, each sentence is spoken on its own (cut where the voice cuts a text, `Segmentation.sentences`,
    /// so it is diacritized as when it is read aloud).
    public struct Pauses: Equatable, Codable, Sendable {
        public var sentence: Int?
        public var paragraph: Int?

        public init(sentence: Int?, paragraph: Int?) {
            self.sentence = sentence
            self.paragraph = paragraph
        }

        /// `PAUSE_CHOICES`, in milliseconds (nil: the voice's own).
        public static let choices: [Int?] = [nil, 100, 200, 300, 400, 500, 600, 750, 1000, 1500, 2000, 3000]
        /// `SENTENCE_PAUSE_MS`, `PARAGRAPH_PAUSE_MS`.
        public static let standard = Pauses(sentence: nil, paragraph: 600)
        /// The voice's own pauses everywhere.
        public static let voice = Pauses(sentence: nil, paragraph: nil)

        /// A saved choice that is one of `choices`, else the standard one (`_pause_setting`).
        public var valid: Pauses {
            Pauses(sentence: Self.choices.contains(sentence) ? sentence : Self.standard.sentence,
                   paragraph: Self.choices.contains(paragraph) ? paragraph : Self.standard.paragraph)
        }
    }

    /// `QUIET`: samples this close to zero at the end of a piece are its silence (about -50 dB).
    static let quiet: Int16 = 96
    /// `KEEP_MS`: kept of that silence, so the voice's last sound fades out as it does when it speaks.
    static let keptMilliseconds = 20

    /// `trim_tail`: the samples without the silence after the voice's last sound, but for 20 ms of it.
    public static func trimTail(_ samples: [Int16], sampleRate: Int) -> [Int16] {
        var n = samples.count
        while n > 0 && samples[n - 1] >= -quiet && samples[n - 1] <= quiet { n -= 1 }
        if n == 0 { return [] }
        let keep = min(samples.count - n, sampleRate * keptMilliseconds / 1000)
        return Array(samples[0..<(n + keep)])
    }

    /// `by_sentence`: each piece cut into its sentences; the last one keeps the piece's end of paragraph.
    public static func bySentence(_ pieces: [TextPiece], split: (String) -> [String] = { Segmentation.sentences($0) }) -> [TextPiece] {
        var out: [TextPiece] = []
        for piece in pieces {
            var parts = split(piece.text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if parts.isEmpty { parts = [piece.text] }
            for (k, p) in parts.enumerated() {
                out.append(TextPiece(p, endsParagraph: piece.endsParagraph && k == parts.count - 1))
            }
        }
        return out
    }
    /// How long a voice may go without sound in the middle of a piece before the conversion gives up (Fasih 2.2: 120 s).
    public var stallTimeout: TimeInterval = 120

    public let pieces: [TextPiece]
    public let factory: PieceRendererFactory
    public let pauses: Pauses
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
    /// `pauses`: what comes between the pieces (with a pause between sentences, cut them first: `bySentence`).
    public init(pieces: [TextPiece], factory: PieceRendererFactory, workers: Int? = nil, pauses: Pauses = .standard) {
        self.pieces = pieces
        self.factory = factory
        self.pauses = pauses
        workerCount = max(1, min(workers ?? factory.maximumWorkers, factory.maximumWorkers, max(1, pieces.count)))
        weights = pieces.map { max(1, $0.text.unicodeScalars.count) }
        totalWeight = max(1, weights.reduce(0, +))
    }

    /// Text cut into pieces (`TextPieces`), after the line ends are made Unix ones; into sentences when there is a pause
    /// between them, a sentence longer than `pieceLimit` cut further as the voice cuts it when it reads (2.23: the
    /// user's "Longest piece of a sentence"; 0: whole sentences).
    public convenience init(text: String, factory: PieceRendererFactory, workers: Int? = nil, pauses: Pauses = .standard,
                            pieceLimit: Int = Segmentation.defaultPieceLimit) {
        let unix = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let pieces = TextPieces.split(unix)
        let split: (String) -> [String] = { Segmentation.sentences($0, limit: pieceLimit) }
        self.init(pieces: pauses.sentence == nil ? pieces : Self.bySentence(pieces, split: split), factory: factory,
                  workers: workers, pauses: pauses)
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
        // when this loop last looked at the workers: it looks every quarter second while it waits
        var lastLook = Date()
        for i in 0..<pieces.count {
            cond.lock()
            while results[i] == nil && failure == nil && !stopped {
                if running == 0 && failure == nil {
                    failure = ConversionError.voiceUnavailable
                    break
                }
                let now = Date()
                // a longer gap: the app was suspended (iOS) or the Mac slept, and the voices with it. They didn't
                // stop: their time starts again now, so a conversion goes on when the app is opened again
                if now.timeIntervalSince(lastLook) > 5 {
                    for w in activity.keys { activity[w]?.last = now }
                }
                lastLook = now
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

            // 2.22: the pause chosen in place of the voice's own trailing silence, or the piece as the voice ended it
            let pause = pieces[i].endsParagraph ? pauses.paragraph : pauses.sentence
            let sound = pause == nil ? samples : Self.trimTail(samples, sampleRate: writer.sampleRate)
            try sound.withUnsafeBufferPointer { try writer.write($0) }
            if let pause, pause > 0, !samples.isEmpty && i < pieces.count - 1 {
                try writer.writeSilence(frames: Int(ratePerSecond * Double(pause) / 1000))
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
