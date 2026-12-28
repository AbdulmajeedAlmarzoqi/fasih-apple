import AVFoundation
import COpus
@testable import FasihConvert
import FasihKit
import Foundation
import XCTest

/// The converted file's player: each format the conversion writes read a block at a time and sought to the sample
/// (the system's decoders for MP3, M4A and WAV; libopus with the page reader for Ogg Opus), the engine that plays them
/// (rendered offline), and the player's model (with a stand-in output).
final class PreviewSourceTests: XCTestCase {
    static let rate = EncoderTests.rate
    var dir: URL!

    override class func setUp() {
        FasihPaths.overrideBundleData = ConversionTests.root.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    /// About 50 seconds of Fasih's speech (Aseel, Arabic and English), 16-bit at 24 kHz: what the seek tests play, as a
    /// person would (a pure tone is no test of Opus's seeks: its decoder, started afresh, settles on it only slowly).
    static let speech: [Int16] = {
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "Aseel"), settings: FasihSettings())
        let writer = ConversionTests.MemoryWriter()
        _ = try? AudioConversion(text: ConversionTests.bilingual + "\n\n" + ConversionTests.bilingual, factory: factory,
                                 workers: 4).run(into: writer)
        return writer.samples
    }()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-preview-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// A file of `samples` in `settings`, written in uneven chunks as a conversion writes.
    func write(_ settings: AudioFileSettings, _ samples: [Int16], name: String) throws -> URL {
        let url = dir.appendingPathComponent(name + "." + settings.format.fileExtension)
        let w = try AudioFileWriters.make(settings, url: url, sampleRate: Self.rate)
        var i = 0, step = 1
        while i < samples.count {
            let n = min(samples.count - i, 37 * step % 3001 + 1)
            try samples[i..<i + n].withUnsafeBufferPointer { try w.write($0) }
            i += n
            step += 1
        }
        try w.finish()
        return url
    }

    /// Everything from the source's current position, in blocks of `block` frames (channel 0).
    static func readAll(_ s: PreviewSource, block: AVAudioFrameCount = 6000) throws -> [Float] {
        var out: [Float] = []
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: s.format, frameCapacity: block))
        while true {
            try s.read(into: buf)
            if buf.frameLength == 0 { break }
            out += UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength))
        }
        return out
    }

    static func read(_ s: PreviewSource, from frame: Int64, count: AVAudioFrameCount) throws -> [Float] {
        try s.seek(to: frame)
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: s.format, frameCapacity: count))
        try s.read(into: buf)
        return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
    }

    /// The shift of `got` (from `start` in the file) against `reference` that matches best, within 40 samples.
    static func bestLag(_ got: ArraySlice<Float>, _ reference: [Float], at start: Int) -> Int {
        (-40...40).min { a, b in
            relativeError(got, reference[(start + a)..<(start + a + got.count)])
                < relativeError(got, reference[(start + b)..<(start + b + got.count)])
        } ?? 99
    }

    /// The error of `got` against `reference`, relative to the reference's level.
    static func relativeError(_ got: ArraySlice<Float>, _ reference: ArraySlice<Float>) -> Double {
        var d = 0.0, e = 0.0
        for (a, b) in zip(got, reference) {
            d += Double(a - b) * Double(a - b)
            e += Double(b) * Double(b)
        }
        return sqrt(d / max(e, 1e-12))
    }

    // MARK: - MP3, M4A, WAV: the system's decoders

    func testSystemFormatsReadAndSeekToTheSample() throws {
        let s = EncoderTests.signal(seconds: 6.3)
        for settings in [AudioFileSettings(format: .wav), AudioFileSettings(format: .m4a, bitrate: 48),
                         AudioFileSettings(format: .mp3, bitrate: 64), AudioFileSettings(format: .mp3, bitrate: 32)] {
            let name = "\(settings.format.rawValue)-\(settings.bitrate ?? 0)"
            let url = try write(settings, s, name: name)
            let source = try PreviewSources.open(url)
            XCTAssertTrue(source is SystemAudioSource, name)
            XCTAssertEqual(source.format.sampleRate, 24000, name)
            XCTAssertEqual(source.format.channelCount, 1, name)
            // the encoders' priming and padding are left out: the length is the sound's
            XCTAssertEqual(source.length, Int64(s.count), name)
            let all = try Self.readAll(source)
            XCTAssertEqual(all.count, s.count, name)
            if settings.format == .wav {
                for i in stride(from: 0, to: s.count, by: 101) { XCTAssertEqual(all[i], Float(s[i]) / 32768, accuracy: 1e-6) }
            }
            // a seek reads the very samples that reading from the start gives there
            for frame in [0, 1, 575, 576, 1105, 24000, 77777, s.count / 2, s.count - 4800, s.count - 1] {
                let got = try Self.read(source, from: Int64(frame), count: 4800)
                XCTAssertEqual(got.count, min(4800, s.count - frame), "\(name) at \(frame)")
                // (Apple's AAC decoder may round the last bit differently after a seek)
                XCTAssertLessThan(PreviewEngineTests.largestDifference(got, all[frame..<frame + got.count]), 1e-6,
                                  "\(name) at \(frame)")
            }
            XCTAssertEqual(try Self.read(source, from: Int64(s.count), count: 100).count, 0, name)
            XCTAssertEqual(try Self.read(source, from: Int64(s.count) + 500, count: 100).count, 0, name)
            XCTAssertLessThan(PreviewEngineTests.largestDifference(try Self.read(source, from: -20, count: 10), all[0..<10]), 1e-6, name)
        }
    }

    // MARK: - Ogg Opus: libopus and the page reader

    /// What libopus decodes from the file's packets in order, at 24 kHz, the pre-skip dropped and the end trimmed:
    /// what the player must give.
    static func referenceOpus(_ url: URL) throws -> [Float] {
        let pages = try EncoderTests.oggPages(Array(try Data(contentsOf: url)))
        let head = pages[0].packets[0]
        let preSkip = Int(UInt16(head[10]) | UInt16(head[11]) << 8) / 2
        let end = Int(pages.last!.granule) / 2
        var err: Int32 = 0
        let dec = try XCTUnwrap(opus_decoder_create(24000, 1, &err))
        defer { opus_decoder_destroy(dec) }
        var all: [Float] = []
        var pcm = [Float](repeating: 0, count: 2880)
        for page in pages.dropFirst(2) {
            for packet in page.packets {
                let n = packet.withUnsafeBufferPointer { opus_decode_float(dec, $0.baseAddress, Int32($0.count), &pcm, 2880, 0) }
                XCTAssertEqual(n, 480)
                all += pcm[0..<Int(n)]
            }
        }
        return Array(all[preSkip..<end])
    }

    func testOggOpusLengthPreSkipAndEndTrim() throws {
        let s = EncoderTests.signal(seconds: 5.37)
        for kbps in AudioFileFormat.opus.bitrates {
            let url = try write(AudioFileSettings(format: .opus, bitrate: kbps), s, name: "opus\(kbps)")
            let source = try PreviewSources.open(url)
            XCTAssertTrue(source is OggOpusSource)
            XCTAssertEqual(source.format.sampleRate, 24000, "the file's own rate")
            XCTAssertEqual(source.format.channelCount, 1)
            XCTAssertEqual(source.length, Int64(s.count), "\(kbps) kbps: exactly the sound written")
            let reference = try Self.referenceOpus(url)
            XCTAssertEqual(reference.count, s.count)
            // in blocks of any size, the same samples as libopus decoding the whole file
            for block: AVAudioFrameCount in [6000, 479, 4096] {
                try source.seek(to: 0)
                XCTAssertEqual(try Self.readAll(source, block: block), reference, "\(kbps) kbps, blocks of \(block)")
            }
            // the sound written comes out in time: the pre-skip dropped, not the sound
            let original = s.map { Float($0) / 32768 }
            // (libopus's own delay at 24 kHz is the pre-skip to within a sample)
            XCTAssertLessThanOrEqual(abs(Self.bestLag(reference[2400..<s.count - 2400], original, at: 2400)), 1, "\(kbps) kbps")
            XCTAssertEqual(EncoderTests.rms(reference), EncoderTests.rms(original), accuracy: EncoderTests.rms(original) * 0.2)
        }
    }

    /// What libopus gives when it decodes from the start of audio page `index` with a fresh decoder (as after a seek):
    /// the frames from `from` on (the stream's timeline), `count` of them.
    static func freshDecode(_ url: URL, fromPage index: Int, from: Int, count: Int) throws -> [Float] {
        let pages = try EncoderTests.oggPages(Array(try Data(contentsOf: url)))
        let head = pages[0].packets[0]
        let preSkip = Int(UInt16(head[10]) | UInt16(head[11]) << 8)
        var err: Int32 = 0
        let dec = try XCTUnwrap(opus_decoder_create(24000, 1, &err))
        defer { opus_decoder_destroy(dec) }
        // the page before says where these packets start
        var first = (Int(pages[index - 1].granule) - preSkip) / 2
        var out: [Float] = []
        var pcm = [Float](repeating: 0, count: 2880)
        for page in pages[index...] {
            for packet in page.packets {
                let n = Int(packet.withUnsafeBufferPointer { opus_decode_float(dec, $0.baseAddress, Int32($0.count), &pcm, 2880, 0) })
                for i in 0..<n where first + i >= from { out.append(pcm[i]) }
                first += n
                if out.count >= count { return Array(out.prefix(count)) }
            }
        }
        return out
    }

    func testOggOpusSeeksToTheSample() throws {
        // 70 seconds: over 64 KB at 32 kbps, so a seek bisects the file
        let s = EncoderTests.signal(seconds: 70)
        let url = try write(AudioFileSettings(format: .opus, bitrate: 32), s, name: "long")
        XCTAssertGreaterThan(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0, 200_000)
        let source = try PreviewSources.open(url)
        XCTAssertEqual(source.length, Int64(s.count))
        let reference = try Self.referenceOpus(url)
        let pages = try EncoderTests.oggPages(Array(try Data(contentsOf: url)))
        XCTAssertGreaterThan(pages.count, 60)
        for frame in [0, 1, 479, 480, 481, 1919, 3600, 24000 * 3 + 7, 24000 * 17, 24000 * 31 + 333, 24000 * 44 + 240,
                      s.count / 2, s.count - 24000 * 2, s.count - 4800, s.count - 481, s.count - 1] {
            let got = try Self.read(source, from: Int64(frame), count: 4800)
            XCTAssertEqual(got.count, min(4800, s.count - frame), "at \(frame)")
            // the page a seek must start from: the last one that ends a second or more before the target
            let target = 312 + frame * 2 - Int(OggOpusSource.preRoll)
            let index = pages.indices.dropFirst(2).last { pages[$0].granule <= target }.map { $0 + 1 } ?? 2
            // exactly the samples libopus gives from there, from the target on: the seek is exact to the sample
            let expected = try Self.freshDecode(url, fromPage: index, from: frame, count: got.count)
            XCTAssertEqual(got, expected, "at \(frame)")
        }
        // reading on after a seek goes to the end exactly
        try source.seek(to: Int64(s.count) - 30_000)
        XCTAssertEqual(try Self.readAll(source).count, 30_000)
        XCTAssertEqual(try Self.read(source, from: Int64(s.count), count: 10).count, 0)
        XCTAssertEqual(try Self.read(source, from: Int64(s.count) + 99, count: 10).count, 0)
        // seeking back to the start gives the start exactly, as reading from the start does
        XCTAssertEqual(try Self.read(source, from: 0, count: 9600), Array(reference[0..<9600]))
    }

    /// With speech, a seek sounds as playing through does: the second decoded before the target settles the decoder.
    func testOggOpusSeeksSoundAsPlayedThrough() throws {
        let s = Self.speech
        XCTAssertGreaterThan(s.count, 24000 * 30)
        for kbps in [16, 32, 64] {
            let url = try write(AudioFileSettings(format: .opus, bitrate: kbps), s, name: "speech\(kbps)")
            let source = try PreviewSources.open(url)
            XCTAssertEqual(source.length, Int64(s.count))
            let reference = try Self.referenceOpus(url)
            XCTAssertEqual(try Self.readAll(source), reference, "\(kbps) kbps: played through")
            var worst = 0.0, loudest = 0.0, seeks = 0
            for frame in stride(from: 12_345, to: s.count - 24000, by: 24000 * 2 + 1237) {
                let got = try Self.read(source, from: Int64(frame), count: 12000)
                XCTAssertEqual(got.count, 12000)
                for w in stride(from: 0, to: 12000, by: 2400) {
                    let want = reference[(frame + w)..<(frame + w + 2400)]
                    let level = EncoderTests.rms(want)
                    guard level > 0.01 else { continue }
                    worst = max(worst, Self.relativeError(got[w..<w + 2400], want))
                    loudest = max(loudest, EncoderTests.rms(got[w..<w + 2400]) / level)
                }
                seeks += 1
            }
            print(String(format: "[preview] Opus %d kbps, %d seeks into speech: largest difference %.3f, level at most %.3f×",
                         kbps, seeks, worst, loudest))
            XCTAssertLessThan(worst, 0.1, "\(kbps) kbps")
            XCTAssertLessThan(loudest, 1.1, "\(kbps) kbps")
        }
    }

    func testOggOpusSeeksQuicklyInALongFile() throws {
        // twenty minutes of 16 kbps (tone, cheap to encode): about 2.4 MB, 1,200 pages
        let minute = EncoderTests.signal(seconds: 60)
        let url = dir.appendingPathComponent("book.opus")
        let w = try AudioFileWriters.make(AudioFileSettings(format: .opus, bitrate: 16), url: url, sampleRate: Self.rate)
        for _ in 0..<20 { try w.write(minute) }
        try w.finish()
        let source = try PreviewSources.open(url)
        XCTAssertEqual(source.length, Int64(minute.count * 20))
        let start = Date()
        var frames = 0
        for i in 0..<100 {
            let frame = Int64(i * 7919 * 24) % source.length
            frames += try Self.read(source, from: frame, count: 2400).count
        }
        let elapsed = Date().timeIntervalSince(start)
        print(String(format: "[preview] 100 seeks in a 20-minute Opus file: %.3f s", elapsed))
        XCTAssertGreaterThan(frames, 200_000)
        XCTAssertLessThan(elapsed, 2)
    }

    /// A page whose checksum fails is skipped: the rest plays, in time, and seeks still work.
    func testOggOpusWithADamagedPage() throws {
        let s = Self.speech
        let url = try write(AudioFileSettings(format: .opus, bitrate: 32), s, name: "damaged")
        let reference = try Self.referenceOpus(url)
        var data = try Data(contentsOf: url)
        let pages = try EncoderTests.oggPages(Array(data))
        var starts: [Int] = []
        var offset = 0
        for _ in pages {
            starts.append(offset)
            let nseg = Int(data[offset + 26])
            offset += 27 + nseg + data[(offset + 27)..<(offset + 27 + nseg)].reduce(0) { $0 + Int($1) }
        }
        // a byte in the middle of the sixth audio page (each about a second)
        let damaged = 7
        data[starts[damaged] + 400] ^= 0x5A
        try data.write(to: url)
        let source = try PreviewSources.open(url)
        XCTAssertEqual(source.length, Int64(s.count))
        let all = try Self.readAll(source)
        // the timeline is kept: the lost second is silence, and what follows is where it belongs, as loud as it was
        XCTAssertEqual(all.count, s.count)
        let lost = (Int(pages[damaged - 1].granule) - 312) / 2, found = (Int(pages[damaged].granule) - 312) / 2
        XCTAssertEqual(Array(all[0..<lost]), Array(reference[0..<lost]))
        XCTAssertEqual(EncoderTests.rms(all[(lost + 480)..<(found - 480)]), 0, "the damaged page's second")
        var checked = 0
        for w in stride(from: found + 4800, to: s.count - 2400, by: 2400) {
            let level = EncoderTests.rms(reference[w..<w + 2400])
            guard level > 0.02 else { continue }
            XCTAssertEqual(EncoderTests.rms(all[w..<w + 2400]), level, accuracy: level * 0.3, "at \(w)")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 100)
        // seeks past it are as exact as ever
        let got = try Self.read(source, from: Int64(found + 48000), count: 4800)
        XCTAssertLessThan(Self.relativeError(got[...], reference[(found + 48000)..<(found + 52800)]), 0.1)
    }

    /// A file cut short plays what it has.
    func testOggOpusCutShort() throws {
        let s = EncoderTests.signal(seconds: 6)
        let url = try write(AudioFileSettings(format: .opus, bitrate: 32), s, name: "cut")
        let data = try Data(contentsOf: url)
        try data.prefix(data.count * 2 / 3).write(to: url)
        let source = try PreviewSources.open(url)
        XCTAssertGreaterThan(source.length, 48000)
        XCTAssertLessThan(source.length, Int64(s.count))
        XCTAssertEqual(try Self.readAll(source).count, Int(source.length))
    }

    func testFilesThatCantBePlayed() throws {
        let garbage = dir.appendingPathComponent("garbage.mp3")
        try Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 37) }).write(to: garbage)
        XCTAssertThrowsError(try PreviewSources.open(garbage))
        let empty = dir.appendingPathComponent("empty.wav")
        try Data().write(to: empty)
        XCTAssertThrowsError(try PreviewSources.open(empty))
        XCTAssertThrowsError(try PreviewSources.open(dir.appendingPathComponent("missing.m4a")))
        let fakeOgg = dir.appendingPathComponent("fake.opus")
        try Data("OggS and then nothing that makes sense".utf8).write(to: fakeOgg)
        XCTAssertThrowsError(try PreviewSources.open(fakeOgg))
        // an Opus file with nothing but its headers
        let url = try write(AudioFileSettings(format: .opus, bitrate: 32), [], name: "silent")
        XCTAssertThrowsError(try PreviewSources.open(url))
    }
}

