import CRHVoice
import FasihEngine
import Foundation

/// A premium voice's join network (Fasih 2.2's Voice networks): a small network learned once from the voice's own
/// recordings, which the engine adds to the cost of each join so the pieces it chooses follow the way the speaker
/// talks. It lives beside the voice's data, `data/join.fasihnet`, and is used only while the voice's switch,
/// `data/join.on`, is there (the engine looks at it at most every two seconds). Both are this device's: a saved
/// voice pack leaves them out. The engine only ever loads the network (mapped, read-only); learning it takes one to
/// three minutes and, for a large voice, about 200 MB, so the app does it (`learn`), never the speech extension.
public enum JoinNetwork {
    /// The network's file and the switch, in a premium voice's data folder.
    public static let fileName = "join.fasihnet"
    public static let switchName = "join.on"
    /// Files of the network that belong to this device and are never saved in a voice pack.
    public static let deviceFiles: Set<String> = [fileName, fileName + ".part", switchName]

    public enum Outcome: Equatable, Sendable {
        /// Written: how often the real next unit ranked first among 8 of the same sound on held-out joins, by the
        /// network and by the plain join cost.
        case learned(accuracy: Double, plainAccuracy: Double)
        /// It did no better than the plain join cost, or the voice is too small to learn from: nothing written.
        case notBetter(reason: String)
        /// Stopped (the cancel token, or `progress` returned false): nothing written.
        case cancelled
    }

    public struct LearnError: Error, LocalizedError {
        public let message: String
        public var errorDescription: String? { "The voice could not learn its network (\(message))." }
    }

    /// Learns the network of the premium voice whose data folder is `data` and writes `join.fasihnet` there
    /// (`fasih_join_net_learn`: Fasih's fasih-us-learn, the same file for the same voice every time). Blocks for one
    /// to three minutes: call it off the main thread. `progress` gets the fraction done (0...1) now and then, on the
    /// calling thread; returning false stops, as does `cancel`. It does not switch the network on (`setEnabled`).
    public static func learn(in data: URL, cancel: CancelToken? = nil,
                             progress: (Double) -> Bool = { _ in true }) throws -> Outcome {
        final class Report {
            let cancel: CancelToken?
            let progress: (Double) -> Bool
            init(_ c: CancelToken?, _ p: @escaping (Double) -> Bool) { cancel = c; progress = p }
        }
        return try withoutActuallyEscaping(progress) { progress in
            let report = Report(cancel, progress)
            let user = Unmanaged.passUnretained(report).toOpaque()
            var error = [CChar](repeating: 0, count: 512)
            var net = 0.0, plain = 0.0
            let result = withExtendedLifetime(report) {
                fasih_join_net_learn(data.path, { fraction, user in
                    let r = Unmanaged<Report>.fromOpaque(user!).takeUnretainedValue()
                    if r.cancel?.isCancelled == true { return 0 }
                    return r.progress(fraction) ? 1 : 0
                }, user, nil, &net, &plain, &error, UInt(error.count))
            }
            switch Int(result) {
            case FASIH_LEARN_DONE: return .learned(accuracy: net, plainAccuracy: plain)
            case FASIH_LEARN_NOT_BETTER: return .notBetter(reason: String(cString: error))
            case FASIH_LEARN_CANCELLED: return .cancelled
            default: throw LearnError(message: String(cString: error))
            }
        }
    }

    /// Whether the voice has a network file (learned on this device, or brought by a copy of the folder).
    public static func isPresent(in data: URL) -> Bool {
        FileManager.default.fileExists(atPath: data.appendingPathComponent(fileName).path)
    }

    /// The voice's network file: when it was learned (its modification date, which a copy from iCloud keeps) and its
    /// size; nil when there is none.
    public static func fileInfo(in data: URL) -> (learned: Date, size: Int64)? {
        let url = data.appendingPathComponent(fileName)
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = values.contentModificationDate else { return nil }
        return (date, Int64(values.fileSize ?? 0))
    }

    /// Where a premium voice's network stands, as the app shows it.
    public enum Status: Equatable, Sendable {
        case notLearned
        /// Learning, this far (0...1).
        case learning(Double)
        case learned
        /// It learned nothing better than the plain join cost: nothing was written.
        case notBetter
        case failed(String)
    }

    /// The held-out accuracies of the voice's network when `join.fasihnet` is one of its present unit table, which
    /// the engine loads; nil when there is none or it is not (learned before the voice changed, or damaged). Loads
    /// the voice's unit table (mapped when its units.map is current): call it off the main thread.
    public static func validity(in data: URL) -> (accuracy: Double, plainAccuracy: Double)? {
        guard isPresent(in: data) else { return nil }
        var net = 0.0, plain = 0.0
        return fasih_join_net_valid(data.path, &net, &plain) == 1 ? (net, plain) : nil
    }

    public static func isValid(in data: URL) -> Bool { validity(in: data) != nil }

    /// Whether the voice's switch is on: the engine then uses its network, once there is a valid one.
    public static func isEnabled(in data: URL) -> Bool {
        FileManager.default.fileExists(atPath: data.appendingPathComponent(switchName).path)
    }

    /// Switches the voice's network on or off (`join.on`); a voice already loaded follows within two seconds.
    /// Switching off keeps what was learned.
    public static func setEnabled(_ on: Bool, in data: URL) throws {
        let flag = data.appendingPathComponent(switchName)
        if on {
            if !FileManager.default.fileExists(atPath: flag.path) { try Data().write(to: flag) }
        } else if FileManager.default.fileExists(atPath: flag.path) {
            try FileManager.default.removeItem(at: flag)
        }
    }

    /// Removes what the voice learned (and switches it off), freeing its space: the voice goes back to the plain join
    /// cost. A voice already loaded stops using it within two seconds (its switch is gone).
    public static func remove(in data: URL) throws {
        for f in deviceFiles {
            let u = data.appendingPathComponent(f)
            if FileManager.default.fileExists(atPath: u.path) { try FileManager.default.removeItem(at: u) }
        }
    }
}
