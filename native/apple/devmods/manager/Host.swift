import AppKit
import Combine
import PJDManage
import PJDModKit

final class ManagerDelegate: NSObject, NSApplicationDelegate {
    let model = Manager()

    func applicationDidFinishLaunching(_ notification: Notification) { model.start() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.progress != nil else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = ManagerText.unfinished
        alert.addButton(withTitle: ManagerText.resume)
        alert.addButton(withTitle: ManagerText.quit)
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

final class Manager: ObservableObject, ManageHost {
    let modQueue = DispatchQueue(label: "pjd.manager.library")
    let receiveQueue = DispatchQueue(label: "pjd.manager.receive")
    var gameQueue: DispatchQueue { modQueue }
    let identifier = Bundle.main.bundleIdentifier!
    let version = Bundle.main.infoDictionary!["CFBundleShortVersionString"] as! String
    let app: String
    private var session: Session!
    var home: DeviceHome { DeviceHome(session.data) }
    var mounted: [String] { session.mounted }
    var canRemoveDLC: Bool { session.canRemoveDLC }

    enum Page { case mods, game }
    enum State { case opening, ready, missing(String), failed(String) }
    @Published var state = State.opening
    @Published var page: Page? = .game
    @Published var hasGame = false
    @Published var search = ""
    @Published var preferences: Preferences
    @Published var progress: (title: String, line: String, value: Double?, flag: Progress)?
    private(set) var mods: ModModel?
    private(set) var game: GameModel!
    private var observations = Set<AnyCancellable>()
    private(set) var intake: Intake?

    init() {
        let info = Bundle.main.infoDictionary!
        setenv("PJD_PACKAGE", info["PJDPackage"] as! String, 1)
        DeviceWords.current = .mac
        app = String((info["CFBundleDisplayName"] as! String).dropLast(ManagerText.suffix.count))
        preferences = Preferences(app: app)
    }

    func start() {
        state = .opening
        modQueue.async { [self] in
            do {
                if session == nil {
                    session = try Session(place: Session.place(for: identifier))
                    guard session != nil else {
                        DispatchQueue.main.async {
                            NSRunningApplication.runningApplications(withBundleIdentifier: self.identifier)
                                .first { $0 != .current }?.activate()
                            self.quit()
                        }
                        return
                    }
                }
                guard let library = try session.start(host: self) else {
                    DispatchQueue.main.async { self.state = .missing(self.session.data.path) }
                    return
                }
                let saved = try Preferences(app: app, place: session.place)
                let received = library.intake.pending.count
                DispatchQueue.main.async { [self] in
                    preferences = saved
                    intake = library.intake
                    mods = library.mods
                    game = GameModel(host: self, importer: GameImport(home), received: received)
                    observeModels()
                    hasGame = mods != nil
                    page = hasGame ? .mods : .game
                    state = .ready
                }
            } catch { failed(error) }
        }
    }

    private func observeModels() {
        mods?.$page.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &observations)
        mods?.$applyProgress.sink { [weak self] step in
            if let step {
                self?.progress?.line = step.line
                self?.progress?.value = step.value
            }
        }.store(in: &observations)
        game.$phase.sink { [weak self] phase in
            if let phase { self?.progress?.line = phase }
        }.store(in: &observations)
    }

    func save() {
        modQueue.async { [self, preferences] in
            do { try preferences.save(to: session.place) }
            catch { failed(error) }
        }
    }

    private func failed(_ error: Error) {
        DispatchQueue.main.async { self.state = .failed(DeviceText.reason(error)) }
    }

    func task(title: String, background: Bool) -> ManageTask {
        let job = ManagerTask(model: self, title: title)
        progress = (title, "", nil, job.flag)
        return session.task(job, background: background, queue: modQueue) { error in
            self.state = .failed(DeviceText.reason(error))
        }
    }

    func pick(folder: Bool, game: GameModel) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = !folder
        panel.begin { response in
            guard response == .OK else { return }
            game.receiving = true
            self.intake!.take(panel.urls, game: game) { _, failures in
                game.receiving = false
                if !failures.isEmpty { game.refused = failures.joined(separator: "\n") }
            }
        }
    }

    func logMemory(_ event: String) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                _ = task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let peak = (info.ledger_phys_footprint_peak + (1 << 20) - 1) >> 20
        fputs("PJDIOS: \(event) footprint \(info.phys_footprint >> 20) MiB peak \(peak) MiB\n", stderr)
    }
    func quit() { NSApplication.shared.terminate(nil) }
}

private final class ManagerTask: ManageTask {
    let flag = Progress(totalUnitCount: 0)
    private let activity: NSObjectProtocol
    private let model: Manager

    init(model: Manager, title: String) {
        self.model = model
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: title)
    }

    func update(_ subtitle: String, _ amount: (done: Int, total: Int)?) {
        if model.game.doing != nil, let item = model.game.progress {
            model.progress = (item.title, item.line, item.value, flag)
        } else {
            model.progress?.line = subtitle
            model.progress?.value = amount.map { Double($0.done) / Double($0.total) }
        }
    }

    func finish(success: Bool) {
        ProcessInfo.processInfo.endActivity(activity)
        model.progress = nil
    }
}
