import CNeural
import FasihNeural
import Foundation
import XCTest

/// CNeural's graph runner, the resampler, the settings mapping and the model store: none of it needs the models.
final class RunnerTests: XCTestCase {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

    struct Tensor: Decodable {
        let name: String
        let type: String
        let dims: [Int64]
        let values: [Double]
    }

    struct OpsFixture: Decodable {
        let onnxruntime: String
        let inputs: [Tensor]
        let outputs: [Tensor]
    }

    /// Runs Fixtures/ops.onnx (every operator CNeural supports, built by Tools/neural/make_ops_fixture.py) and
    /// compares each of its 70 outputs with ONNX Runtime's.
    private func runOps(path: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let fx = try JSONDecoder().decode(OpsFixture.self, from: Data(contentsOf: Self.fixtures.appendingPathComponent("ops.json")))
        var err = [CChar](repeating: 0, count: 512)
        guard let m = fn_model_open(path, &err, err.count) else {
            return XCTFail("cannot load: \(String(cString: err))", file: file, line: line)
        }
        defer { fn_model_close(m) }
        XCTAssertEqual(Int(fn_model_inputs(m)), fx.inputs.count)
        XCTAssertEqual(Int(fn_model_outputs(m)), fx.outputs.count)
        // the inputs, in the graph's order, each kept alive for the run
        var buffers: [UnsafeMutableRawPointer] = []
        defer { buffers.forEach { $0.deallocate() } }
        var inputs: [fn_tensor] = []
        for k in 0..<Int(fn_model_inputs(m)) {
            let name = String(cString: fn_model_input_name(m, Int32(k)))
            let t = try XCTUnwrap(fx.inputs.first { $0.name == name })
            let (type, size): (Int32, Int) = switch t.type {
            case "float": (1, 4)
            case "int32": (6, 4)
            case "int64": (7, 8)
            default: (9, 1)
            }
            let p = UnsafeMutableRawPointer.allocate(byteCount: max(1, size * t.values.count), alignment: 16)
            buffers.append(p)
            for (i, v) in t.values.enumerated() {
                switch type {
                case 1: p.storeBytes(of: Float(v), toByteOffset: i * 4, as: Float.self)
                case 6: p.storeBytes(of: Int32(v), toByteOffset: i * 4, as: Int32.self)
                case 7: p.storeBytes(of: Int64(v), toByteOffset: i * 8, as: Int64.self)
                default: p.storeBytes(of: UInt8(v), toByteOffset: i, as: UInt8.self)
                }
            }
            var ft = fn_tensor()
            ft.type = type
            ft.rank = Int32(t.dims.count)
            withUnsafeMutableBytes(of: &ft.dims) { d in
                for (i, v) in t.dims.enumerated() { d.storeBytes(of: v, toByteOffset: i * 8, as: Int64.self) }
            }
            ft.data = p
            inputs.append(ft)
        }
        var outputs = [fn_tensor](repeating: fn_tensor(), count: fx.outputs.count)
        let rc = fn_model_run(m, inputs, &outputs)
        XCTAssertEqual(rc, 0, String(cString: fn_model_error(m)), file: file, line: line)
        guard rc == 0 else { return }
        defer { outputs.forEach { fn_free($0.data) } }
        for k in 0..<fx.outputs.count {
            let name = String(cString: fn_model_output_name(m, Int32(k)))
            let want = try XCTUnwrap(fx.outputs.first { $0.name == name })
            let got = outputs[k]
            let dims = withUnsafeBytes(of: got.dims) { Array($0.bindMemory(to: Int64.self).prefix(Int(got.rank))) }
            XCTAssertEqual(dims, want.dims, "\(name): shape", file: file, line: line)
            guard dims == want.dims else { continue }
            let n = want.values.count
            var worst = 0.0
            for i in 0..<n {
                let v: Double = switch got.type {
                case 1: Double(got.data.load(fromByteOffset: i * 4, as: Float.self))
                case 6: Double(got.data.load(fromByteOffset: i * 4, as: Int32.self))
                case 7: Double(got.data.load(fromByteOffset: i * 8, as: Int64.self))
                default: Double(got.data.load(fromByteOffset: i, as: UInt8.self))
                }
                let w = want.values[i]
                worst = max(worst, abs(v - w) / max(1, abs(w)))
            }
            let tolerance = want.type == "float" ? 2e-5 : 0
            XCTAssertLessThanOrEqual(worst, tolerance, "\(name): differs from ONNX Runtime by \(worst)", file: file, line: line)
        }
    }

