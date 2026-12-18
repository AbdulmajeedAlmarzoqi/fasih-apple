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

    /// The premium stages' reference: FASIH_TRAIN_PREMIUM_REF holds the original's voice folder after each stage
    /// (units/, models/, encoded/), made from the FASIH_TRAIN_REF root.
    func premiumReference() throws -> URL {
        guard let p = ProcessInfo.processInfo.environment["FASIH_TRAIN_PREMIUM_REF"] else { throw XCTSkip("set FASIH_TRAIN_PREMIUM_REF") }
        return URL(fileURLWithPath: p)
    }

    func testUnitDatabase() throws {
        let ref = try reference(), stages = try premiumReference()
        let voice = try scratch("units")
        var start = Date()
        let (units, recordings) = try UnitDatabase.build(TrainingRoot(ref.root), language: .arabic, voice: voice)
        print("unit database: \(units) units of \(recordings) recordings in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        start = Date()
        let marks = try UnitDatabase.buildMarks(TrainingRoot(ref.root), voice: voice)
        print("pitch marks: \(marks) in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        for f in ["layout.txt", "phones.txt", "context.txt", "unit_labels.txt", "audio.pcm", "units.bin", "marks.bin"] {
            let a = try Data(contentsOf: voice.appendingPathComponent(f)), b = try Data(contentsOf: stages.appendingPathComponent("units/" + f))
            if a != b {
                let first = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(a.count, b.count)
                XCTFail("\(f) differs: \(a.count) vs \(b.count) bytes, first difference at byte \(first)")
            }
        }
    }

    func sameFiles(_ names: [String], _ a: URL, _ b: URL, _ stage: String) throws {
        for f in names {
            let x = try Data(contentsOf: a.appendingPathComponent(f)), y = try Data(contentsOf: b.appendingPathComponent(f))
            if x != y {
                let first = zip(x, y).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(x.count, y.count)
                XCTFail("\(stage): \(f) differs: \(x.count) vs \(y.count) bytes, first difference at byte \(first)")
                if f.hasSuffix(".json") || f.hasSuffix(".txt") {
                    let lo = max(0, first - 60)
                    print("ours:   " + String(decoding: x[lo..<min(x.count, first + 60)], as: UTF8.self))
                    print("theirs: " + String(decoding: y[lo..<min(y.count, first + 60)], as: UTF8.self))
                }
            }
        }
    }

    /// Opus, compaction, voice files and pruning from the original's models stage (FASIH_TRAIN_PREMIUM_REF/models).
    func testPremiumFinish() throws {
        let ref = try reference(), stages = try premiumReference()
        let voice = try scratch("finish").appendingPathComponent("Test")
        try FileManager.default.copyItem(at: stages.appendingPathComponent("models"), to: voice)
        var start = Date()
        try PremiumVoice.encode(voice)
        print("Opus: \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        try sameFiles(["audio.opa"], voice, stages.appendingPathComponent("encoded"), "encode")
        try PremiumVoice.compact(voice)
        try PremiumVoice.writeVoiceFiles(voice, name: "Test", language: .arabic, gender: .female)
        let unpruned = ref.root.deletingLastPathComponent().appendingPathComponent("unpruned")
        try sameFiles(["units.bin", "audio.opa", "weights.txt", "voice.info"], voice, unpruned, "compact")
        start = Date()
        let (kept, units) = try PremiumVoice.prune(TrainingRoot(ref.root), voice: voice)
        print("pruning: kept \(kept) of \(units) units in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        try sameFiles(["units.bin", "audio.opa"], voice, ref.root.appendingPathComponent("voice/Test"), "prune")
    }

    /// The pack from the original's finished voice: the quantized unit table (against the original's quantizer's
    /// error), the app's own reader of it, the level, and the zip.
    func testPackAndLevel() throws {
        let ref = try reference()
        let voice = try scratch("pack").appendingPathComponent("Test")
        try FileManager.default.copyItem(at: ref.root.appendingPathComponent("voice/Test"), to: voice)
        let units = try Data(contentsOf: voice.appendingPathComponent("units.bin"))
        var start = Date()
        let (q, err) = try VoicePack.quantizedUnits(units)
        print("quantized units: \(q.count) bytes from \(units.count), relative error \(String(format: "%.3f", err)) (the original's MiniBatchKMeans: 0.171), \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        XCTAssertLessThanOrEqual(err, 0.171)
        // the app rebuilds units.bin from it: everything but the join features is the voice's own
        let rebuilt = try UnitTable.unpackQuantized(q)
        XCTAssertEqual(rebuilt.count, units.count)
        // the counts from the table's header (units, utterances, join dimensions, contexts): the fixed fields of each
        // unit (16 bytes and its contexts) after the shared part
        func u32(_ o: Int) -> Int { units.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: o, as: UInt32.self))) } }
        let nu = u32(8), nutt = u32(12), jd = u32(16), nc = u32(20)
        let h = 28 + 4 * jd + 20 * nutt + (nu + 7) / 8, rec = 16 + nc + 2 * (jd + 1)
        XCTAssertLessThanOrEqual(h + nu * rec, units.count)
        XCTAssertEqual(rebuilt.prefix(h), units.prefix(h))
        var fixedSame = true
        for i in 0..<nu where rebuilt[(h + i * rec)..<(h + i * rec + 16 + nc)] != units[(h + i * rec)..<(h + i * rec + 16 + nc)] { fixedSame = false; break }
        XCTAssertTrue(fixedSame)
        start = Date()
        let db = try Level.match(TrainingRoot(ref.root), voice: voice, name: "Test", language: .arabic)
        print("level_db \(db.map { String($0) } ?? "nil") in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        XCTAssertNotNil(db)
        let m = VoicePack.Manifest(name: "Test", nameAr: "تجربة", gender: .female, language: .arabic, quality: .premium, author: "", description: "",
                                   descriptionAr: "", source: "", license: "", officialRequest: false, hours: 0.62, recordings: 300, fasihVersion: "2.1.1")
        let zip = try VoicePack.writePremium(voice: voice, manifest: m, readme: "Test\n", to: voice.deletingLastPathComponent())
        let archive = try ZipArchive(url: zip)
        XCTAssertEqual(Set(archive.entries.map(\.path)), ["data/voice.info", "data/units.bin.q", "data/audio.opa", "data/marks.bin", "data/models.bin",
                                                         "data/phonesim.txt", "data/layout.txt", "data/phones.txt", "data/context.txt", "data/weights.txt",
                                                         "README.md", "fasih-voice.json"])
        XCTAssertEqual(try archive.contents(ofPath: "data/audio.opa"), try Data(contentsOf: voice.appendingPathComponent("audio.opa")))
        XCTAssertTrue(String(decoding: try archive.contents(ofPath: "data/voice.info")!, as: UTF8.self).contains("name=Test Premium"))
        print("pack: \(zip.lastPathComponent), \(((try? zip.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) / 1000) kB")
    }

    /// The models from the original's unit database (FASIH_TRAIN_PREMIUM_REF/units → models).
    func testModels() throws {
        let stages = try premiumReference()
        let voice = try scratch("models").appendingPathComponent("Test")
        try FileManager.default.copyItem(at: stages.appendingPathComponent("units"), to: voice)
        let start = Date()
        let summary = try Models.build(voice: voice, language: .arabic, log: { print("  " + $0) })
        print("models: \(summary.questions) questions, leaves \(summary.leaves) in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        try sameFiles(["models.bin", "units.bin", "phonesim.txt"], voice, stages.appendingPathComponent("models"), "models")
    }

    /// Recordings to a finished premium voice, against the original's (FASIH_TRAIN_CORPUS, FASIH_TRAIN_REF the
    /// premium reference's train/ folder).
    func testPremiumEndToEnd() throws {
        let ref = try reference()
        guard let corpus = ProcessInfo.processInfo.environment["FASIH_TRAIN_CORPUS"] else { throw XCTSkip("set FASIH_TRAIN_CORPUS") }
        let scan = try CorpusScan.scan([URL(fileURLWithPath: corpus)], extractTo: try scratch("unpacked"))
        let rows = try Recordings.rows(scan, language: .arabic, diacritize: true).map {
            Recordings.Row(id: $0.audio.deletingPathExtension().lastPathComponent, audio: $0.audio, text: $0.text)
        }
        let root = TrainingRoot(try scratch("premium"))
        var start = Date()
        try Trainer.sharedStages(rows, root: root, language: .arabic, quality: .premium, pitch: Trainer.pitchRange(.female))
        let shared = Date().timeIntervalSince(start)
        start = Date()
        let voice = try Trainer.premiumStages(root, name: "Test", language: .arabic, gender: .female, log: { print("  " + $0) })
        print("premium end to end: shared stages \(String(format: "%.2f", shared)) s, premium stages \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        try sameFiles(["units.bin", "audio.opa", "marks.bin", "models.bin", "phonesim.txt", "layout.txt", "phones.txt", "context.txt", "voice.info"],
                      voice, ref.root.appendingPathComponent("voice/Test"), "end to end")
        // the voice speaking a sentence it never recorded (FASIH_TRAIN_SAMPLE_OUT: a WAV file to listen to)
        if let out = ProcessInfo.processInfo.environment["FASIH_TRAIN_SAMPLE_OUT"] {
            let text = "مَرْحَبًا، هٰذا صَوْتٌ مُمْتازٌ دَرَّبَهُ فَصِيحٌ عَلى الْماك مِنْ تَسْجِيلاتٍ قَصِيرَةٍ، وَيَتَحَدَّثُ بِجُمَلٍ لَمْ يُسَجِّلْها مِنْ قَبْلُ."
            let spoken = Level.speak([text], voice: voice, name: "Test", language: .arabic, config: root.url.appendingPathComponent("samplecfg"))
            let samples = try XCTUnwrap(spoken?.first ?? nil)
            XCTAssertGreaterThan(samples.count, 24000)
            try WAV.write(samples, rate: 24000, to: URL(fileURLWithPath: out))
            print("sample: \(String(format: "%.1f", Double(samples.count) / 24000)) s in \(out)")
        }
    }

    /// The compact reference: FASIH_TRAIN_COMPACT_REF is the original's training root (train/, its work/train1…
    /// folders, tree_*.ref.json from Tools/trainer-reference/export_trees.py); FASIH_TRAIN_REF the shared stages' root.
    func compactReference() throws -> URL {
        guard let p = ProcessInfo.processInfo.environment["FASIH_TRAIN_COMPACT_REF"] else { throw XCTSkip("set FASIH_TRAIN_COMPACT_REF") }
        return URL(fileURLWithPath: p)
    }

    /// A training root over the shared stages' results (its alignment before any realignment), with a work folder of its own.
    func compactRoot(_ ref: Ref) throws -> TrainingRoot {
        let root = TrainingRoot(try scratch("compact"))
        let fm = FileManager.default
        try TrainingRoot.makeDirectory(root.work)
        try fm.createSymbolicLink(at: root.corpus, withDestinationURL: ref.root.appendingPathComponent("corpus"))
        for f in ["full", "feat", "feat2", "mono"] { try fm.createSymbolicLink(at: root.work.appendingPathComponent(f), withDestinationURL: ref.work.appendingPathComponent(f)) }
        try fm.copyItem(at: ref.work.appendingPathComponent("align"), to: root.align)
        try fm.copyItem(at: ref.work.appendingPathComponent("ids.txt"), to: root.ids)
        return root
    }

    func sameTrees(_ ours: URL, _ theirs: URL) throws {
        var same = 0, total = 0
        for f in try FileManager.default.contentsOfDirectory(atPath: theirs.path) where f.hasSuffix(".ref.json") {
            let name = String(f.dropLast(9))
            guard FileManager.default.fileExists(atPath: ours.appendingPathComponent(name + ".json").path) else { continue }
            total += 1
            let a = try JSONDecoder().decode(CompactTrees.Tree.self, from: Data(contentsOf: ours.appendingPathComponent(name + ".json")))
            let b = try JSONDecoder().decode(CompactTrees.Tree.self, from: Data(contentsOf: theirs.appendingPathComponent(f)))
            let leaf = name.replacingOccurrences(of: "tree_", with: "leafof_") + ".npy"
            let leafSame = (try? Data(contentsOf: ours.appendingPathComponent(leaf))) == (try? Data(contentsOf: theirs.appendingPathComponent(leaf)))
            if a.question == b.question && a.yes == b.yes && a.no == b.no && a.pdfs.map(\.bitPattern) == b.pdfs.map(\.bitPattern) && leafSame {
                same += 1
            } else {
                XCTFail("\(name): \(a.leafCount) vs \(b.leafCount) leaves, structure \(a.question == b.question), pdfs \(a.pdfs.map(\.bitPattern) == b.pdfs.map(\.bitPattern)), leaves of rows \(leafSame)")
            }
        }
        print("trees identical: \(same) of \(total)")
    }

    func testCompactStatsAndTrees() throws {
        let ref = try reference(), cref = try compactReference()
        let root = try compactRoot(ref)
        var start = Date()
        try CompactStats.run(root, train: "train1", language: .arabic, options: CompactStats.Options())
        print("stats: \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        let theirs = cref.appendingPathComponent("train/work/train1"), ours = root.work.appendingPathComponent("train1")
        var names = ["codes.npy", "durs.npy", "offsets.json", "vocab.json"]
        for k in ["mgc", "bap", "lf0"] { for j in 0..<5 { names.append("st_\(k)_\(j).npy") } }
        try sameFiles(names, ours, theirs, "stats")
        start = Date()
        var t = CompactTrees.Options()
        t.minOccMgc = 200
        try CompactTrees.run(root, train: "train1", language: .arabic, options: t, log: { print("  " + $0) })
        print("trees: \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        try sameFiles(["questions.json"], ours, theirs, "questions")
        try sameTrees(ours, theirs)
    }

    /// The compact training up to the final trees, against the original (calibration taken from it here).
    func testCompactTraining() throws {
        let ref = try reference(), cref = try compactReference()
        let root = try compactRoot(ref)
        let theirs = cref.appendingPathComponent("train/work")
        let start = Date()
        try CompactVoice.train(root, language: .arabic, calibrate: { r in
            try FileManager.default.copyItem(at: theirs.appendingPathComponent("train2v2/vratio.npy"), to: r.work.appendingPathComponent("train2v2/vratio.npy"))
        }, log: { FileHandle.standardError.write(Data(("  " + $0 + "\n").utf8)) },
           progress: { stage, _, _ in FileHandle.standardError.write(Data(("stage " + stage + "\n").utf8)) })
        print("compact training (without calibration): \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        XCTAssertEqual(try differingFiles(root.align, theirs.appendingPathComponent("align"), suffix: ".npy"), [], "realigned")
        var names = ["codes.npy", "durs.npy", "offsets.json", "vocab.json"]
        for k in ["mgc", "bap", "lf0"] { for j in 0..<5 { names.append("st_\(k)_\(j).npy") } }
        try sameFiles(names, root.work.appendingPathComponent("train2"), theirs.appendingPathComponent("train2"), "stats 2")
        try sameFiles((0..<5).map { "st_lf0_\($0).npy" }, root.work.appendingPathComponent("train2v4_lf0st"), theirs.appendingPathComponent("train2v4_lf0st"), "pitch stats")
        for d in ["train2", "train2v2", "train2v3", "train2v5"] {
            print(d + ":")
            try sameTrees(root.work.appendingPathComponent(d), theirs.appendingPathComponent(d))
        }
        try sameFiles(["calib.txt"], root.work, theirs, "calib.txt")
        // the voice and its variants
        let voice = root.url.appendingPathComponent("voice/Test")
        let w = Date()
        try CompactVoice.writeVoice(root, name: "Test", language: .arabic, gender: .female, voice: voice)
        print("voice and variants: \(String(format: "%.2f", Date().timeIntervalSince(w))) s")
        let refVoice = cref.appendingPathComponent("voice/Test")
        try sameFiles(["voice.info", "voice.params", "24000/bpf.txt", "variants/gain.txt", "variants/base.data", "variants/b6.patch",
                       "variants/b12.patch", "variants/b20.patch", "variants/repair.patch"], voice, refVoice, "voice")
    }

    /// Calibration (vratio.npy) and the modulation-spectrum postfilter (ms_gain.txt), from the original's trained folders.
    func testCompactCalibration() throws {
        let ref = try reference(), cref = try compactReference()
        let root = try compactRoot(ref)
        let theirs = cref.appendingPathComponent("train/work")
        var start = Date()
        try CompactVoice.train(root, language: .arabic, calibrate: { r in
            try CompactCalibration.calibrate(r, language: .arabic)
        })
        print("training with calibration: \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        let a = try CompactStats.readNpy(root.work.appendingPathComponent("train2v2/vratio.npy"), as: Double.self).values
        let b = try CompactStats.readNpy(theirs.appendingPathComponent("train2v2/vratio.npy"), as: Double.self).values
        let worst = zip(a, b).map { abs($0 / $1 - 1) }.max() ?? 1
        print("vratio: \(zip(a, b).filter { $0.bitPattern == $1.bitPattern }.count) of \(b.count) identical, largest relative difference \(worst)")
        XCTAssertLessThan(worst, 1e-9)
        let voice = root.url.appendingPathComponent("voice/Test")
        try CompactVoice.writeVoice(root, name: "Test", language: .arabic, gender: .female, voice: voice)
        start = Date()
        let gains = try CompactCalibration.modulationGains(root, voiceData: voice.appendingPathComponent("variants/base.data"), name: "Test", language: .arabic)
        print("modulation gains: \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        let refGains = try String(contentsOf: cref.appendingPathComponent("voice/Test/variants/ms_gain.txt"), encoding: .utf8)
        let ours = gains.split(whereSeparator: { $0 == " " || $0 == "\n" }), theirsG = refGains.split(whereSeparator: { $0 == " " || $0 == "\n" })
        XCTAssertEqual(ours.count, theirsG.count)
        let differing = zip(ours, theirsG).filter { $0 != $1 }
        let maxDiff = zip(ours, theirsG).map { abs((Double($0) ?? 0) - (Double($1) ?? 0)) }.max() ?? 0
        print("ms_gain.txt: \(ours.count - differing.count) of \(ours.count) values identical, largest difference \(maxDiff)")
        XCTAssertLessThanOrEqual(maxDiff, 0.0001 + 1e-12)
        try sameFiles(["variants/base.data"], voice, cref.appendingPathComponent("voice/Test"), "base with native calibration")
    }

    /// Recordings to a finished compact voice, against the original's (FASIH_TRAIN_CORPUS, FASIH_TRAIN_REF the shared
    /// stages' root, FASIH_TRAIN_COMPACT_REF the original's compact root). FASIH_TRAIN_SAMPLE_OUT: a WAV of the voice.
    func testCompactEndToEnd() throws {
        _ = try reference()
        let cref = try compactReference()
        guard let corpus = ProcessInfo.processInfo.environment["FASIH_TRAIN_CORPUS"] else { throw XCTSkip("set FASIH_TRAIN_CORPUS") }
        let scan = try CorpusScan.scan([URL(fileURLWithPath: corpus)], extractTo: try scratch("unpacked"))
        let rows = try Recordings.rows(scan, language: .arabic, diacritize: true).map {
            Recordings.Row(id: $0.audio.deletingPathExtension().lastPathComponent, audio: $0.audio, text: $0.text)
        }
        let root = TrainingRoot(try scratch("compact-e2e"))
        var start = Date()
        try Trainer.sharedStages(rows, root: root, language: .arabic, quality: .compact, pitch: Trainer.pitchRange(.female))
        let shared = Date().timeIntervalSince(start)
        start = Date()
        let voice = try Trainer.compactStages(root, name: "Test", language: .arabic, gender: .female,
                                              log: { FileHandle.standardError.write(Data(("  " + $0 + "\n").utf8)) })
        print("compact end to end: shared stages \(String(format: "%.2f", shared)) s, compact stages \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
        try sameFiles(["voice.info", "voice.params", "24000/bpf.txt", "variants/gain.txt", "variants/base.data", "variants/b6.patch",
                       "variants/b12.patch", "variants/b20.patch", "variants/repair.patch", "variants/ms_gain.txt"],
                      voice, cref.appendingPathComponent("voice/Test"), "compact end to end")
        if let out = ProcessInfo.processInfo.environment["FASIH_TRAIN_SAMPLE_OUT"] {
            // the voice as the engine loads it: voice.data and the postfilter in 24000/
            let v = root.url.appendingPathComponent("sample/Test")
            try TrainingRoot.makeDirectory(v.deletingLastPathComponent())
            try FileManager.default.copyItem(at: voice, to: v)
            try FileManager.default.copyItem(at: v.appendingPathComponent("variants/base.data"), to: v.appendingPathComponent("24000/voice.data"))
            try FileManager.default.copyItem(at: v.appendingPathComponent("variants/ms_gain.txt"), to: v.appendingPathComponent("24000/ms_gain.txt"))
            let text = "مَرْحَبًا، هٰذا صَوْتٌ مُدْمَجٌ دَرَّبَهُ فَصِيحٌ عَلى الْماك مِنْ تَسْجِيلاتٍ قَصِيرَةٍ، وَيَتَحَدَّثُ بِجُمَلٍ لَمْ يُسَجِّلْها مِنْ قَبْلُ."
            let spoken = Level.speak([text], voice: v, name: "Test", language: .arabic, config: root.url.appendingPathComponent("samplecfg"))
            let samples = try XCTUnwrap(spoken?.first ?? nil)
            try WAV.write(samples, rate: 24000, to: URL(fileURLWithPath: out))
            print("sample: \(String(format: "%.1f", Double(samples.count) / 24000)) s in \(out)")
        }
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