// MARK: - the engine

final class PreviewEngineTests: XCTestCase {
    var dir: URL!

    override class func setUp() {
        FasihPaths.overrideBundleData = ConversionTests.root.appendingPathComponent("Resources")
        FasihPaths.overrideSupport = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-tests-\(UUID().uuidString)")
    }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-preview-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// Renders from `frame` until the engine says the end was reached (and a little more: what the mixer still holds):
    /// what was rendered, and whether the end was reported.
    @MainActor
    func play(_ engine: PreviewEngine, from frame: Int64, rate: Double = 1, limit: Int) throws -> (audio: [Float], ended: Bool) {
        var ended = false
        engine.onEvent = { event in if event == .ended { ended = true } }
        engine.play(from: frame, rate: rate)
        var out: [Float] = []
        var after = 0
        while after < 2 && out.count < limit {
            engine.waitUntilIdle()
            guard let buf = try engine.renderOffline(4096) else {
                XCTFail("couldn't render")
                break
            }
            out += UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength))
            engine.waitUntilIdle()
            // Rendering 4,096 frames offline can take less than a single queue turn.
            // Let AVAudioPlayerNode's asynchronous completion and the main-thread end
            // event run before requesting the next slice, even under compiler load.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
            if ended { after += 1 }
        }
        return (out, ended)
    }

    /// The largest difference between two runs of samples (and whether their lengths match).
    static func largestDifference<A: Collection, B: Collection>(_ a: A, _ b: B) -> Float
        where A.Element == Float, B.Element == Float {
        guard a.count == b.count else { return .infinity }
        return zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) }
    }

    /// Every format a conversion writes, made by the converter with Aseel, played through the engine to the end: the
    /// samples heard are the file's, from any position, and the end is reported.
    @MainActor
    func testEveryFormatPlaysToTheEnd() throws {
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "Aseel"), settings: FasihSettings())
        for format in AudioFileFormat.allCases {
            let url = dir.appendingPathComponent("speech." + format.fileExtension)
            let writer = try AudioFileWriters.make(AudioFileSettings(format: format, title: "تجربة"), url: url,
                                                   sampleRate: factory.sampleRate)
            let summary = try AudioConversion(text: "مرحبًا بك في فصيح. هذه تجربة قصيرة للاستماع إلى الملف قبل مشاركته.",
                                              factory: factory, workers: 1).run(into: writer)
            try writer.finish()
            let source = try PreviewSources.open(url)
            let length = Int(source.length)
            XCTAssertEqual(Double(length) / source.format.sampleRate, summary.audioSeconds, accuracy: 0.001, "\(format)")
            let reference = try PreviewSourceTests.readAll(source)
            XCTAssertEqual(reference.count, length, "\(format)")
            XCTAssertGreaterThan(EncoderTests.rms(reference), 0.01, "\(format): sound")

            let engine = PreviewEngine(source: source, offline: true)
            XCTAssertEqual(engine.length, source.length)
            for start in [0, length / 3, length - 1000] {
                let (audio, ended) = try play(engine, from: Int64(start), limit: length + 48000)
                XCTAssertTrue(ended, "\(format) from \(start): the end was reported")
                // at 1× the samples pass unchanged (the mixer's unity gain may round the last bit): those the file gives
                // from there (for Opus, decoded from a second before, as a seek does)
                let expected = start == 0 ? reference
                    : try PreviewSourceTests.read(try PreviewSources.open(url), from: Int64(start), count: AVAudioFrameCount(length - start))
                XCTAssertEqual(expected.count, length - start)
                XCTAssertGreaterThanOrEqual(audio.count, length - start, "\(format) from \(start)")
                XCTAssertLessThan(Self.largestDifference(audio.prefix(length - start), expected), 1e-6, "\(format) from \(start)")
                XCTAssertEqual(EncoderTests.rms(audio.dropFirst(length - start)), 0, "\(format): silence after the end")
                engine.stop(then: nil)
            }
            engine.close()
            print(String(format: "[preview] %@: %.2f s, %@", format.rawValue, summary.audioSeconds, source.summary))
        }
    }

    /// While playing, the position follows what was rendered; a seek moves it there and plays from there; at 2× the
    /// file is played twice as fast.
    @MainActor
    func testPositionSeekAndSpeed() throws {
        let s = EncoderTests.signal(seconds: 12)
        let url = dir.appendingPathComponent("signal.wav")
        let w = try AudioFileWriters.make(AudioFileSettings(format: .wav), url: url, sampleRate: 24000)
        try w.write(s)
        try w.finish()
        let source = try PreviewSources.open(url)
        let reference = try PreviewSourceTests.readAll(source)
        let engine = PreviewEngine(source: source, offline: true)
        engine.play(from: 24000, rate: 1)
        engine.waitUntilIdle()
        XCTAssertEqual(engine.currentFrame, 24000, "before anything is rendered")
        for _ in 0..<10 { _ = try engine.renderOffline(4096) }
        engine.waitUntilIdle()
        // the player runs a slice ahead of the output (the mixer's)
        let lead = try XCTUnwrap(engine.currentFrame) - (24000 + 40960)
        XCTAssertGreaterThanOrEqual(lead, 0)
        XCTAssertLessThanOrEqual(lead, 4096)

        // a seek while playing: the position is the target at once, then the samples from there (after what the mixer
        // already held)
        engine.play(from: 100_000, rate: 1)
        XCTAssertEqual(engine.currentFrame, 100_000)
        engine.waitUntilIdle()
        let buf = try XCTUnwrap(try engine.renderOffline(4096))
        let heard = UnsafeBufferPointer(start: buf.floatChannelData![0], count: 4096)
        XCTAssertLessThan(Self.largestDifference(heard[Int(lead)...], reference[100_000..<(104_096 - Int(lead))]), 1e-6)
        engine.waitUntilIdle()
        XCTAssertEqual(try XCTUnwrap(engine.currentFrame) - 104_096, lead)

        // at another speed, the frames played for the time rendered (once the time-pitch unit has filled up)
        for rate in [2, 0.75, 1.5, 1.25] {
            engine.play(from: 24000, rate: rate)
            for _ in 0..<5 {
                _ = try engine.renderOffline(4096)
                engine.waitUntilIdle()
            }
            let before = try XCTUnwrap(engine.currentFrame)
            for _ in 0..<20 {
                _ = try engine.renderOffline(4096)
                engine.waitUntilIdle()
            }
            let advanced = Double(try XCTUnwrap(engine.currentFrame) - before)
            XCTAssertEqual(advanced, rate * 20 * 4096, accuracy: 4096 * 2, "\(rate)×")
        }

        // stopped: no position, and play again works
        engine.stop(then: nil)
        XCTAssertNil(engine.currentFrame)
        engine.play(from: 5, rate: 1)
        engine.waitUntilIdle()
        XCTAssertEqual(engine.currentFrame, 5)
        // past the end: clamped, and nothing to play
        engine.play(from: 10_000_000, rate: 1)
        engine.waitUntilIdle()
        XCTAssertEqual(engine.currentFrame, engine.length)
        engine.close()
        engine.play(from: 5, rate: 1)
        XCTAssertNil(engine.currentFrame, "closed: plays no more")
    }

    /// Commands as fast as they come, from the main thread, while the queue decodes: no crash, and the last one wins.
    @MainActor
    func testRapidCommands() throws {
        let s = EncoderTests.signal(seconds: 20)
        let url = dir.appendingPathComponent("rapid.opus")
        let w = try AudioFileWriters.make(AudioFileSettings(format: .opus, bitrate: 32), url: url, sampleRate: 24000)
        try w.write(s)
        try w.finish()
        let source = try PreviewSources.open(url)
        let engine = PreviewEngine(source: source, offline: true)
        for i in 0..<300 {
            switch i % 5 {
            case 0: engine.play(from: Int64(i * 1000), rate: 1)
            case 1: engine.setRate([0.75, 1.25, 2][i % 3])
            case 2: engine.stop(then: nil)
            case 3: engine.play(from: Int64(s.count - i), rate: 1.5)
            default: _ = engine.currentFrame
            }
        }
        engine.play(from: 48000, rate: 1)
        engine.waitUntilIdle()
        XCTAssertEqual(engine.currentFrame, 48000)
        let buf = try XCTUnwrap(try engine.renderOffline(4096))
        XCTAssertEqual(buf.frameLength, 4096)
        engine.close()
    }
}

