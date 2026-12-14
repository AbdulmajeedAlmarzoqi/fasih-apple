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

    static let marks = re("[\u{064B}-\u{0652}\u{0670}]")
    static let paragraphs = re("(?<=\n)")
    static let sentences = re("(?<=[.!?؟؛:۔])(?=\\s)")

    /// `_split_for_progress`: paragraphs, and sentences within long paragraphs. Joining the
    /// pieces gives back the text exactly.
    static func splitForProgress(_ text: String, limit: Int = 1500) -> [String] {
        var pieces: [String] = []
        for para in paragraphs.split(text) {
            if para.pyLen <= limit {
                pieces.append(para)
                continue
            }
            var cur = ""
            for sent in sentences.split(para) {
                if !cur.isEmpty && cur.pyLen + sent.pyLen > limit {
                    pieces.append(cur)
                    cur = ""
                }
                cur += sent
            }
            if !cur.isEmpty { pieces.append(cur) }
        }
        return pieces.filter { !$0.isEmpty }
    }

    func start() {
        guard !running, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var text = input
        if !keepMarks { text = Self.marks.sub("", text) }
        let pieces = Self.splitForProgress(text)
        let total = max(1, pieces.reduce(0) { $0 + $1.pyLen })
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

    /// `_read_text_file`: a .txt (UTF-8, UTF-16 or Windows Arabic) or a .docx file (its text only: no deleted text of
    /// tracked changes, no field codes, `WordDocument`).
    static func readText(from url: URL) throws -> String {
        if url.pathExtension.lowercased() == "docx" {
            return try WordDocument.text(contentsOf: url)
        }
        let raw = try Data(contentsOf: url)
        if raw.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: raw.dropFirst(3), as: UTF8.self) }
        if let s = String(data: raw, encoding: .utf8) { return s }
        if raw.starts(with: [0xFF, 0xFE]) || raw.starts(with: [0xFE, 0xFF]), let s = String(data: raw, encoding: .utf16) { return s }
        let cp1256 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)))
        if let s = String(data: raw, encoding: cp1256) { return s }
        return String(decoding: raw, as: UTF8.self)
    }
}
