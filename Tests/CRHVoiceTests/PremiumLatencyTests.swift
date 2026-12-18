import CRHVoice
import Darwin
import Foundation
import XCTest

/// A premium voice's first sound and its audio, to compare engines before and after a change (Fasih 2.21 and 2.22:
/// the first sound of a long sentence comes sooner, the voice network chooses faster with the same units). Opt-in:
///   FASIH_PREMIUM_VOICE   an installed premium voice's data folder (copied, never changed)
///   FASIH_PREMIUM_BENCH   the file the results are written to: per text, without and with the voice's network, the
///                         median time to the first sound and to the end over five runs, the seconds of speech and a
///                         fingerprint of the samples (FNV-1a), which two engines that choose the same units share
///   FASIH_JOIN_NET        optional: the voice's join.fasihnet; else one is learned once (a minute or more) and kept in
///                         .build-rhvoice-work (named with the network files' version: one of an earlier Fasih is
///                         learned again), so every engine compared chooses with the same network
/// Run alone, in release: swift test -c release --filter PremiumLatencyTests
final class PremiumLatencyTests: XCTestCase {
    static let texts = [
        // a long sentence without a pause in it
        "ذَهَبَ ٱلطُّلَّابُ ٱلْمُجْتَهِدُونَ مَعَ مُعَلِّمِهِمُ ٱلْكَرِيمِ إِلَى ٱلْمَكْتَبَةِ ٱلْعَامَّةِ فِي وَسَطِ ٱلْمَدِينَةِ ٱلْقَدِيمَةِ "
            + "لِيَقْرَؤُوا ٱلْكُتُبَ ٱلنَّادِرَةَ ٱلَّتِي جَمَعَهَا ٱلْعُلَمَاءُ عَبْرَ ٱلْقُرُونِ ٱلطَّوِيلَةِ مِنَ ٱلْبَحْثِ وَٱلدِّرَاسَةِ.",
        // a long sentence with commas
        "كَانَ ٱلْجَوُّ جَمِيلًا فِي ذَلِكَ ٱلصَّبَاحِ، وَٱلشَّمْسُ مُشْرِقَةً فِي ٱلسَّمَاءِ ٱلصَّافِيَةِ، وَٱلنَّاسُ يَمْشُونَ فِي ٱلشَّوَارِعِ "
            + "ٱلْوَاسِعَةِ، وَٱلْأَطْفَالُ يَلْعَبُونَ فِي ٱلْحَدَائِقِ ٱلْخَضْرَاءِ حَتَّى ٱلْمَسَاءِ.",
        PremiumVoiceTests.paragraph,
        PremiumVoiceTests.sentence,
        "هَلْ قَرَأْتَ ٱلْكِتَابَ ٱلَّذِي أَعْطَيْتُكَ إِيَّاهُ أَمْسِ؟",
        // Fasih 2.23: the name of God after a and u (its heavy lam), and after i (thin)
        "ٱللَّهُ أَكْبَرُ، وَٱللَّهُ أَعْلَمُ، رَسُولُ ٱللَّهِ وَعَبْدُ ٱللَّهِ، بِسْمِ ٱللَّهِ وَٱلْحَمْدُ لِلَّهِ.",
    ]
    static let runs = 5

    static func fnv(_ s: [Int16]) -> String {
        var h: UInt64 = 1469598103934665603
        for v in s { h = (h ^ UInt64(UInt16(bitPattern: v))) &* 1099511628211 }
        return String(h, radix: 16)
    }

    static func median(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }

    /// A writable copy of the voice with its units.map written, as the app installs it.
    static func voiceCopy(_ source: URL, tag: String) throws -> URL {
        let fm = FileManager.default
        let dst = fm.temporaryDirectory.appendingPathComponent("PremiumLatencyTests-\(tag)-\(UUID().uuidString)")
        try fm.copyItem(at: source, to: dst)
        try DataLayout.setReadOnly(dst, false)
        for f in ["units.map", "join.fasihnet", "join.on"] { try? fm.removeItem(at: dst.appendingPathComponent(f)) }
        try Fasih22Tests.writeMap(dst)
        return dst
    }

