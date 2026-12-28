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
    @Published var needsPreparation = false
    @Published var playing = false
    @Published var interrupted = false
    @Published var pendingChanges = false
    fileprivate var playAfterApply = false
    private var gameID: String { String(identifier.dropLast(".manager".count)) }
    var playTitle: String {
        playing ? ManagerText.switchGame : pendingChanges ? ManagerText.applyPlay : ManagerText.play
    }
    @Published var search = ""
    @Published var modsState = ModsState()
    private var applying: Progress?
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
                let boot = DeviceBoot(home).state
                let saved = try Preferences(app: app, place: session.place)
                let notes = try Notes(home: home)
                let received = library.intake.pending.count
                DispatchQueue.main.async { [self] in
                    preferences = saved
                    intake = library.intake
                    modsState.notes = notes
                    mods = library.mods
                    game = GameModel(host: self, importer: GameImport(home), received: received)
                    observeModels()
                    watchGame()
                    hasGame = mods != nil
                    page = hasGame ? .mods : .game
                    needsPreparation = boot == .prepare
                    state = .ready
                    game.enter(boot)
                }
            } catch { failed(error) }
        }
    }

    func play() {
        if playing {
            NSRunningApplication.runningApplications(withBundleIdentifier: gameID).first?.activate()
        } else if needsPreparation {
            page = .game
            game.prepare()
        } else if pendingChanges {
            playAfterApply = true
            mods?.apply()
        } else {
            openGame()
        }
    }

    private func openGame() {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    func showLog() {
        NSWorkspace.shared.open(session.data.appendingPathComponent("Documents/log.txt"))
    }

    private func watchGame() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.publisher(for: name).sink { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let self, app?.bundleIdentifier == self.gameID else { return }
                self.gameChanged(name == NSWorkspace.didLaunchApplicationNotification)
            }.store(in: &observations)
        }
        gameChanged(!NSRunningApplication.runningApplications(withBundleIdentifier: gameID).isEmpty)
    }

    private func gameChanged(_ running: Bool) {
        playing = running
        interrupted = false
        modQueue.async { [self] in
            do {
                session.gameChanged(running)
                let abnormal = try session.interrupted()
                DispatchQueue.main.async { [abnormal] in self.interrupted = !self.playing && abnormal }
            } catch { failed(error) }
        }
    }

    func pickMods(folder: Bool) {
        guard let mods, page == .mods else {
            page = .game
            game.pick(folder: folder)
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = !folder
        panel.begin { response in
            if response == .OK { mods.take(panel.urls, game: self.game) }
        }
    }

    private func observeMods() {
        mods?.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &observations)
        mods?.$showingGame.receive(on: DispatchQueue.main).sink { [weak self] show in
            if show {
                self?.page = .game
                self?.mods?.showingGame = false
            }
        }.store(in: &observations)
        mods?.$refused.sink { [weak self] notice in
            if let notice { self?.modsState.notice = notice }
        }.store(in: &observations)
        mods?.$applying.sink { [weak self] active in
            if active { self?.applying = self?.progress?.flag }
        }.store(in: &observations)
        mods?.$page.sink { [weak self] page in
            self?.pendingChanges = page.canApply
            self?.modsState.selection.formIntersection(page.packs.map(\.id))
        }.store(in: &observations)
        mods?.$applied.receive(on: DispatchQueue.main).sink { [weak self] success in
            guard let self, success else { return }
            self.mods?.applied = false
            if self.playAfterApply {
                self.playAfterApply = false
                self.openGame()
            } else if self.playing {
                self.modsState.notice = (ManagerText.applied, "")
            }
        }.store(in: &observations)
        mods?.$applyError.sink { [weak self] error in
            guard let self, let error else { return }
            self.playAfterApply = false
            if self.applying?.isCancelled != true {
                self.modsState.notice = (ManagerText.applyFailure, ManagerText.noChange(error))
            }
        }.store(in: &observations)
        mods?.$applyProgress.sink { [weak self] step in
            if let step {
                self?.progress?.line = step.line
                self?.progress?.value = step.value
            }
        }.store(in: &observations)
    }

    private func observeModels() {
        observeMods()
        intake!.onChange = { [weak self] in
            guard let self else { return }
            let items = self.intake!.pending
            self.mods?.pending = items
            self.game.received = items.count
        }
        intake!.onUnsettled = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if NSApp.isActive { self?.intake?.scan() }
            }
        }
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.intake?.scan() }.store(in: &observations)
        intake!.scan()
        game.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &observations)
        game.$doing.dropFirst().sink { [weak self] action in
            if action == nil { self?.refreshGame() }
        }.store(in: &observations)
        game.$phase.sink { [weak self] phase in
            if let phase { self?.progress?.line = phase }
        }.store(in: &observations)
    }

    private func refreshGame() {
        modQueue.async { [self] in
            let boot = DeviceBoot(home).state
            DispatchQueue.main.async { [self] in
                if boot == .ready {
                    if let mods {
                        mods.reload()
                    } else {
                        mods = ModModel(intake: intake!)
                        observeMods()
                    }
                }
                hasGame = boot == .ready
                needsPreparation = boot == .prepare
            }
        }
    }

    func changeData(_ work: () throws -> Void) throws -> Bool {
        let changed = try session.changeData(work)
        if !changed { DispatchQueue.main.async { self.game.deleteError = ManagerText.quitFirst } }
        return changed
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
        if !success { model.playAfterApply = false }
        model.progress = nil
    }
}
