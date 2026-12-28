import FasihConvert
import FasihKit
import FasihText
import FasihTextSupport
import Foundation
import Observation
import SwiftUI

/// Diacritize text: harakat for Arabic text of any length, typed, pasted, or opened from a text or Word file, with Rawi or Barq. Long texts
/// go paragraph by paragraph with progress; Stop keeps what is finished.
@MainActor @Observable
final class DiacritizeModel {
    var input = ""
    var output = ""
    private(set) var running = false
    private(set) var progress = 0.0
    private(set) var status = ""
    /// The window's own choice of diacritizer, separate from the one Fasih speaks with.
    var diacritizer: DiacritizerKind {
        didSet { UserDefaults.standard.set(diacritizer.rawValue, forKey: "windowDiacritizer") }
    }
    var keepMarks: Bool {
        didSet { UserDefaults.standard.set(keepMarks, forKey: "windowKeepMarks") }
    }
    private var cancelled = CancelFlag()

    init() {
        var saved = DiacritizerKind(rawValue: UserDefaults.standard.string(forKey: "windowDiacritizer") ?? "") ?? .rawiBarq
        // Rawi was 2.0's default: moved to Rawi + Barq once, as the speech setting is (FasihSettings)
        if !UserDefaults.standard.bool(forKey: "windowDiacritizerMovedToRawiBarq") {
            if saved == .rawi { saved = .rawiBarq }
            UserDefaults.standard.set(true, forKey: "windowDiacritizerMovedToRawiBarq")
        }
        diacritizer = saved
        keepMarks = UserDefaults.standard.object(forKey: "windowKeepMarks") as? Bool ?? true
    }

    final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.lock(); value = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    nonisolated static let marks = re("[\u{064B}-\u{0652}\u{0670}]")
    nonisolated static let paragraphs = re("(?<=\n)")
    nonisolated static let sentences = re("(?<=[.!?؟؛:۔])(?=\\s)")

    /// `_split_for_progress`: paragraphs, and sentences within long paragraphs. Joining the
    /// pieces gives back the text exactly.
    nonisolated static func splitForProgress(_ text: String, limit: Int = 1500) -> [String] {
        var pieces: [String] = []
        for para in paragraphs.split(text) {
            if para.pyLen <= limit {
                pieces.append(para)
                continue
            }
            var cur = ""
            var length = 0
            for sent in sentences.split(para) {
                let size = sent.pyLen
                if !cur.isEmpty && length + size > limit {
                    pieces.append(cur)
                    cur = ""
                    length = 0
                }
                cur += sent
                length += size
            }
            if !cur.isEmpty { pieces.append(cur) }
        }
        return pieces.filter { !$0.isEmpty }
    }

    func start() {
        guard !running, input.contains(where: { !$0.isWhitespace }) else { return }
        let source = input
        let preserveMarks = keepMarks
        let kind = diacritizer
        let flag = CancelFlag()
        cancelled = flag
        running = true
        progress = 0
        output = ""
        status = String(localized: "Diacritizing…")
        let started = Date()
        // progress and the result come back to the main actor through these (the detached
        // work holds no reference to the model)
        let report: @MainActor (Double) -> Void = { [weak self] p in self?.update(progress: p) }
        let complete: @MainActor (String, Bool, Double) -> Void = { [weak self] result, cancelled, seconds in
            self?.finish(result: result, cancelled: cancelled, seconds: seconds)
        }
        Task.detached(priority: .userInitiated) {
            // Splitting a long document and removing marks must not hold the main actor
            // while the user is trying to navigate or stop.
            let text = preserveMarks ? source : Self.marks.sub("", source)
            let pieces = Self.splitForProgress(text)
            let total = max(1, text.pyLen)
            guard !flag.isSet else {
                await complete("", true, Date().timeIntervalSince(started))
                return
            }
            let pipeline = SynthesisHost.shared.textPipeline()
            let backend = pipeline.backend(kind)
            // 2.2: a piece of fewer than 8 Arabic words goes to Barq when Rawi or Rawi + Barq is chosen, as in speech
            let short: (() -> DiacritizerBackend?)? = kind == .barq ? nil : { pipeline.backend(.barq) }
            var out: [String] = []
            var done = 0
            var last = Date.distantPast
            for piece in pieces {
                if flag.isSet { break }
                if piece.unicodeScalars.contains(where: { (0x0621...0x064A).contains($0.value) }) {
                    let d = Tashkeel.diacritizeStrict(piece, backend: backend, shortTextBackend: short, isCancelled: { flag.isSet })
                    // A cancelled backend can return the unchanged source as its fallback.
                    // Only completed pieces belong in the partial result.
                    if flag.isSet { break }
                    out.append(d.pyStrip.isEmpty ? piece : d)
                } else {
                    out.append(piece)
                }
                done += piece.pyLen
                if Date().timeIntervalSince(last) > 0.3 {
                    last = Date()
                    let pct = Double(done) / Double(total)
                    await report(pct)
                }
            }
            let result = out.joined()
            let secs = Date().timeIntervalSince(started)
            await complete(result, flag.isSet, secs)
        }
    }

    private func update(progress p: Double) {
        progress = min(p, 1)
        status = String(localized: "\(progress.formatted(.percent.precision(.fractionLength(0)))) complete")
    }

    private func finish(result: String, cancelled: Bool, seconds: Double) {
        running = false
        output = result
        if cancelled {
            status = String(localized: "Stopped. The text diacritized so far is in the result.")
        } else {
            progress = 1
            let time = Duration.milliseconds(Int64((seconds * 1000).rounded()))
                .formatted(.units(allowed: [.seconds], width: .wide, fractionalPart: .show(length: 1)))
            status = String(localized: "Finished in \(time).")
        }
        AccessibilityNotification.Announcement(status).post()
    }

    func stop() { cancelled.set() }

    /// `_read_text_file`: a .txt (UTF-8, UTF-16 or Windows Arabic), as written, or a .docx file, read as Convert to
    /// Audio reads it (`DocumentText`: field codes and deleted text left out).
    nonisolated static func readText(from url: URL) throws -> String {
        if url.pathExtension.lowercased() == "docx" {
            do {
                return try DocumentText.read(url)
            } catch DocumentText.ReadError.noText {
                return ""
            } catch is DocumentText.ReadError {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return DocumentText.decode(try Data(contentsOf: url))
    }
}