    /// The network every engine compared uses: FASIH_JOIN_NET, or one learned once and kept.
    static func network(_ source: URL) throws -> URL {
        if let p = ProcessInfo.processInfo.environment["FASIH_JOIN_NET"] { return URL(fileURLWithPath: p) }
        let kept = Paths.wav.deletingLastPathComponent()
            .appendingPathComponent("bench-\(try Fasih22Tests.voiceName(source)).v\(FASIH_JOIN_NET_VERSION).fasihnet")
        if FileManager.default.fileExists(atPath: kept.path) { return kept }
        let folder = try voiceCopy(source, tag: "learn")
        defer { try? FileManager.default.removeItem(at: folder) }
        var error = [CChar](repeating: 0, count: 512)
        let t = Date()
        let r = fasih_join_net_learn(folder.path, nil, nil, nil, nil, nil, &error, UInt(error.count))
        guard r == Int32(FASIH_LEARN_DONE) else { throw NSError(domain: "learn", code: Int(r), userInfo: [NSLocalizedDescriptionKey: String(cString: error)]) }
        print(String(format: "[latency] network learned in %.0f s", Date().timeIntervalSince(t)))
        try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder.appendingPathComponent("join.fasihnet"), to: kept)
        return kept
    }

    func testFirstSoundAndAudio() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["FASIH_PREMIUM_VOICE"], let out = env["FASIH_PREMIUM_BENCH"] else {
            throw XCTSkip("set FASIH_PREMIUM_VOICE and FASIH_PREMIUM_BENCH")
        }
        unsetenv("RHVOICE_DATA_PATH"); unsetenv("RHVOICE_CONFIG_PATH")
        let layout: DataLayout
        do { layout = try DataLayout() } catch { throw XCTSkip("Fasih's data not found at \(Paths.fasih.path) (set FASIH_REPO)") }
        defer { layout.remove() }
        let source = URL(fileURLWithPath: path)
        let name = try Fasih22Tests.voiceName(source)
        let net = try Self.network(source)
        var lines: [String] = []
        for withNet in [false, true] {
            let folder = try Self.voiceCopy(source, tag: withNet ? "net" : "plain")
            defer { try? FileManager.default.removeItem(at: folder) }
            if withNet {
                try FileManager.default.copyItem(at: net, to: folder.appendingPathComponent("join.fasihnet"))
                FileManager.default.createFile(atPath: folder.appendingPathComponent("join.on").path, contents: Data())
            }
            let e = try XCTUnwrap(Engine(dataPath: layout.data.path, configPath: layout.config.path, resourcePaths: [folder.path]))
            XCTAssertEqual(e.speak("نَعَمْ.", voice: name).ok, 1)   // loads the voice (and its network)
            for (k, text) in Self.texts.enumerated() {
                var first: [Double] = [], total: [Double] = []
                var digest = "", seconds = 0.0
                for run in 0..<Self.runs {
                    let c = Capture()
                    let t0 = DispatchTime.now().uptimeNanoseconds
                    let r = e.speak(text, voice: name, capture: c)
                    let t1 = DispatchTime.now().uptimeNanoseconds
                    XCTAssertEqual(r.ok, 1)
                    first.append(Double((c.firstAudioNanos ?? t1) - t0) / 1e6)
                    total.append(Double(t1 - t0) / 1e6)
                    let d = Self.fnv(c.samples)
                    if run == 0 {
                        digest = d
                        seconds = c.duration
                    } else {
                        XCTAssertEqual(d, digest, "the same text gives the same audio every time (text \(k))")
                    }
                }
                let line = String(format: "%@\t%d\t%.1f\t%.1f\t%.2f\t%@", withNet ? "net" : "plain", k,
                                  Self.median(first), Self.median(total), seconds, digest)
                lines.append(line)
                print("[latency] " + line)
            }
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
    }
}