    func testOperatorsMatchONNXRuntime() throws {
        try runOps(path: Self.fixtures.appendingPathComponent("ops.onnx").path)
    }

    func testPreparedModelMatchesAndMapsItsWeights() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-neural-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let prepared = dir.appendingPathComponent("ops.fnm").path
        var err = [CChar](repeating: 0, count: 512)
        var sha = [UInt8](repeating: 7, count: 32)
        XCTAssertEqual(fn_prepare_model(Self.fixtures.appendingPathComponent("ops.onnx").path, prepared, &sha, &err, err.count), 0,
                       String(cString: err))
        var back = [UInt8](repeating: 0, count: 32)
        var size: UInt64 = 0
        XCTAssertEqual(fn_prepared_info(prepared, &back, &size), 1)
        XCTAssertEqual(back, sha)
        XCTAssertEqual(size, 8722)
        XCTAssertEqual(fn_prepared_info(Self.fixtures.appendingPathComponent("ops.onnx").path, &back, &size), 0)
        try runOps(path: prepared)
        // preparing a prepared file is refused
        XCTAssertNotEqual(fn_prepare_model(prepared, prepared + "2", nil, &err, err.count), 0)
    }

    func testWhatCannotRunIsRefusedAtLoad() throws {
        var err = [CChar](repeating: 0, count: 512)
        let dir = FileManager.default.temporaryDirectory
        let junk = dir.appendingPathComponent("fasih-neural-junk-\(UUID().uuidString).onnx")
        try Data("not a model at all, just text".utf8).write(to: junk)
        defer { try? FileManager.default.removeItem(at: junk) }
        XCTAssertEqual(fn_model_check(junk.path, &err, err.count), 0)
        XCTAssertFalse(String(cString: err).isEmpty)
        XCTAssertEqual(fn_model_check("/nonexistent/model.onnx", &err, err.count), 0)
        XCTAssertEqual(fn_model_check(Self.fixtures.appendingPathComponent("ops.onnx").path, &err, err.count), 1)
        // an operator this runner lacks: the fixture with one op_type renamed
        var bytes = try Data(contentsOf: Self.fixtures.appendingPathComponent("ops.onnx"))
        let tanh = Data("Tanh".utf8)
        let r = try XCTUnwrap(bytes.range(of: tanh))
        bytes.replaceSubrange(r, with: Data("Tank".utf8))
        let renamed = dir.appendingPathComponent("fasih-neural-tank-\(UUID().uuidString).onnx")
        try bytes.write(to: renamed)
        defer { try? FileManager.default.removeItem(at: renamed) }
        XCTAssertEqual(fn_model_check(renamed.path, &err, err.count), 0)
        XCTAssertTrue(String(cString: err).contains("Tank"), String(cString: err))
    }

    // MARK: - resampler

    private func tone(_ hz: Double, rate: Int, seconds: Double) -> [Float] {
        (0..<Int(Double(rate) * seconds)).map { Float(0.5 * sin(2 * .pi * hz * Double($0) / Double(rate))) }
    }

    private func rms(_ x: ArraySlice<Float>) -> Double {
        sqrt(x.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count)))
    }

    func testResamplerKeepsLengthToneAndLevel() throws {
        for (from, to) in [(22050, 24000), (44100, 24000), (24000, 22050)] {
            let r = try XCTUnwrap(NeuralResampler(from: from, to: to))
            let x = tone(1000, rate: from, seconds: 1)
            // fed in uneven blocks, as the voice gives them
            var y: [Float] = []
            var at = 0
            for size in [1, 100, 5000, 37, 20000] where at < x.count {
                let end = min(x.count, at + size)
                y += r.process(Array(x[at..<end]))
                at = end
            }
            y += r.process(Array(x[at...]), flush: true)
            XCTAssertEqual(y.count, Int((Double(x.count) * Double(to) / Double(from)).rounded(.up)), "\(from) -> \(to)")
            // the same tone, delayed by nothing: compare with the ideal one away from the edges
            let ideal = tone(1000, rate: to, seconds: 1)
            let mid = to / 4..<(3 * to / 4)
            let errRMS = rms(ArraySlice(zip(y[mid], ideal[mid]).map { $0 - $1 }))
            XCTAssertLessThan(errRMS, 1e-3, "\(from) -> \(to): error \(errRMS)")
            XCTAssertEqual(rms(y[mid]), rms(ideal[mid]), accuracy: 1e-3)
        }
    }

    func testResamplerRemovesWhatTheLowerRateCannotCarry() throws {
        // 44.1 kHz to 24 kHz: a 15 kHz tone would fold back to 9 kHz
        let r = try XCTUnwrap(NeuralResampler(from: 44100, to: 24000))
        let y = r.process(tone(15000, rate: 44100, seconds: 1), flush: true)
        let level = rms(y[6000..<18000]) / (0.5 / sqrt(2))
        XCTAssertLessThan(20 * log10(level), -70, "alias at \(20 * log10(level)) dB")
    }

    // MARK: - settings, ids and the store

    func testRateAndPitchMappingIsUpstreams() {
        let p = NeuralProsody.parameters(rate: 50, pitch: 50, volume: 50)
        XCTAssertEqual(p.pace, 1)
        XCTAssertEqual(p.tempo, 1)
        XCTAssertEqual(p.pitchMultiplier, 1)
        XCTAssertEqual(p.gain, 1)
        // test_neural.py: Rate boost at 100: the model at most 1.5x, the rest by WSOLA (4.6x in all)
        let b = NeuralProsody.parameters(rate: 100, pitch: 50, volume: 50, rateBoost: true)
        XCTAssertEqual(b.pace, 1.5)
        XCTAssertEqual(b.pace * b.tempo, 4.6, accuracy: 0.01)
        let slow = NeuralProsody.parameters(rate: 0, pitch: 100, volume: 0)
        XCTAssertEqual(slow.pace, 0.5, accuracy: 1e-12)
        XCTAssertEqual(slow.tempo, 1)
        XCTAssertEqual(slow.pitchMultiplier, pow(2, 50.0 / 120), accuracy: 1e-12)
        XCTAssertEqual(slow.gain, 0.25, accuracy: 1e-12)    // 2.22: the RHVoice voices' curve, no longer silent at 0
        XCTAssertEqual(NeuralProsody.parameters(rate: 50, pitch: 50, volume: 100).gain, 2.0, accuracy: 1e-12)
        // tests/test_neural.py (a9dbbe7, PR #11): the RHVoice voices' volume curve
        for (volume, db) in [(0, -12.04), (10, -7.96), (25, -4.08), (50, 0.0), (75, 3.52), (100, 6.02)] {
            XCTAssertEqual(20 * log10(NeuralProsody.volumeGain(volume)), db, accuracy: 0.05, "volume \(volume)")
        }
        let gains = (0...100).map(NeuralProsody.volumeGain)
        XCTAssertTrue(zip(gains, gains.dropFirst()).allSatisfy { $0 < $1 }, "rises with the volume")
        XCTAssertEqual(NeuralProsody.volumeGain(-5), NeuralProsody.volumeGain(0))
        XCTAssertEqual(NeuralProsody.volumeGain(150), NeuralProsody.volumeGain(100))
        XCTAssertEqual(NeuralProsody.parameters(rate: 50, pitch: 50, volume: 10).gain, NeuralProsody.volumeGain(10))
    }

    func testVoiceIDs() {
        XCTAssertEqual(NeuralVoiceInfo.parse("neural:mixer128:3")?.model, "mixer128")
        XCTAssertEqual(NeuralVoiceInfo.parse("neural:mixer128:3")?.speaker, 3)
        XCTAssertEqual(NeuralVoiceInfo.parse("neural:en-mixer80:0")?.model, "en-mixer80")
        XCTAssertNil(NeuralVoiceInfo.parse("Riad"))
        XCTAssertNil(NeuralVoiceInfo.parse("Neural Riad"))
        XCTAssertEqual(NeuralVoiceInfo.id(model: "fastpitch", speaker: 2), "neural:fastpitch:2")
    }

    func testCatalogueIsUpstreams() {
        XCTAssertEqual(NeuralCatalog.models.map(\.id), ["mixer128", "mixer80", "fastpitch", "khaled", "en-mixer128", "en-mixer80", "en-mixer384"])
        XCTAssertEqual(NeuralCatalog.models.map(\.order), NeuralCatalog.models.map(\.order).sorted())
        XCTAssertEqual(NeuralCatalog.vocoders.map(\.id), ["vocos22", "vocos44"])
        for item in NeuralCatalog.items {
            XCTAssertFalse(item.files.isEmpty)
            XCTAssertFalse(item.licenses.isEmpty, item.id)
            for f in item.files {
                XCTAssertEqual(f.url.scheme, "https")
                // Hugging Face's are pinned to a revision; a release's file only by its SHA-256
                XCTAssertTrue(f.url.path.contains("/resolve/") || f.url.host == "github.com", "\(f.url)")
                XCTAssertEqual(f.sha256.count, 64)
            }
            if item.kind == .model {
                XCTAssertEqual(item.gainDB.count, item.speakers.count, item.id)
            } else {
                XCTAssertNotNil(item.sampleRate)
                XCTAssertNotNil(item.hop)
            }
        }
        XCTAssertEqual(NeuralCatalog.item("fastpitch")?.size, 187_215_347)
    }

    /// Khaled Neural (3.0): one download that holds two files, one voice named as the person is, not numbered.
    func testKhaledIsOneVoice() throws {
        let khaled = try XCTUnwrap(NeuralCatalog.item("khaled"))
        XCTAssertTrue(khaled.isOneVoice)
        XCTAssertTrue(khaled.readsLetters)
        XCTAssertEqual(khaled.downloads.map(\.name), ["khaled-neural.zip"])
        XCTAssertEqual(khaled.size, 11_078_343)
        XCTAssertEqual(khaled.architecture, "MixerTTS")
        XCTAssertEqual(khaled.gender, "male")
        for item in NeuralCatalog.items where item.id != "khaled" {
            XCTAssertFalse(item.isOneVoice, item.id)
            XCTAssertEqual(item.downloads, item.files, item.id)
        }
    }

    /// `denoise_strength` and the fastest pace of the model itself (upstream's "Neural voice settings").
    func testTheSettingsAreUpstreams() {
        XCTAssertEqual(NeuralSound().noiseReduction, 0, "none unless asked for; upstream starts with 10")
        XCTAssertFalse(NeuralSound().waitBeforeSpeaking)
        let usual = NeuralSound(noiseReduction: 10)
        XCTAssertEqual(usual.denoise.strength, 0.025, accuracy: 1e-12)
        XCTAssertEqual(usual.denoise.gain, 1, accuracy: 1e-12)
        XCTAssertEqual(usual.maximumPace, 1.5)
        XCTAssertEqual(NeuralSound(noiseReduction: 60).denoise.strength, 0.15, accuracy: 1e-12)
        XCTAssertEqual(NeuralSound(noiseReduction: 60).denoise.gain, 1.2284995450954361, accuracy: 1e-12)
        XCTAssertEqual(NeuralSound(noiseReduction: 0).denoise.strength, 0)
        XCTAssertEqual(NeuralSound(noiseReduction: 900, maximumPaceTenths: 90), NeuralSound(noiseReduction: 100, maximumPaceTenths: 20))
        XCTAssertEqual(NeuralSound(noiseReduction: -1, maximumPaceTenths: 0), NeuralSound(noiseReduction: 0, maximumPaceTenths: 10))
        for (top, boost, scale) in [(1.0, true, 1.0), (1.5, true, 1.14), (2.0, false, 1.0), (2.0, true, 1.15)] {
            let p = NeuralProsody.parameters(rate: 100, pitch: 50, volume: 50, rateBoost: boost, paceScale: scale, maximumPace: top)
            XCTAssertEqual(p.pace, top, accuracy: 1e-12)
            XCTAssertEqual(p.pace * p.tempo, 2 * (boost ? 2.3 : 1) * scale, accuracy: 1e-9)
        }
    }

    /// A prepared copy's header with a given source SHA-256 and size, standing for an installed model.
    private func fakePrepared(_ file: NeuralFile, at url: URL) throws {
        var h = Data(count: 16384)
        h.replaceSubrange(0..<8, with: Data("FASIHNN1".utf8))
        h.replaceSubrange(8..<12, with: withUnsafeBytes(of: UInt32(1).littleEndian) { Data($0) })
        h.replaceSubrange(48..<56, with: withUnsafeBytes(of: UInt64(file.size).littleEndian) { Data($0) })
        var sha = [UInt8]()
        var it = file.sha256.makeIterator()
        while let a = it.next(), let b = it.next() { sha.append(UInt8(String([a, b]), radix: 16)!) }
        h.replaceSubrange(56..<88, with: sha)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try h.write(to: url)
    }

    func testNoVoiceUntilAModelAndAVocoderAreInstalled() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-neural-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NeuralStore(folder: dir)
        XCTAssertEqual(store.voices(), [])
        XCTAssertEqual(store.installedItems, [])
        let mixer = NeuralCatalog.item("mixer128")!, vocos = NeuralCatalog.item("vocos22")!
        try fakePrepared(mixer.files[0], at: store.url(of: mixer.files[0], in: mixer))
        XCTAssertTrue(store.isInstalled(mixer))
        XCTAssertEqual(store.voices(), [], "a model but no vocoder: still no neural voice")
        // a vocoder made from another file than the pinned one is not installed
        var other = vocos.files[0]
        other = NeuralFile(url: other.url, sha256: String(repeating: "0", count: 64), size: other.size, name: other.name)
        try fakePrepared(other, at: store.url(of: vocos.files[0], in: vocos))
        XCTAssertFalse(store.isInstalled(vocos))
        XCTAssertEqual(store.voices(), [])
        try fakePrepared(vocos.files[0], at: store.url(of: vocos.files[0], in: vocos))
        XCTAssertEqual(store.voices().map(\.id), (0..<4).map { "neural:mixer128:\($0)" })
        XCTAssertEqual(store.voices().map(\.name), ["Mixer 1", "Mixer 2", "Mixer 3", "Mixer 4"])
        XCTAssertEqual(store.vocoder()?.id, "vocos22")
        XCTAssertEqual(store.vocoder(preferring: "vocos44")?.id, "vocos22")
        try store.remove(vocos)
        XCTAssertEqual(store.voices(), [])
    }

    func testAWrongDownloadIsRefused() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-neural-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NeuralStore(folder: dir.appendingPathComponent("store"))
        let fake = dir.appendingPathComponent("mixer80.onnx")
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent("ops.onnx"), to: fake)
        let item = NeuralCatalog.item("mixer80")!
        XCTAssertThrowsError(try store.install(item, from: [fake])) { e in
            guard case NeuralError.checksumMismatch = e else { return XCTFail("\(e)") }
        }
        XCTAssertFalse(store.isInstalled(item))
        XCTAssertEqual(try NeuralStore.sha256(of: fake), try NeuralStore.sha256(of: Self.fixtures.appendingPathComponent("ops.onnx")))
    }
}
