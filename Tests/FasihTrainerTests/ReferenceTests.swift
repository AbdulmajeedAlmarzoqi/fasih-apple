import AVFoundation
import FasihKit
import FasihTrainer
import Foundation
import XCTest

/// Checks the native trainer against the original Python trainer's outputs for the same recordings. Opt-in:
/// FASIH_TRAIN_REF names a training root the original made (corpus/, work/ with feat/, feat2/, align/, mono/, full/),
/// for example with Tools/trainer-reference. Skipped without it.
final class ReferenceTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    override class func setUp() {
        FasihPaths.overrideBundleData = repo.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-trainer-tests-\(UUID().uuidString)")
    }

    func scratch(_ name: String) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-trainer-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }

    /// Files of two folders compared byte for byte: the names that differ or are missing.
    func differingFiles(_ a: URL, _ b: URL, suffix: String) throws -> [String] {
        let names = try FileManager.default.contentsOfDirectory(atPath: b.path).filter { $0.hasSuffix(suffix) }.sorted()
        XCTAssertFalse(names.isEmpty)
        return names.filter { (try? Data(contentsOf: a.appendingPathComponent($0))) != (try? Data(contentsOf: b.appendingPathComponent($0))) }
    }

    func testLabels() throws {
        let ref = try reference()
        let root = TrainingRoot(try scratch("labels"))
        try TrainingRoot.makeDirectory(root.corpus)
        try FileManager.default.copyItem(at: ref.root.appendingPathComponent("corpus/text.tsv"), to: root.textTSV)
        let start = Date()
        try Labels.make(root, .arabic)
        let made = Date().timeIntervalSince(start)
        XCTAssertEqual(try Data(contentsOf: root.inputSSML), try Data(contentsOf: ref.work.appendingPathComponent("input.ssml")))
        XCTAssertEqual(try Data(contentsOf: root.ids), try Data(contentsOf: ref.work.appendingPathComponent("ids.txt")))
        let lab0 = try differingFiles(root.lab0, ref.work.appendingPathComponent("lab0"), suffix: ".lab")
        XCTAssertEqual(lab0, [], "lab0 files differ")
        // the aligned labels from the reference's own alignment
        try FileManager.default.copyItem(at: ref.work.appendingPathComponent("mono"), to: root.mono)
        let start2 = Date()
        try Labels.makeAligned(root, .arabic)
        XCTAssertEqual(try Data(contentsOf: root.monoSSML), try Data(contentsOf: ref.work.appendingPathComponent("mono.ssml")))
        let full = try differingFiles(root.full, ref.work.appendingPathComponent("full"), suffix: ".lab")
        XCTAssertEqual(full, [], "full files differ")
        print("labels: \(String(format: "%.2f", made)) s, aligned labels: \(String(format: "%.2f", Date().timeIntervalSince(start2))) s")
    }
    /// The recordings the reference was made from: FASIH_TRAIN_CORPUS (metadata.csv and wavs/).
    func testScanAndPrepare() throws {
        let ref = try reference()
        guard let corpus = ProcessInfo.processInfo.environment["FASIH_TRAIN_CORPUS"] else { throw XCTSkip("set FASIH_TRAIN_CORPUS") }
        let scan = try CorpusScan.scan([URL(fileURLWithPath: corpus)], extractTo: try scratch("unpacked"))
        XCTAssertEqual(scan.method, .table)
        XCTAssertEqual(scan.transcript?.lastPathComponent, "metadata.csv")
        XCTAssertEqual(scan.unmatchedAudio, [])
        XCTAssertEqual(scan.unmatchedText, 0)
        let refLines = try CorpusLine.read(ref.root.appendingPathComponent("corpus/text.tsv"))
        XCTAssertEqual(scan.items.count, refLines.count)
        XCTAssertEqual(scan.items.map(\.text), refLines.map(\.text))
        print("scan: \(scan.items.count) recordings, \(String(format: "%.1f", scan.seconds / 60)) minutes, diacritized \(scan.diacritized ?? -1)")
        // the original's ids, to compare file by file (the trainer numbers them u00001…)
        let rows = try Recordings.rows(scan, language: .arabic, diacritize: false).map {
            Recordings.Row(id: $0.audio.deletingPathExtension().lastPathComponent, audio: $0.audio, text: $0.text)
        }
        let root = TrainingRoot(try scratch("prepare"))
        let start = Date()
        let summary = try Recordings.run(rows, into: root)
        print("prepare: \(summary.recordings) recordings in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        XCTAssertEqual(try Data(contentsOf: root.textTSV), try Data(contentsOf: ref.root.appendingPathComponent("corpus/text.tsv")))
        XCTAssertEqual(try differingFiles(root.wavs, ref.root.appendingPathComponent("corpus/wav"), suffix: ".wav"), [])
    }

    /// Silence trimming, channel averaging and conversion to 24 kHz against the original's _convert:
    /// FASIH_TRAIN_PREP_CORPUS (recordings) and FASIH_TRAIN_PREP_REF (the original's results, same names).
    func testPrepareTrimAndRate() throws {
        let env = ProcessInfo.processInfo.environment
        guard let c = env["FASIH_TRAIN_PREP_CORPUS"], let r = env["FASIH_TRAIN_PREP_REF"] else { throw XCTSkip("set FASIH_TRAIN_PREP_CORPUS and FASIH_TRAIN_PREP_REF") }
        let names = try FileManager.default.contentsOfDirectory(atPath: r).filter { $0.hasSuffix(".wav") }.sorted()
        var exact = 0, oneStep = 0, resampled: [Double] = []
        for n in names {
            let src = URL(fileURLWithPath: c).appendingPathComponent(n)
            let rate = try AVAudioFileRate(src)
            let ours = try Recordings.prepare(src), theirs = try WAV.read(URL(fileURLWithPath: r).appendingPathComponent(n)).samples
            if let dump = env["FASIH_TRAIN_PREP_OUT"] { try WAV.write(ours, rate: 24000, to: URL(fileURLWithPath: dump).appendingPathComponent(n)) }
            if rate == 24000 {
                // a recording whose gain is lowered: this build of libsndfile floors when it writes 16-bit samples,
                // where the trainer rounds to the nearest (Windows builds round): at most one step of 32768 apart
                if ours == theirs { exact += 1 } else {
                    XCTAssertEqual(ours.count, theirs.count, n)
                    let worst = zip(ours, theirs).map { abs(Int($0) - Int($1)) }.max() ?? 0
                    XCTAssertLessThanOrEqual(worst, 1, n)
                    oneStep += 1
                }
            } else {
                let m = min(ours.count, theirs.count)
                XCTAssertLessThanOrEqual(abs(ours.count - theirs.count), 2, n)
                var sig = 0.0, err = 0.0
                for i in 0..<m { let a = Double(theirs[i]), b = Double(ours[i]); sig += a * a; err += (a - b) * (a - b) }
                resampled.append(10 * log10(sig / max(err, 1e-9)))
            }
        }
        print("24 kHz: \(exact) identical, \(oneStep) within one step (floored by libsndfile); resampled (vs soxr VHQ) SNR dB: \(resampled.map { String(format: "%.1f", $0) }.joined(separator: " "))")
        XCTAssertGreaterThan(resampled.min() ?? 100, 40)
    }

    func AVAudioFileRate(_ url: URL) throws -> Double { try AVAudioFile(forReading: url).fileFormat.sampleRate }

    /// Recordings to aligned labels in one go, against the reference (FASIH_TRAIN_CORPUS and FASIH_TRAIN_REF).
    func testSharedStagesEndToEnd() throws {
        let ref = try reference()
        guard let corpus = ProcessInfo.processInfo.environment["FASIH_TRAIN_CORPUS"] else { throw XCTSkip("set FASIH_TRAIN_CORPUS") }
        let scan = try CorpusScan.scan([URL(fileURLWithPath: corpus)], extractTo: try scratch("unpacked"))
        let rows = try Recordings.rows(scan, language: .arabic, diacritize: true).map {
            Recordings.Row(id: $0.audio.deletingPathExtension().lastPathComponent, audio: $0.audio, text: $0.text)
        }
        let root = TrainingRoot(try scratch("shared"))
        let start = Date()
        try Trainer.sharedStages(rows, root: root, language: .arabic, quality: .compact, pitch: Trainer.pitchRange(.female))
        print("shared stages, compact: \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        XCTAssertEqual(try differingFiles(root.lab0, ref.work.appendingPathComponent("lab0"), suffix: ".lab"), [])
        XCTAssertEqual(try differingFiles(root.feat.appendingPathComponent("mgc"), ref.work.appendingPathComponent("feat/mgc"), suffix: ".mgc"), [])
        XCTAssertEqual(try differingFiles(root.feat.appendingPathComponent("bap"), ref.work.appendingPathComponent("feat/bap"), suffix: ".bap"), [])
        XCTAssertEqual(try differingFiles(root.align, ref.work.appendingPathComponent("align"), suffix: ".npy"), [])
        XCTAssertEqual(try differingFiles(root.full, ref.work.appendingPathComponent("full"), suffix: ".lab"), [])
        XCTAssertLessThanOrEqual(try differingFiles(root.feat2.appendingPathComponent("mgc"), ref.work.appendingPathComponent("feat2/mgc"), suffix: ".mgc").count, 1)
    }

    func testAlignment() throws {
        let ref = try reference()
        let root = TrainingRoot(try scratch("align"))
        let fm = FileManager.default
        try TrainingRoot.makeDirectory(root.work)
        try fm.copyItem(at: ref.root.appendingPathComponent("corpus"), to: root.corpus)
        for f in ["ids.txt", "lab0"] { try fm.copyItem(at: ref.work.appendingPathComponent(f), to: root.work.appendingPathComponent(f)) }
        try fm.createSymbolicLink(at: root.feat, withDestinationURL: ref.work.appendingPathComponent("feat"))
        let start = Date()
        try Alignment.run(root, .arabic, log: { print("  " + $0) })
        print("alignment: \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        XCTAssertEqual(try differingFiles(root.align, ref.work.appendingPathComponent("align"), suffix: ".npy"), [], "align/*.npy differ")
        XCTAssertEqual(try differingFiles(root.align, ref.work.appendingPathComponent("align"), suffix: ".phones"), [], "align/*.phones differ")
        XCTAssertEqual(try differingFiles(root.mono, ref.work.appendingPathComponent("mono"), suffix: ".lab"), [], "mono/*.lab differ")
    }

    struct Ref {
        let root: URL
        var work: URL { root.appendingPathComponent("work") }
        func ids() throws -> [String] {
            try String(contentsOf: work.appendingPathComponent("ids.txt"), encoding: .utf8).split(separator: "\n").map(String.init)
        }
        func floats(_ path: String) throws -> [Float] {
            let d = try Data(contentsOf: work.appendingPathComponent(path))
            return d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        func wav(_ id: String) throws -> [Int16] {
            try WAV.read(root.appendingPathComponent("corpus/wav/\(id).wav")).samples
        }
    }

    func reference() throws -> Ref {
        guard let p = ProcessInfo.processInfo.environment["FASIH_TRAIN_REF"] else { throw XCTSkip("set FASIH_TRAIN_REF") }
        return Ref(root: URL(fileURLWithPath: p))
    }

    /// Element-wise agreement of two float arrays: how many are bit-identical and the largest difference.
    struct Agreement: CustomStringConvertible {
        var total = 0, same = 0, sizeMismatch = 0
        var maxDiff: Float = 0
        mutating func add(_ a: [Float], _ b: [Float]) {
            if a.count != b.count { sizeMismatch += 1; return }
            total += a.count
            for i in a.indices {
                if a[i].bitPattern == b[i].bitPattern { same += 1 } else { maxDiff = max(maxDiff, abs(a[i] - b[i])) }
            }
        }
        mutating func merge(_ o: Agreement) { total += o.total; same += o.same; sizeMismatch += o.sizeMismatch; maxDiff = max(maxDiff, o.maxDiff) }
        var fraction: Double { total == 0 ? 0 : Double(same) / Double(total) }
        var description: String { "\(same)/\(total) identical (\(String(format: "%.5f", fraction))), max diff \(maxDiff), size mismatches \(sizeMismatch)" }
    }

    func testFeatures() throws {
        let ref = try reference()
        let ids = try ref.ids()
        let f0 = ProcessInfo.processInfo.environment["FASIH_TRAIN_F0"].map { $0.split(separator: "-").compactMap { Double($0) } } ?? [90, 450]
        let lock = NSLock()
        var mgc = Agreement(), lf0 = Agreement(), bap = Agreement(), mgc40 = Agreement()
        let start = Date()
        DispatchQueue.concurrentPerform(iterations: ids.count) { k in
            let id = ids[k]
            guard let x = try? ref.wav(id) else { return }
            let a = Features.analyze(x, f0Floor: f0[0], f0Ceil: f0[1], aperiodicity: true)
            let s40 = Features.spectrum40(x, lf0: a.lf0)
            var m = Agreement(), l = Agreement(), b = Agreement(), m40 = Agreement()
            if let r = try? ref.floats("feat/mgc/\(id).mgc") { m.add(a.mgc, r) }
            if let r = try? ref.floats("feat/lf0/\(id).lf0") { l.add(a.lf0, r) }
            if let r = try? ref.floats("feat/bap/\(id).bap") { b.add(a.bap ?? [], r) }
            if let r = try? ref.floats("feat2/mgc/\(id).mgc") { m40.add(s40, r) }
            lock.lock(); mgc.merge(m); lf0.merge(l); bap.merge(b); mgc40.merge(m40); lock.unlock()
        }
        print("features of \(ids.count) recordings in \(String(format: "%.2f", Date().timeIntervalSince(start))) s on \(ProcessInfo.processInfo.activeProcessorCount) cores")
        print("lf0:   \(lf0)\nmgc:   \(mgc)\nbap:   \(bap)\nmgc40: \(mgc40)")
        XCTAssertEqual(lf0.sizeMismatch + mgc.sizeMismatch + bap.sizeMismatch + mgc40.sizeMismatch, 0)
        XCTAssertGreaterThan(lf0.fraction, 0.999)
        XCTAssertLessThan(mgc.maxDiff, 1e-3)
        XCTAssertLessThan(mgc40.maxDiff, 1e-3)
        XCTAssertLessThan(bap.maxDiff, 1e-2)
    }
}
