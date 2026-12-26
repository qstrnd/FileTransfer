import CoreSystemInterfaces
import CoreUtilities
import OSLog
import UIKit

#if !targetEnvironment(macCatalyst)
import BackgroundTasks
#endif

/// Holds on to background time while transfers run, in two ways.
///
/// - A continued processing task lets a transfer that's on when the user leaves
///   the app run to its end. The system shows its progress, and the user can
///   stop it there. It may also be refused or ended early.
/// - A `UIApplication` background task gives about 30 seconds, which is what's
///   left when there's no continued processing.
///
/// When both are over the app is suspended: connections drop, and the
/// transfer goes on where it was once the app is open again.
@MainActor
public final class BackgroundActivityKeeper: BackgroundTimeGate {
    nonisolated private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Core", category: "BackgroundTime")

    /// What the system shows while the app goes on in the background.
    public struct Description {
        /// Start of the task's identifier. The app's Info.plist lists it, with
        /// a `*` at the end, in `BGTaskSchedulerPermittedIdentifiers`.
        public let taskPrefix: String
        public let title: String
        public let subtitle: String

        public init(taskPrefix: String, title: String, subtitle: String) {
            self.taskPrefix = taskPrefix
            self.title = title
            self.subtitle = subtitle
        }
    }

    private let description: Description
    private var taskID: UIBackgroundTaskIdentifier = .invalid
    private var releaseTask: Task<Void, Never>?
    private let gracePeriod: Duration = .seconds(5)

    public var progress: @MainActor () -> (done: Int64, total: Int64) = { (0, 0) }
    public var isDone: @MainActor () -> Bool = { true }
    public var onSystemDisplay: (@MainActor (Bool) -> Void)?

    public init(description: Description) {
        self.description = description
    }

    /// Setting it acquires/schedules release of the background time.
    public var hasActiveWork: Bool = false {
        didSet {
            guard hasActiveWork != oldValue else { return }
            if hasActiveWork {
                acquire()
                #if !targetEnvironment(macCatalyst)
                askForContinuedTime()
                #endif
            } else {
                scheduleRelease()
            }
        }
    }

    public func renew() {
        guard hasActiveWork else { return }
        acquire()
    }

    private func acquire() {
        releaseTask?.cancel()
        releaseTask = nil
        guard taskID == .invalid else { return }
        taskID = UIApplication.shared.beginBackgroundTask(withName: "background-activity") { [weak self] in
            // Expiration: iOS reclaims the budget; end immediately.
            self?.release()
        }
    }

    private func scheduleRelease() {
        releaseTask?.cancel()
        releaseTask = Task { [weak self, gracePeriod] in
            try? await Task.sleep(for: gracePeriod)
            guard !Task.isCancelled else { return }
            guard let self else { return }
            release()
            #if !targetEnvironment(macCatalyst)
            endContinuedTime(success: isDone())
            #endif
        }
    }

    private func release() {
        guard taskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(taskID)
        taskID = .invalid
    }

    // MARK: - Continued processing

    #if !targetEnvironment(macCatalyst)
    /// Most transfers are over before this, and don't need the system's display.
    private static let askAfter: Duration = .seconds(3)

    private var continuedTask: BGContinuedProcessingTask?
    private var requested: String?

    private func askForContinuedTime() {
        guard continuedTask == nil, requested == nil else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.askAfter)
            guard let self, hasActiveWork, continuedTask == nil, requested == nil,
                  UIApplication.shared.applicationState != .background else { return }
            let id = description.taskPrefix + UUID().uuidString
            BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] task in
                // On the main queue, as asked for.
                MainActor.assumeIsolated { self?.began(task) ?? task.setTaskCompleted(success: false) }
            }
            let request = BGContinuedProcessingTaskRequest(
                identifier: id,
                title: description.title,
                subtitle: description.subtitle)
            // Later is no use: the transfer is running now.
            request.strategy = .fail
            do {
                try BGTaskScheduler.shared.submit(request)
                requested = id
            } catch {
                Self.log.info("no continued background time: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func began(_ task: BGTask) {
        requested = nil
        guard hasActiveWork, let task = task as? BGContinuedProcessingTask else {
            task.setTaskCompleted(success: true)
            return
        }
        Self.log.info("continued background time granted")
        continuedTask = task
        onSystemDisplay?(true)
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                Self.log.info("continued background time is over")
                self?.endContinuedTime(success: false)
            }
        }
        let shown = SystemProgress(task.progress)
        Task { [weak self] in
            var lastPercent: Int64?
            // The system ends tasks that don't seem to get anywhere.
            while let self, let running = continuedTask, running === task {
                let (done, total) = progress()
                shown.show(done: done, of: total)
                // Not every second: the Lock Screen redraws for each change.
                if total > 0, lastPercent != done * 100 / total, let text = SystemProgress.text(done: done, of: total) {
                    lastPercent = done * 100 / total
                    task.updateTitle(description.title, subtitle: text)
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func endContinuedTime(success: Bool) {
        if let requested {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: requested)
            self.requested = nil
        }
        guard let task = continuedTask else { return }
        continuedTask = nil
        if success { SystemProgress(task.progress).finish() }
        task.setTaskCompleted(success: success)
        onSystemDisplay?(false)
    }
    #endif
}
