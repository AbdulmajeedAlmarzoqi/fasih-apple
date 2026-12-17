#if os(iOS)
import AudioToolbox
import FasihKit
import Foundation

/// The speech extension's diagnostics on iPhone and iPad. The sandbox lets the extension write only in its own
/// container, so the app asks it: it makes an instance of the extension's audio unit, out of process (a process of the
/// same extension, so the same container), sets a request in the unit's state and reads the answer back
/// (`DiagnosticsExchange`), then lets the instance go. Never on the main actor; at most `timeout` seconds.
enum ExtensionDiagnostics {
    enum Outcome: Sendable {
        case lines([String])
        /// Why the extension could not be asked: not available, timed out, no answer, or the error.
        case failed(String)
    }

    /// Fasih's speech synthesizer audio unit (App/Synth/Info.plist: ausp, fsih, Fsih).
    static let component = AudioComponentDescription(componentType: 0x6175_7370, componentSubType: 0x6673_6968,
                                                     componentManufacturer: 0x4673_6968, componentFlags: 0,
                                                     componentFlagsMask: 0)

    /// Asks the extension to read or to empty its diagnostics.
    static func ask(_ request: DiagnosticsExchange.Request, timeout: TimeInterval = 3) async -> Outcome {
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            let answer = Answer(continuation)
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                answer.give(.failed("timed out"))
            }
            AUAudioUnit.instantiate(with: component, options: [.loadOutOfProcess]) { unit, error in
                guard let unit else {
                    answer.give(.failed(error.map { Diagnostics.describe($0) } ?? "not available"))
                    return
                }
                let held = Held(unit)
                // the state goes to the extension and waits for it: on a queue of its own, which the timeout does not wait for
                DispatchQueue.global(qos: .userInitiated).async {
                    let unit = held.unit
                    unit.fullState = DiagnosticsExchange.state(unit.fullState, asking: request)
                    let lines = DiagnosticsExchange.lines(in: unit.fullState)
                    answer.give(lines.map(Outcome.lines) ?? .failed("no answer"))
                }
            }
        }
        if case .failed(let reason) = outcome {
            Diagnostics.log(.app, "speech extension's diagnostics (\(request.rawValue)): \(reason)")
        }
        return outcome
    }

    /// The first outcome, given once (the answer or the timeout).
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Outcome, Never>?

        init(_ continuation: CheckedContinuation<Outcome, Never>) { self.continuation = continuation }

        func give(_ outcome: Outcome) {
            lock.lock()
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(returning: outcome)
        }
    }

    /// The instance, handed to the queue that asks it; let go when the question is answered.
    private final class Held: @unchecked Sendable {
        let unit: AUAudioUnit
        init(_ unit: AUAudioUnit) { self.unit = unit }
    }
}
#endif
