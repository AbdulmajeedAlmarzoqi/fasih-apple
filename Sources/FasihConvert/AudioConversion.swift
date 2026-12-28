import FasihEngine
import FasihKit
import FasihText
import Foundation

/// Converts text to an audio file (Fasih 2.2's `convert.run`): several renderers speak the pieces at once, each piece
/// whole on one worker, and the pieces are written in order with the pause chosen after each (`Pauses`, Fasih 2.22),
/// none after the last. Pieces finished ahead of the one to write wait in memory, a few at most: workers wait when they
/// get too far ahead, so a book never is held in memory, only its text.
///
/// 3.0: one bad sentence never loses a book. A piece the voice cannot say is tried once more, then sentence by sentence;
/// what still cannot be said is left out, half a second of silence in its place, and told (`Summary.missing`). And a
/// conversion that stopped goes on where it stopped (`journal`).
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
        /// The pieces taken from the journal of a conversion that stopped (3.0).
        public var resumed = 0
        /// The sentences the voice could not say, left out (3.0).
        public var missing: [String] = []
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

    /// The silence in place of a piece, or a sentence of it, that could not be said (3.0, `run`'s 500 ms).
    static let missingMilliseconds = 500
    /// Pieces in a row that cannot be said before the voice is taken as broken, and the conversion stopped with its error:
    /// a file of silence is no one's wish, and the journal keeps what was said before them.
    static let mostMissingInARow = 20

    /// How long a voice may go without sound in the middle of a piece before it is stopped and the piece tried again
    /// (Fasih 2.2: 120 s).
    public var stallTimeout: TimeInterval = 120
    /// How long a voice so stopped is given to come back before the conversion gives up.
    var stallGrace: TimeInterval = 10
    /// 3.0: where each finished piece is kept, so this conversion can go on if it stops: the pieces it holds already (of
    /// the same text and settings, `ConversionJournal.key`) are written from it, and only the rest is spoken. Set it
    /// before `run`; the caller removes it once the file is complete.
    public var journal: ConversionJournal?

    public let pieces: [TextPiece]
    public let factory: PieceRendererFactory
    public let pauses: Pauses
    public let workerCount: Int
    private let weights: [Int]
    private let totalWeight: Int

    private let cond = NSCondition()
    private var next = 0
    private var written = 0
    private var results: [Int: Spoken] = [:]
    private var failure: Error?
    private var stopped = false
    private var cancelRequested = false
    private var tokens: [Int: CancelToken] = [:]
    private var activity: [Int: (piece: Int, last: Date, stalled: Bool)] = [:]
    private var running = 0
    private var started = 0
    private var startFailures = 0

    /// `workers`: at most this many voices at once (also at most the factory's `maximumWorkers` and the pieces).
    /// `pauses`: what comes between the pieces (with a pause between sentences, cut them first: `bySentence`). `speed`
    /// (3.0): how much faster than its own rate the voice speaks (`ConversionVoice.speed`); above 1 it shortens the pauses
    /// chosen as much, so they keep their place in the speech.
    public init(pieces: [TextPiece], factory: PieceRendererFactory, workers: Int? = nil, pauses: Pauses = .standard,
                speed: Double = 1) {
        self.pieces = pieces
        self.factory = factory
        self.pauses = speed > 1 ? Pauses(sentence: pauses.sentence.map { Int(Double($0) / speed) },
                                         paragraph: pauses.paragraph.map { Int(Double($0) / speed) }) : pauses
        workerCount = max(1, min(workers ?? factory.maximumWorkers, factory.maximumWorkers, max(1, pieces.count)))
        weights = pieces.map { max(1, $0.text.unicodeScalars.count) }
        totalWeight = max(1, weights.reduce(0, +))
    }

    /// Text cut into pieces (`TextPieces`), after the line ends are made Unix ones; into sentences when there is a pause
    /// between them, a sentence longer than `pieceLimit` cut further as the voice cuts it when it reads (2.23: the
    /// user's "Longest piece of a sentence"; 0: whole sentences).
    public convenience init(text: String, factory: PieceRendererFactory, workers: Int? = nil, pauses: Pauses = .standard,
                            speed: Double = 1, pieceLimit: Int = Segmentation.defaultPieceLimit) {
        let unix = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let pieces = TextPieces.split(unix)
        let split: (String) -> [String] = { Segmentation.sentences($0, limit: pieceLimit) }
        self.init(pieces: pauses.sentence == nil ? pieces : Self.bySentence(pieces, split: split), factory: factory,
                  workers: workers, pauses: pauses, speed: speed)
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
        var doneWeight = 0
        var hasAudio = false
        var missing: [String] = []
        // 3.0: what a conversion that stopped left is written first, and only the rest spoken
        let resumed = try journal?.read(pieces: pieces.count, weight: totalWeight) { [self] piece in
            if isCancelled { throw ConversionError.cancelled }
            if !hasAudio { hasAudio = piece.sound.contains { $0 != 0 } }
            try piece.sound.withUnsafeBufferPointer { try writer.write($0) }
            try writer.writeSilence(frames: piece.silence)
            missing += piece.missing
            doneWeight += weights[piece.index]
            progress(Progress(piecesDone: piece.index + 1, piecesTotal: pieces.count,
                              fraction: Double(doneWeight) / Double(totalWeight), audioSeconds: writer.duration,
                              elapsed: Date().timeIntervalSince(start), remaining: nil, workers: 1))
        } ?? 0
        if isCancelled { throw ConversionError.cancelled }
        journal?.open(pieces: pieces.count, weight: totalWeight)
        defer { journal?.close() }
        next = resumed
        written = resumed
        for w in 0..<(resumed < pieces.count ? workerCount : 0) {
            let t = Thread { [self] in work(w, maxAhead: maxAhead) }
            t.stackSize = 4 << 20
            t.qualityOfService = ConversionWorkers.priority(workers: workerCount)
            t.name = "Fasih conversion \(w + 1)"
            cond.lock()
            running += 1
            cond.unlock()
            t.start()
        }
        defer { finishWorkers() }

        // the pieces in a row that could not be said, and where the journal was before them
        var missingInARow = 0, beforeThem: UInt64 = 0
        // A stop during a series of failed pieces must retry that tail on resume. Otherwise
        // each retry could add another run of silence without ever reaching the failure limit.
        var completed = false
        defer {
            if !completed && missingInARow > 0 { journal?.goBack(to: beforeThem) }
        }
        var firstWritten: (date: Date, weight: Int)?
        let ratePerSecond = Double(writer.sampleRate)
        // when this loop last looked at the workers: it looks every quarter second while it waits
        var lastLook = Date()
        for i in resumed..<pieces.count {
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
                for (w, a) in activity where now.timeIntervalSince(a.last) > (a.stalled ? stallGrace : stallTimeout) {
                    if a.stalled {
                        failure = ConversionError.voiceStopped(piece: a.piece + 1)
                    } else {
                        // 3.0: stopped, so its worker tries the piece again
                        activity[w] = (a.piece, now, true)
                        tokens[w]?.cancel()
                    }
                }
                if failure != nil { break }
                cond.wait(until: now.addingTimeInterval(0.25))
            }
            if let failure {
                cond.unlock()
                throw failure
            }
            guard let spoken = results.removeValue(forKey: i), !stopped else {
                cond.unlock()
                throw ConversionError.cancelled
            }
            let activeWorkers = started
            cond.unlock()

            // 2.22: the pause chosen in place of the voice's own trailing silence, or the piece as the voice ended it
            let chosen = pieces[i].endsParagraph ? pauses.paragraph : pauses.sentence
            let sound = chosen == nil ? spoken.samples : Self.trimTail(spoken.samples, sampleRate: writer.sampleRate)
            // 3.0: a piece none of which could be said leaves half a second of silence
            let lost = spoken.samples.isEmpty && !spoken.missing.isEmpty
            let pause = lost ? Self.missingMilliseconds : spoken.samples.isEmpty ? 0 : chosen ?? 0
            let silence = i < pieces.count - 1 ? Int(ratePerSecond * Double(pause) / 1000) : 0
            if lost {
                if missingInARow == 0 { beforeThem = journal?.position ?? 0 }
                missingInARow += 1
                if let error = spoken.error, missingInARow >= Self.mostMissingInARow || missingInARow == pieces.count {
                    throw error
                }
            } else {
                missingInARow = 0
            }
            if !hasAudio { hasAudio = sound.contains { $0 != 0 } }
            try sound.withUnsafeBufferPointer { try writer.write($0) }
            try writer.writeSilence(frames: silence)
            missing += spoken.missing
            journal?.keep(.init(index: i, weight: weights[i], sound: sound, silence: silence, missing: spoken.missing))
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
                if i >= resumed + 2 && rate > 0 { remaining = Double(totalWeight - doneWeight) / rate }
            } else {
                firstWritten = (now, doneWeight)
            }
            progress(Progress(piecesDone: i + 1, piecesTotal: pieces.count, fraction: Double(doneWeight) / Double(totalWeight),
                              audioSeconds: writer.duration, elapsed: now.timeIntervalSince(start),
                              remaining: i == pieces.count - 1 ? 0 : remaining, workers: max(1, activeWorkers)))
        }
        if isCancelled { throw ConversionError.cancelled }
        // Silence written between pieces (even half a second for a missing phrase) is not speech.
        // Do not offer to resume a completed but silent file forever.
        guard hasAudio && writer.framesWritten > 0 else {
            journal?.remove()
            throw ConversionError.noSpeech
        }
        completed = true
        return Summary(audioSeconds: writer.duration, elapsed: Date().timeIntervalSince(start), workers: started,
                       pieces: pieces.count, resumed: resumed, missing: missing)
    }

    /// A piece as a worker gives it: its sound, what of it could not be said, and why.
    private struct Spoken {
        var samples: [Int16] = []
        var missing: [String] = []
        var error: Error?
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
            cond.unlock()

            guard let spoken = speak(i, renderer, worker: w) else { continue }      // stopped: told above
            cond.lock()
            results[i] = spoken
            cond.broadcast()
            cond.unlock()
        }
    }

    /// Piece `i` by worker `w`'s voice, tried again when it fails, then sentence by sentence, what still fails left out;
    /// nil when the conversion was stopped.
    private func speak(_ i: Int, _ renderer: PieceRenderer, worker w: Int) -> Spoken? {
        var out = Spoken()
        let text = pieces[i].text
        for _ in 1...2 {
            do {
                return try render(text, of: i, renderer, worker: w).map { Spoken(samples: $0) }
            } catch {
                out.error = error
                Diagnostics.error(.convert, "piece \(i + 1) of \(pieces.count) could not be said (\(Diagnostics.describe(error)))")
            }
        }
        let sentences = Segmentation.sentences(text, shortest: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard sentences.count > 1 else {
            out.missing = [text]
            return out
        }
        var said = false
        let silence = [Int16](repeating: 0, count: factory.sampleRate * Self.missingMilliseconds / 1000)
        for sentence in sentences {
            do {
                guard let samples = try render(sentence, of: i, renderer, worker: w) else { return nil }
                out.samples += samples
                said = said || !samples.isEmpty
            } catch {
                out.missing.append(sentence)
                out.samples += silence
            }
        }
        if !said { out.samples = [] }
        return out
    }

    /// One utterance by worker `w`'s voice: its sound, or nil when the conversion was stopped. Throws when the voice
    /// cannot say it, or went silent and was stopped (`stallTimeout`).
    private func render(_ text: String, of i: Int, _ renderer: PieceRenderer, worker w: Int) throws -> [Int16]? {
        let token = CancelToken()
        cond.lock()
        if stopped {
            cond.unlock()
            return nil
        }
        tokens[w] = token
        activity[w] = (i, Date(), false)
        cond.unlock()
        defer {
            cond.lock()
            tokens[w] = nil
            activity[w] = nil
            cond.unlock()
        }
        var samples: [Int16] = []
        var reported = Date()
        try renderer.render(text, cancel: token) { chunk in
            samples.append(contentsOf: chunk)
            let now = Date()
            if now.timeIntervalSince(reported) > 1 {
                reported = now
                cond.lock()
                if activity[w]?.stalled == false { activity[w]?.last = now }
                cond.unlock()
            }
        }
        cond.lock()
        let stalled = activity[w]?.stalled ?? false
        let over = stopped
        cond.unlock()
        if over { return nil }
        if stalled { throw ConversionError.voiceStopped(piece: i + 1) }
        return samples
    }
}
