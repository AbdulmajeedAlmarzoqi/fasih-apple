import FasihKit
import Foundation
#if os(iOS)
import BackgroundTasks
import UIKit
#endif

/// Keeps a conversion, or a voice network's learning, going while it runs.
///
/// * Mac: an activity that keeps the system from sleeping when idle and the app from being ended to save memory.
/// * iPhone and iPad, iOS 26 and later: a continued processing task (`BGContinuedProcessingTask`), started when the
///   person taps Convert (or a voice starts learning): the work goes on when the app goes to the background or the
///   screen locks, and the system shows its progress, with which the person can also cancel it.
/// * Earlier iOS, or when the system can't start that task now: the screen stays on while the app is in front, and in
///   the background the app asks for the short time the system grants to finish work; when that runs out, the
///   work pauses until the app is opened again.
@MainActor
final class ConversionActivity {
    /// What is kept going.
    enum Kind {
        case conversion
        /// A premium voice learning its network (Voice Details).
        case learning

        /// The middle of its continued processing tasks' identifiers (`BGTaskSchedulerPermittedIdentifiers`).
        fileprivate var identifier: String { self == .conversion ? "convert" : "learn" }
        fileprivate var reason: String { self == .conversion ? "Converting text to audio" : "Learning a voice network" }
        fileprivate var category: Diagnostics.Category { self == .conversion ? .convert : .voices }
    }

    /// Called when the system ends the work (the person canceled it from the system's progress, or time ran out).
    var onExpire: () -> Void = {}
    private let kind: Kind

    #if os(macOS)
    private var activity: NSObjectProtocol?
    #else
    private var running = false
    private var continued: AnyObject?
    private var title = ""
    private var fraction = 0.0
    private var status = ""
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var observers: [NSObjectProtocol] = []
    private var keepsScreenOn = false
    /// Activities keeping the screen on now, and whether it was kept on before the first of them.
    private static var screenOn = 0
    private static var idleTimerWasDisabled = false
    #endif

    init(_ kind: Kind = .conversion) { self.kind = kind }

    /// `title`: what the work is on (a document's title, a voice's name); `status`: the line under it in the system's
    /// progress (iOS 26), until `update` gives another.
    func begin(title: String, status: String = String(localized: "Starting…")) {
        #if os(macOS)
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: kind.reason)
        #else
        running = true
        self.title = title
        fraction = 0
        self.status = status
        if #available(iOS 26, *), submitContinuedTask() { return }
        keepGoingInTheForeground()
        #endif
    }

    /// The progress, for the system's display of a continued processing task.
    func update(fraction: Double, status: String) {
        #if os(iOS)
        self.fraction = fraction
        self.status = status
        if #available(iOS 26, *), let task = continued as? BGContinuedProcessingTask { show(task) }
        #endif
    }

    func end(success: Bool) {
        #if os(macOS)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        #else
        running = false
        if #available(iOS 26, *), let task = continued as? BGContinuedProcessingTask {
            task.progress.completedUnitCount = task.progress.totalUnitCount
            task.setTaskCompleted(success: success)
        }
        continued = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        endBackgroundTask()
        if keepsScreenOn {
            keepsScreenOn = false
            Self.screenOn -= 1
            if Self.screenOn == 0 && !Self.idleTimerWasDisabled { UIApplication.shared.isIdleTimerDisabled = false }
        }
        #endif
    }

    #if os(iOS)
    // MARK: - iOS 26: a continued processing task

    /// Submits the task (its identifier matches `BGTaskSchedulerPermittedIdentifiers`, `<bundle id>.convert.*` or
    /// `<bundle id>.learn.*`); false if the system can't run it now.
    @available(iOS 26, *)
    private func submitContinuedTask() -> Bool {
        guard let bundle = Bundle.main.bundleIdentifier else { return false }
        // a new identifier for each conversion: one is registered only once in a process
        let identifier = bundle + ".\(kind.identifier)." + UUID().uuidString
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask, self.running else {
                    task.setTaskCompleted(success: true)
                    return
                }
                self.attach(task)
            }
        }
        guard registered else {
            Diagnostics.error(kind.category, "the continued processing task could not be registered")
            return false
        }
        let taskTitle = kind == .conversion ? String(localized: "Converting “\(title)”") : String(localized: "Learning “\(title)”")
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: taskTitle, subtitle: status)
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
            return true
        } catch {
            // not now (too many such tasks running, or not permitted): the work goes on in the foreground
            Diagnostics.always(kind.category, "continued processing task not submitted (\(Diagnostics.describe(error)))")
            return false
        }
    }

    @available(iOS 26, *)
    private func attach(_ task: BGContinuedProcessingTask) {
        Diagnostics.log(kind.category, "continued processing task running")
        continued = task
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, self.running else { return }
                self.onExpire()
            }
        }
        task.progress.totalUnitCount = 1000
        show(task)
    }

    @available(iOS 26, *)
    private func show(_ task: BGContinuedProcessingTask) {
        task.progress.completedUnitCount = Int64(min(1, max(0, fraction)) * 1000)
        task.updateTitle(task.title, subtitle: status)
    }

    // MARK: - earlier iOS

    private func keepGoingInTheForeground() {
        if !keepsScreenOn {
            keepsScreenOn = true
            if Self.screenOn == 0 { Self.idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled }
            Self.screenOn += 1
            UIApplication.shared.isIdleTimerDisabled = true
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.beginBackgroundTask() }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        })
    }

    private func beginBackgroundTask() {
        guard running, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: kind == .conversion ? "Convert to Audio" : "Voice Network") { [weak self] in
            // the time is up: the app is suspended, and the work goes on when it is opened again
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
    #endif
}