// MARK: - the model

/// Plays nothing: records what it was asked, and its position is what the test sets.
final class StandInOutput: PreviewOutput {
    let sampleRate: Double = 24000
    let length: Int64
    let summary = "stand-in"
    var onEvent: (@MainActor (PreviewOutputEvent) -> Void)?
    var plays: [(frame: Int64, rate: Double)] = []
    var rates: [Double] = []
    var stops = 0
    var closed = false
    var playing = false
    /// Where it is while playing (the test moves it).
    var frame: Int64 = 0

    init(seconds: Double) { length = Int64(seconds * 24000) }

    func play(from frame: Int64, rate: Double) {
        plays.append((frame, rate))
        self.frame = min(max(0, frame), length)
        playing = true
    }

    func setRate(_ rate: Double) { rates.append(rate) }

    func stop(then stopped: (@MainActor () -> Void)?) {
        stops += 1
        playing = false
        if let stopped { DispatchQueue.main.async { MainActor.assumeIsolated { stopped() } } }
    }

    var currentFrame: Int64? { playing ? frame : nil }

    func close() {
        closed = true
        playing = false
    }
}

@MainActor
final class StandInHost: AudioPreviewHost {
    var allow = true
    var log: [String] = []
    func previewWillPlay(_ preview: AudioPreview) -> Bool { log.append("willPlay"); return allow }
    func previewDidStop(_ preview: AudioPreview) { log.append("stop") }
    func previewDidChange(_ preview: AudioPreview) { log.append("change") }
    func previewDidUnload(_ preview: AudioPreview) { log.append("unload") }
    func previewDidFail(_ preview: AudioPreview) { log.append("fail") }
}

