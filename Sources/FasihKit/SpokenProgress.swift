import Foundation

/// When a line of progress is said to VoiceOver users during long work (Convert to Audio), as Fasih's `_SpokenProgress`
/// says it in NVDA: at each new tenth of the work but not at its end (the end is said on its own), and at least
/// `interval` seconds after the line before, so that VoiceOver is not interrupted too often.
///
/// Fasih 2.23 (upstream 12eac8c): a line is said only while the work's window is the one in front. Working in another
/// window or app, you are not interrupted; nothing is counted meanwhile, so when you come back the next line says where
/// the work is. Results and failures are not progress lines: they are said as they come.
public struct SpokenProgress: Equatable, Sendable {
    /// The shortest time between two lines.
    public let interval: TimeInterval
    /// The tenth of the work said last (0 before any).
    public private(set) var step = 0
    /// When the last line was said (the work's start before any).
    public private(set) var said: Date

    public init(start: Date = Date(), interval: TimeInterval = 20) {
        self.interval = interval
        said = start
    }

    /// Whether the line for `fraction` (0...1) of the work is said now; `inFront`: whether the work's window is the one
    /// in front (on iPhone and iPad, whether Fasih is). When the line is due, it is counted as said.
    public mutating func isDue(fraction: Double, inFront: Bool, now: Date = Date()) -> Bool {
        guard inFront else { return false }
        let tenth = Int(min(1, max(0, fraction)) * 10)
        guard tenth > step, tenth < 10, now.timeIntervalSince(said) >= interval else { return false }
        step = tenth
        said = now
        return true
    }
}
