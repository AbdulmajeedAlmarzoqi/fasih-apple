import Foundation
import XCTest
@testable import FasihPBT
import FasihTextSupport

/// The cost of loading the dictionaries (it happens before the first utterance of the speech
/// extension) and of the per-utterance calls. Meaningful in release:
///   swift build -c release --target FasihPBTTests, then xctest on the release bundle
/// (or `swift test -c release --filter PBTPerformanceTests`).
final class PBTPerformanceTests: XCTestCase {
    static func ms(_ t0: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 }

    func testLoadTime() throws {
        let res = Fixtures.resources
        var times: [Double] = []
        var dm: DictionaryManager!
        for _ in 0..<7 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            dm = DictionaryManager(resourcesDirectory: res)
            times.append(Self.ms(t0))
        }
        // Fasih 2.2: the Latin words read in Arabic letters are left out (215 rules before), and the keycaps added;
        // after 3.0 (26ece60), من قبل is left to the diacritizer
        XCTAssertEqual(dm.defaultRules.count, 195)
        XCTAssertEqual(dm.emojiMap.count, 4077)

        // the parts of the load
        var t0 = DispatchTime.now().uptimeNanoseconds
        _ = try PyJSON.parse(contentsOf: res.appendingPathComponent(DictionaryManager.defaultDictionaryFileName))
        _ = try PyJSON.parse(contentsOf: res.appendingPathComponent(DictionaryManager.emojisFileName))
        let json = Self.ms(t0)
        t0 = DispatchTime.now().uptimeNanoseconds
        _ = DictionaryManager.loadDefaultDictionary(res.appendingPathComponent(DictionaryManager.defaultDictionaryFileName))
        let defaults = Self.ms(t0)
        t0 = DispatchTime.now().uptimeNanoseconds
        _ = DictionaryManager.loadEmojis(res.appendingPathComponent(DictionaryManager.emojisFileName))
        let emojis = Self.ms(t0)
        t0 = DispatchTime.now().uptimeNanoseconds
        let user = UserDictionary(contentsOf: Fixtures.userConfig.appendingPathComponent(UserDictionary.fileName))
        let userMs = Self.ms(t0)

        let firstLoad = times[0]
        times.sort()
        #if DEBUG
        let build = "debug"
        #else
        let build = "release"
        #endif
        print(String(format: "PERF [%@] DictionaryManager load: first %.1f ms, median %.1f ms, min %.1f ms "
                     + "(JSON of both files %.1f ms; Default-dic.json with %d rules %.1f ms; emojis.json %.1f ms); "
                     + "UserDictionary of %d entries %.2f ms",
                     build, firstLoad, times[times.count / 2], times[0],
                     json, dm.defaultRules.count, defaults, emojis, user.rules.count, userMs))
        #if !DEBUG
        XCTAssertLessThan(times[times.count / 2], 50, "loading the dictionaries should stay under ~50 ms in release")
        #endif

        // per-call costs over the corpus
        let lines = try String(contentsOf: Fixtures.corpus.appendingPathComponent("arabic.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        t0 = DispatchTime.now().uptimeNanoseconds
        for l in lines {
            _ = dm.applyDefaultRules(user.applyUserDictionary(l))
            _ = dm.replaceEmojis(l)
        }
        let perLine = Self.ms(t0) / Double(lines.count)
        let compiled = dm.defaultRules.filter { $0.pattern.compiled.isCompiled }.count
        t0 = DispatchTime.now().uptimeNanoseconds
        dm.compileAllRules()
        let compileAll = Self.ms(t0)
        print(String(format: "PERF [%@] %d of %d default rules compiled after the corpus; compiling the rest: %.1f ms",
                     build, compiled, dm.defaultRules.count, compileAll))
        print(String(format: "PERF [%@] user + default rules + emojis: %.3f ms per line (%d lines)", build, perLine, lines.count))
    }

    func testMeasureLoad() {
        let res = Fixtures.resources
        measure(metrics: [XCTClockMetric()]) {
            _ = DictionaryManager(resourcesDirectory: res)
        }
    }
}

/// One loaded DictionaryManager / UserDictionary used from many threads at once (the rule
/// regexes compile on first use) gives the same results as one thread.
final class PBTConcurrencyTests: XCTestCase {
    func testConcurrentUseMatchesSequential() throws {
        let lines = try Golden.load("dictionary_manager.apply_default_rules.pbt_rules").map(\.input)
        let fresh = DictionaryManager(resourcesDirectory: Fixtures.resources)
        let user = UserDictionary(configDirectory: Fixtures.userConfig)
        let want = lines.map { Fixtures.dm.applyDefaultRules(Fixtures.user.applyUserDictionary($0)) }
        var got = [String](repeating: "", count: lines.count)
        got.withUnsafeMutableBufferPointer { buf in
            let out = buf
            DispatchQueue.concurrentPerform(iterations: lines.count) { i in
                out[i] = fresh.applyDefaultRules(user.applyUserDictionary(lines[i]))
            }
        }
        XCTAssertTrue(zip(want, got).allSatisfy { $0.unicodeScalars.elementsEqual($1.unicodeScalars) })
    }
}