@MainActor
final class AudioPreviewTests: XCTestCase {
    var output: StandInOutput!
    var host: StandInHost!
    var file: URL!

    override func setUp() async throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-preview-model-\(UUID().uuidString).wav")
        try Data("stand-in".utf8).write(to: file)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: file)
    }

    /// A preview with a 5-minute stand-in, loaded.
    func loaded(seconds: Double = 300) async throws -> AudioPreview {
        let output = StandInOutput(seconds: seconds)
        self.output = output
        let box = UncheckedBox(output)
        let preview = AudioPreview(open: { _ in box.value })
        host = StandInHost()
        preview.host = host
        XCTAssertEqual(preview.status, .empty)
        preview.load(file, title: "Title")
        XCTAssertEqual(preview.status, .loading)
        try await until { preview.status == .ready }
        XCTAssertEqual(preview.duration, seconds)
        XCTAssertEqual(preview.position, 0)
        XCTAssertFalse(preview.isPlaying)
        return preview
    }

    func until(_ condition: @escaping @MainActor () -> Bool, timeout: Double = 3) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < end else {
                XCTFail("timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testPlayPauseAndPosition() async throws {
        let preview = try await loaded()
        preview.play()
        XCTAssertTrue(preview.isPlaying)
        XCTAssertEqual(output.plays.last?.frame, 0)
        XCTAssertEqual(host.log, ["willPlay", "change"])
        output.frame = 24000 * 80
        preview.refresh()
        XCTAssertEqual(preview.position, 80)
        XCTAssertEqual(preview.currentTime, 80)
        preview.pause()
        XCTAssertFalse(preview.isPlaying)
        XCTAssertEqual(preview.position, 80)
        XCTAssertEqual(output.stops, 1)
        try await until { self.host.log.last == "stop" }
        // play goes on from there
        preview.play()
        XCTAssertEqual(output.plays.last?.frame, 24000 * 80)
        // a second play or pause does nothing
        preview.play()
        XCTAssertEqual(output.plays.count, 2)
        preview.pause()
        preview.pause()
        XCTAssertEqual(output.stops, 2)
    }

    func testRapidToggles() async throws {
        let preview = try await loaded()
        for i in 0..<101 {
            output.frame = Int64(i * 100)
            preview.togglePlayback()
        }
        XCTAssertTrue(preview.isPlaying)
        XCTAssertEqual(output.plays.count, 51)
        XCTAssertEqual(output.stops, 50)
        preview.pause()
        // the audio session is released once, after the last stop
        try await until { self.host.log.last == "stop" }
        XCTAssertFalse(preview.isPlaying)
    }

    func testSkipAndSeekStayWithinTheFile() async throws {
        let preview = try await loaded(seconds: 100)
        preview.skip(by: -15)
        XCTAssertEqual(preview.position, 0)
        preview.skip(by: 15)
        XCTAssertEqual(preview.position, 15)
        preview.skip(by: 15)
        XCTAssertEqual(preview.position, 30)
        preview.seek(to: 95)
        preview.skip(by: 15)
        XCTAssertEqual(preview.position, 100, "paused: at the end")
        preview.seek(to: -3)
        XCTAssertEqual(preview.position, 0)
        preview.seek(to: .nan)
        XCTAssertEqual(preview.position, 0)
        preview.seek(to: .infinity)
        XCTAssertEqual(preview.position, 0)
        preview.seek(to: 1e12)
        XCTAssertEqual(preview.position, 100)
        // play at the end: from the start
        preview.play()
        XCTAssertEqual(output.plays.last?.frame, 0)
        // skipping while playing moves the playback
        output.frame = 24000 * 50
        preview.skip(by: 15)
        XCTAssertEqual(output.plays.last?.frame, 24000 * 65)
        XCTAssertEqual(preview.position, 65)
        preview.skip(by: -15)
        XCTAssertEqual(output.plays.last?.frame, 24000 * 50)
        // rapid skips add up, before the output has moved
        for _ in 0..<3 { preview.skip(by: 15) }
        XCTAssertEqual(output.plays.last?.frame, 24000 * 95)
        // past the end while playing: as if it ended
        preview.skip(by: 15)
        XCTAssertFalse(preview.isPlaying)
        XCTAssertEqual(preview.position, 0)
    }

    func testTheEndGoesBackToTheStart() async throws {
        let preview = try await loaded(seconds: 10)
        preview.play()
        output.frame = 24000 * 9
        preview.refresh()
        XCTAssertEqual(preview.position, 9)
        output.onEvent?(.ended)
        XCTAssertFalse(preview.isPlaying)
        XCTAssertEqual(preview.position, 0)
        XCTAssertEqual(preview.currentTime, 0)
        // the watchdog: an end the output didn't report, after five seconds at the end (the output's latency may be
        // seconds long, AirPlay's)
        preview.play()
        XCTAssertEqual(output.plays.last?.frame, 0)
        output.frame = output.length
        for _ in 0..<AudioPreview.stalledLimit {
            preview.refresh()
            XCTAssertTrue(preview.isPlaying)
        }
        preview.refresh()
        XCTAssertFalse(preview.isPlaying)
        XCTAssertEqual(preview.position, 0)
        // and a playback that doesn't move stops where it is
        preview.play()
        output.frame = 24000 * 3
        for _ in 0...AudioPreview.stalledLimit { preview.refresh() }
        XCTAssertFalse(preview.isPlaying)
        XCTAssertEqual(preview.position, 3)
        XCTAssertEqual(host.log.last, "fail")
        // an end reported late (after a pause) changes nothing
        preview.play()
        output.frame = 24000 * 4
        preview.pause()
        output.onEvent?(.ended)
        XCTAssertEqual(preview.position, 4)
    }

    func testSpeed() async throws {
        let preview = try await loaded()
        XCTAssertEqual(preview.rate, 1)
        preview.setRate(1.3)
        XCTAssertEqual(preview.rate, 1.25)
        preview.setRate(7)
        XCTAssertEqual(preview.rate, 2)
        preview.setRate(0)
        XCTAssertEqual(preview.rate, 0.75)
        preview.setRate(0.75)
        XCTAssertEqual(output.rates, [1.25, 2, 0.75])
        preview.play()
        XCTAssertEqual(output.plays.last?.rate, 0.75)
        preview.setRate(1.5)
        XCTAssertEqual(output.rates.last, 1.5)
        XCTAssertTrue(preview.isPlaying, "speed changes while playing")
        XCTAssertEqual(AudioPreview.rates, [0.75, 1, 1.25, 1.5, 2])
    }

    func testScrubbing() async throws {
        let preview = try await loaded()
        preview.play()
        output.frame = 24000 * 10
        preview.beginScrubbing()
        preview.scrub(to: 120)
        XCTAssertEqual(preview.position, 120)
        XCTAssertEqual(output.plays.count, 1, "nothing sought while dragging")
        // the position shown stays where the finger is while playback goes on
        output.frame = 24000 * 11
        preview.refresh()
        XCTAssertEqual(preview.position, 120)
        preview.scrub(to: 500)
        XCTAssertEqual(preview.position, 300)
        preview.scrub(to: 200)
        preview.endScrubbing()
        XCTAssertFalse(preview.isScrubbing)
        XCTAssertEqual(output.plays.last?.frame, 24000 * 200)
        XCTAssertTrue(preview.isPlaying)
        // without a drag, scrub does nothing
        preview.scrub(to: 3)
        XCTAssertEqual(preview.position, 200)
    }

    func testHostRefusesToPlay() async throws {
        let preview = try await loaded()
        host.allow = false
        preview.play()
        XCTAssertFalse(preview.isPlaying)
        XCTAssertTrue(output.plays.isEmpty)
        XCTAssertEqual(host.log, ["willPlay", "fail"])
    }

    func testUnloadAndLoadAgain() async throws {
        let preview = try await loaded()
        preview.play()
        preview.unload()
        XCTAssertEqual(preview.status, .empty)
        XCTAssertFalse(preview.isPlaying)
        XCTAssertTrue(output.closed)
        XCTAssertEqual(preview.duration, 0)
        XCTAssertTrue(host.log.contains("unload"))
        // commands on nothing do nothing
        preview.play()
        preview.skip(by: 15)
        preview.seek(to: 3)
        preview.setRate(2)
        preview.beginScrubbing()
        XCTAssertFalse(preview.isPlaying)
        XCTAssertFalse(preview.isScrubbing)
        XCTAssertEqual(preview.position, 0)
    }

    func testAFileThatCantBeOpened() async throws {
        let preview = AudioPreview(open: { url in try PreviewEngine(url: url) })
        preview.load(file, title: "Damaged")
        try await until { preview.status != .loading }
        XCTAssertEqual(preview.status, .unavailable(.unreadable))
        preview.play()
        XCTAssertFalse(preview.isPlaying)
        let missing = file.deletingLastPathComponent().appendingPathComponent("missing-\(UUID().uuidString).wav")
        preview.load(missing, title: "Missing")
        try await until { preview.status != .loading }
        XCTAssertEqual(preview.status, .unavailable(.missing))
    }

    func testTheFileIsDeletedWhileLoaded() async throws {
        let preview = try await loaded()
        preview.play()
        try FileManager.default.removeItem(at: file)
        try await until { preview.status == .unavailable(.missing) }
        XCTAssertFalse(preview.isPlaying)
        XCTAssertTrue(output.closed)
        XCTAssertTrue(host.log.contains("unload"))
    }

    func testTheOutputChangesWhilePlaying() async throws {
        let preview = try await loaded()
        preview.play()
        output.frame = 24000 * 30
        output.onEvent?(.reconfigured)
        // it goes on, after a moment, from where it was
        XCTAssertTrue(preview.isPlaying)
        try await until { self.output.plays.count == 2 }
        XCTAssertEqual(output.plays.last?.frame, 24000 * 30)
        // paused meanwhile (headphones unplugged): it stays paused
        output.frame = 24000 * 40
        output.onEvent?(.reconfigured)
        preview.pause()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(output.plays.count, 2)
        XCTAssertFalse(preview.isPlaying)
        XCTAssertEqual(preview.position, 40)
        // a failure stops it, and the host hears of it
        preview.play()
        output.onEvent?(.failed)
        XCTAssertFalse(preview.isPlaying)
        XCTAssertEqual(host.log.last, "fail")
    }

    func testTheSameFileKeepsItsPlace() async throws {
        let preview = try await loaded()
        preview.seek(to: 42)
        preview.load(file, title: "New Title")
        XCTAssertEqual(preview.status, .ready)
        XCTAssertEqual(preview.position, 42)
        XCTAssertEqual(preview.title, "New Title")
    }

    // MARK: - times and words

    func testTimesAndWords() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(PreviewTime.spoken(80, locale: en), "1 minute, 20 seconds")
        XCTAssertEqual(PreviewTime.spoken(80.9, locale: en), "1 minute, 20 seconds")
        XCTAssertEqual(PreviewTime.spoken(0, locale: en), "0 seconds")
        XCTAssertEqual(PreviewTime.spoken(300, locale: en), "5 minutes")
        XCTAssertEqual(PreviewTime.spoken(3605, locale: en), "1 hour, 5 seconds")
        XCTAssertEqual(PreviewTime.spoken(-4, locale: en), "0 seconds")
        XCTAssertEqual(PreviewTime.clock(80, total: 300, locale: en), "1:20")
        XCTAssertEqual(PreviewTime.clock(0, total: 59, locale: en), "0:00")
        XCTAssertEqual(PreviewTime.clock(3723, total: 4000, locale: en), "1:02:03")
        XCTAssertEqual(PreviewTime.clock(5, total: 4000, locale: en), "0:00:05")
        XCTAssertEqual(PreviewTime.total(7.6), 8, "as the Duration row rounds it")
        XCTAssertEqual(PreviewTime.total(7.4), 7)
        XCTAssertEqual(PreviewTime.remaining(0, of: 7.6), 8)
        XCTAssertEqual(PreviewTime.remaining(80.4, of: 300.9), 221)
        XCTAssertEqual(PreviewTime.remaining(80.4, of: 300.2), 220)
        XCTAssertEqual(PreviewTime.remaining(400, of: 300), 0)
        XCTAssertEqual(PreviewTime.speed(1, locale: en), "1×")
        XCTAssertEqual(PreviewTime.speed(1.25, locale: en), "1.25×")
        XCTAssertEqual(PreviewTime.speed(0.75, locale: en), "0.75×")
        XCTAssertEqual(PreviewTime.speed(1.5, locale: en), "1.5×")
        let ar = Locale(identifier: "ar_SA")
        let spoken = PreviewTime.spoken(80, locale: ar)
        XCTAssertTrue(spoken.contains("دقيقة"), spoken)
        XCTAssertTrue(spoken.contains("ثانية"), spoken)
        print("[preview] Arabic: \(spoken); \(PreviewTime.clock(80, total: 300, locale: ar)); \(PreviewTime.speed(1.25, locale: ar))")
    }
}

/// Hands a non-Sendable value to a closure that must be (the stand-in output, made before the preview opens it).
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
