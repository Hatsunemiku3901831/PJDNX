import BackgroundTasks
import UIKit

// One long job at a time: the screen stays on, the system may keep it running after the player leaves,
// and the flag stops it.
final class PJDLongTask {
    static private(set) var current: PJDLongTask?
    static let id = Bundle.main.bundleIdentifier! + ".modimport"
    // A re-signing tool that renames the app without renaming this list leaves it without background time.
    static let allowed = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as! [String])
        .contains(id)
    let flag = Progress(totalUnitCount: 0)
    private let title: String
    private var subtitle = "准备中", amount: (Int64, Int64)?
    private var background: BGContinuedProcessingTask?

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
            guard let current else {
                task.setTaskCompleted(success: true)
                return
            }
            current.background = (task as! BGContinuedProcessingTask)
            task.expirationHandler = { [flag = current.flag] in flag.cancel() }
            current.updateBackground()
        }
        let center = NotificationCenter.default
        _ = center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { _ in
            if current != nil { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }

    init(title: String, background: Bool = true) {
        self.title = title
        Self.current = self
        UIApplication.shared.isIdleTimerDisabled = true
        guard background && Self.allowed else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.id, title: title, subtitle: subtitle)
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            fputs("PJDIOS: import without background task: \(error.localizedDescription)\n", stderr)
        }
    }

    func update(_ subtitle: String, _ amount: (done: Int, total: Int)?) {
        self.subtitle = subtitle
        self.amount = amount.map { (Int64($0.done), Int64($0.total)) }
        updateBackground()
    }

    private func updateBackground() {
        if let (done, total) = amount {
            background?.progress.totalUnitCount = total
            background?.progress.completedUnitCount = done
        }
        background?.updateTitle(title, subtitle: subtitle)
    }

    func finish(success: Bool) {
        background?.setTaskCompleted(success: success)
        Self.current = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
