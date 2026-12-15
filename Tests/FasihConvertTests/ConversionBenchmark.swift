import Darwin
import FasihEngine
@testable import FasihConvert
import FasihKit
import Foundation
import XCTest

/// How fast a conversion is, and how much memory its engines take: seconds of speech made per second, with one voice
/// and with several, for a compact voice (Aseel) and a premium one. Opt-in, in release:
///   FASIH_CONVERT_BENCHMARK=1 [FASIH_PREMIUM_VOICE=<a premium voice's data folder>] [FASIH_PREMIUM_MAP=write] \
///   swift test -c release --filter ConversionBenchmark
/// Run each test alone (--filter ConversionBenchmark/testPremiumVoice) for the footprints of one voice kind.
final class ConversionBenchmark: XCTestCase {
    override class func setUp() { ConversionTests.setUp() }

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["FASIH_CONVERT_BENCHMARK"] != nil else {
            throw XCTSkip("set FASIH_CONVERT_BENCHMARK=1")
        }
    }

    static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    /// The highest footprint while `body` runs, sampled every 20 ms.
    static func peak<T>(_ body: () throws -> T) rethrows -> (T, Double) {
        let shared = PeakSampling(highest: footprint())
        let sampler = Thread {
            while true {
                shared.lock.lock()
                let go = shared.running
                shared.highest = max(shared.highest, footprint())
                shared.lock.unlock()
                if !go { break }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        sampler.start()
        let result = try body()
        shared.lock.lock()
        shared.running = false
        shared.highest = max(shared.highest, footprint())
        let h = shared.highest
        shared.lock.unlock()
        return (result, h)
    }

    /// About 6,000 characters of Fasih's Arabic documentation (some English inside): some 8 minutes of speech.
    static var text: String {
        let all = (try? String(contentsOf: ConversionTests.root.appendingPathComponent("Tests/Corpus/docs_ar.txt"), encoding: .utf8)) ?? ""
        return String(all.prefix(6000))
    }

    func measure(_ name: String, factory: EngineRendererFactory, workers: [Int]) throws {
        // the engines' memory: each one made and speaking, one after the other
        let base = Self.footprint()
        var renderers: [PieceRenderer] = []
        var steps: [String] = []
        for _ in 0..<3 {
            let r = try factory.makeRenderer()
            try r.render("مرحبا بكم في فصيح.", cancel: CancelToken()) { _ in }
            renderers.append(r)
            steps.append(String(format: "%.0f", Self.footprint() - base))
        }
        print("[benchmark] \(name): footprint above the text pipeline after 1, 2, 3 engines: \(steps.joined(separator: ", ")) MB")
        renderers.removeAll()

        for w in workers {
            let writer = ConversionTests.MemoryWriter()
            let conversion = AudioConversion(text: Self.text, factory: factory, workers: w)
            let before = Self.footprint()
            let start = Date()
            let (summary, highest) = try Self.peak { try conversion.run(into: writer) }
            let elapsed = Date().timeIntervalSince(start)
            print(String(format: "[benchmark] %@, %d worker(s): %.0f s of speech in %.1f s = %.1f s of speech per second; "
                         + "footprint %.0f MB before, peak %.0f MB (the samples kept in memory by this test: %.0f MB)",
                         name, summary.workers, summary.audioSeconds, elapsed, summary.audioSeconds / elapsed, before, highest,
                         Double(writer.samples.count * 2) / 1_048_576))
        }
    }

    func testCompactVoice() throws {
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: "Aseel"), settings: FasihSettings())
        SynthesisHost.shared.textPipeline().preload(options: FasihSettings().pipelineOptions)
        try measure("Aseel (compact)", factory: factory, workers: [1, 2, ConversionWorkers.recommended(premium: false)])
    }

    func testPremiumVoice() throws {
        guard let folder = ProcessInfo.processInfo.environment["FASIH_PREMIUM_VOICE"] else {
            throw XCTSkip("set FASIH_PREMIUM_VOICE to a premium voice's data folder")
        }
        let url = URL(fileURLWithPath: folder)
        let info = try String(contentsOf: url.appendingPathComponent("voice.info"), encoding: .utf8)
        let name = try XCTUnwrap(info.split(whereSeparator: \.isNewline).first { $0.hasPrefix("name=") }).dropFirst(5)
        // FASIH_PREMIUM_MAP=write: the voice's units.map written first, as the app does after installing it
        if ProcessInfo.processInfo.environment["FASIH_PREMIUM_MAP"] == "write" && !UnitTable.mapIsCurrent(in: url) {
            try UnitTable.writeMap(in: url)
        }
        print("[benchmark] \(name): unit map current: \(UnitTable.mapIsCurrent(in: url))")
        let factory = EngineRendererFactory(voice: ConversionVoice(voice: String(name)), settings: FasihSettings(),
                                            additionalVoices: [folder], premium: true)
        SynthesisHost.shared.textPipeline().preload(options: FasihSettings().pipelineOptions)
        try measure("\(name) (premium)", factory: factory, workers: [1, 2, ConversionWorkers.recommended(premium: true)])
    }
}

/// What `ConversionBenchmark.peak`'s sampling thread and its caller share, under its lock.
private final class PeakSampling: @unchecked Sendable {
    let lock = NSLock()
    var highest: Double
    var running = true
    init(highest: Double) { self.highest = highest }
}
