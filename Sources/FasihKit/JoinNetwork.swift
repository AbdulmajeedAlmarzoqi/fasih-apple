import CRHVoice
import FasihEngine
import Foundation

/// A premium voice's join network (Fasih 2.2's Voice networks): a small network learned once from the voice's own
/// recordings, which the engine adds to the cost of each join so the pieces it chooses follow the way the speaker
/// talks. It lives beside the voice's data, `data/join.fasihnet`, and is used only while the voice's switch,
/// `data/join.on`, is there (the engine looks at it at most every two seconds). Both are this device's: a saved
/// voice pack leaves them out. The engine only ever loads the network (mapped, read-only); learning it takes a minute
/// or two on a Mac, a few on an iPhone, and, for a large voice, about 200 MB, so the app does it (`learn`), never the
/// speech extension.
///
/// Fasih 2.23 learns four passes over the voice's joins, and its files are version 2 (`version`): a network learned
/// before (version 1) is not used by the engine (`condition` says it is out of date) until the voice learns it again.
public enum JoinNetwork {
    /// The network's file and the switch, in a premium voice's data folder.
    public static let fileName = "join.fasihnet"
    public static let switchName = "join.on"
    /// Files of the network that belong to this device and are never saved in a voice pack.
    public static let deviceFiles: Set<String> = [fileName, fileName + ".part", switchName]

    /// The version of the network files the engine reads and writes (`FASIH_JOIN_NET_VERSION`).
    public static let version = Int(FASIH_JOIN_NET_VERSION)

    /// How often the real next unit ranked first among 8 of the same sound on held-out joins, by the network and by the
    /// plain join cost (as learned, and kept in the file's header).
    public struct Accuracy: Equatable, Sendable {
        public var network: Double
        public var plain: Double
        public init(network: Double, plain: Double) { self.network = network; self.plain = plain }
    }

    /// A network file's first 48 bytes: "FJN1", its version, the voice's unit and phone counts, a stamp of its unit
    /// table, the scale, and the held-out accuracies (`join_net::build` writes them, upstream's Voice networks window
    /// reads them).
    public struct Header: Equatable, Sendable {
        public var version: Int
        public var units: Int
        public var phones: Int
        public var accuracy: Accuracy
        public var isCurrent: Bool { version == JoinNetwork.version }
    }

    /// The header of a network file; nil when the file is shorter or is not a network.
    public static func header(of file: URL) -> Header? {
        guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 48), d.count == 48 else { return nil }
        func u32(_ o: Int) -> UInt32 { d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self) }.littleEndian }
        func f64(_ o: Int) -> Double { Double(bitPattern: d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt64.self) }.littleEndian) }
        guard u32(0) == 0x314E_4A46 else { return nil }   // "FJN1"
        return Header(version: Int(u32(4)), units: Int(u32(8)), phones: Int(u32(12)),
                      accuracy: Accuracy(network: f64(40), plain: f64(32)))
    }

    public static func header(in data: URL) -> Header? { header(of: data.appendingPathComponent(fileName)) }

    /// Why a network file is there but not used.
    public enum Outdated: Equatable, Sendable {
        /// Learned by an earlier Fasih (a file of an older version): learned again, it is used.
        case earlierFasih
        /// Learned for other recordings of the voice (an earlier version of it), or damaged.
        case otherRecordings
    }

    /// A premium voice's network file, as the engine sees it.
    public enum Condition: Equatable, Sendable {
        case none
        /// One of the voice's present unit table, which the engine uses (while its switch is on).
        case learned(Accuracy)
        /// One the engine does not use.
        case outdated(Outdated)
    }

    /// What the voice's network file is: none, learned (with its accuracies), or out of date. Loads the voice's unit
    /// table when there is a file of this version (`validity`): call it off the main thread.
    public static func condition(in data: URL) -> Condition {
        guard isPresent(in: data) else { return .none }
        if let v = validity(in: data) { return .learned(Accuracy(network: v.accuracy, plain: v.plainAccuracy)) }
        if let h = header(in: data), h.version < version { return .outdated(.earlierFasih) }
        return .outdated(.otherRecordings)
    }

    /// Puts a network file from elsewhere (iCloud) in the voice's place, only when it is one of the voice's present unit
    /// table, which the engine loads: then it replaces the voice's own file in one step, keeping its date (when it was
    /// learned). Otherwise the voice's own file stays as it was. `incoming` is moved or deleted either way. Loads the
    /// voice's unit table: call it off the main thread.
    @discardableResult
    public static func install(_ incoming: URL, in data: URL) -> Bool {
        var net = 0.0, plain = 0.0
        guard fasih_join_net_valid_file(data.path, incoming.path, &net, &plain) == 1,
              rename(incoming.path, data.appendingPathComponent(fileName).path) == 0 else {
            try? FileManager.default.removeItem(at: incoming)
            return false
        }
        return true
    }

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
    /// (`fasih_join_net_learn`: Fasih's fasih-us-learn, the same file for the same voice every time). Blocks for a
    /// minute or more (a few on an iPhone): call it off the main thread. `progress` gets the fraction done (0...1, as
    /// the time goes) now and then, on the calling thread; returning false stops, as does `cancel`. It does not
    /// switch the network on (`setEnabled`).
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
        /// A network file the engine does not use (`Condition.outdated`): learned again, it is.
        case outdated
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
