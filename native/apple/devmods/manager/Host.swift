import AppKit
import Combine
import PJDManage
import PJDModKit

final class ManagerDelegate: NSObject, NSApplicationDelegate {
    let model = Manager()

    func applicationDidFinishLaunching(_ notification: Notification) { model.start() }

    func application(_ application: NSApplication, open urls: [URL]) { model.receive(urls) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.progress != nil, !model.quitConfirmed else { return .terminateNow }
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
    var profiles: Profiles? { session.profiles }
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
    private var early = [URL]()
    lazy var edits = Edits { [weak self] snapshot in self?.restore(snapshot) }
    private var noteStart: (text: String, snapshot: Edits.Snapshot)?
    private var applying: Progress?
    @Published var dataPath = ""
    @Published var dataSize: Int?
    @Published var moving: Progress?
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
                    DispatchQueue.main.async { self.watchGame() }
                }
                guard let library = try session.start(host: self) else {
                    DispatchQueue.main.async { self.state = .missing(self.session.data.path) }
                    return
                }
                let saved = try Preferences(app: app, place: session.place)
                let notes = try Notes(home: home), profiles = session.profiles!
                let received = library.intake.pending.count
                DispatchQueue.main.async { [self] in
                    dataPath = session.data.path
                    preferences = saved
                    intake = library.intake
                    modsState.notes = notes
                    modsState.profiles = profiles
                    mods = library.mods
                    game = GameModel(host: self, importer: GameImport(home), received: received)
                    observeModels()
                    hasGame = mods != nil
                    page = hasGame ? .mods : .game
                    needsPreparation = library.boot == .prepare
                    state = .ready
                    game.enter(library.boot)
                    if !early.isEmpty {
                        receive(early)
                        early = []
                    }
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

    func openGame() {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    func exitGame() {
        NSRunningApplication.runningApplications(withBundleIdentifier: gameID).first?.terminate()
    }

    func revealData() {
        NSWorkspace.shared.activateFileViewerSelecting([session.data])
    }

    func showLog() {
        NSWorkspace.shared.open(session.data.appendingPathComponent("Documents/log.txt"))
    }

    private func watchGame() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == gameID else { return }
                gameChanged(name == NSWorkspace.didLaunchApplicationNotification)
            }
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
        pick(folder: folder, game: game)
    }

    func receive(_ urls: [URL]) {
        guard moving == nil else { return }
        guard case .ready = state else {
            early += urls
            return
        }
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        if let mods, page == .mods {
            mods.take(files, game: game)
        } else {
            page = .game
            game.receiving = true
            intake!.take(files, game: game) { _, failures in
                self.game.receiving = false
                if !failures.isEmpty { self.game.refused = failures.joined(separator: "\n") }
            }
        }
    }

    func editingNote(_ pack: DevicePack, focused: Bool) {
        modQueue.async { [self, text = modsState.notes[pack.id]] in
            do {
                if focused {
                    noteStart = try (text, Edits.Snapshot(home: home, note: true))
                } else if let start = noteStart {
                    noteStart = nil
                    guard start.text != text else { return }
                    let after = try Edits.Snapshot(home: home, note: true)
                    DispatchQueue.main.async {
                        self.edits.record(ManagerText.editNote(pack.title), before: start.snapshot, after: after)
                    }
                }
            } catch { failed(error) }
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
        mods?.$importing.sink { [weak self] importing in
            if importing { self?.edits.clear() }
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
            self.edits.clear()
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
        game.onApply = { [weak self] in self?.edits.manager?.removeAllActions() }
        observeMods()
        intake!.onChange = { [weak self] in
            guard let self else { return }
            let items = self.intake!.pending
            self.mods?.pending = items
            self.game.received = items.count
        }
        intake!.onUnsettled = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if NSApp.isActive, self?.moving == nil { self?.intake?.scan() }
            }
        }
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in if self?.moving == nil { self?.intake?.scan() } }.store(in: &observations)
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
                if boot != .ready {
                    mods = nil
                    pendingChanges = false
                    edits.manager?.removeAllActions()
                } else if let mods {
                    mods.reload()
                } else {
                    mods = ModModel(intake: intake!)
                    observeMods()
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
            if response == .OK { self.receive(panel.urls) }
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
    var quitConfirmed = false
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

extension Manager {
    var dataBlocked: String? {
        if playing { return ManagerText.quitFirst }
        if let intake, intake.waiting > 0 { return DeviceText.receiving }
        if let game, game.received > 0 { return ManagerText.pendingData }
        return nil
    }

    func measureData() {
        modQueue.async { [self] in
            do {
                let bytes = try Relocation.bytes(at: session.data)
                DispatchQueue.main.async { self.dataSize = bytes }
            } catch { failed(error) }
        }
    }

    func pickData(existing: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.begin { response in
            if response == .OK, let url = panel.url {
                self.relocate(existing ? .use(url) : .move(url))
            }
        }
    }

    func relocate(_ request: Relocation) {
        guard dataBlocked == nil else { return }
        if case .ready = state, busy { return }
        let flag = Progress(totalUnitCount: 0)
        moving = flag
        progress = (ManagerText.moving, "", nil, flag)
        modQueue.async { [self] in
            let previous = session.data.path
            do {
                try session.relocate(request, app: app, progress: flag) { question in
                    DispatchQueue.main.sync { self.ask(question) }
                }
            } catch {
                DispatchQueue.main.sync {
                    let alert = NSAlert()
                    alert.messageText = DeviceText.reason(error)
                    alert.addButton(withTitle: DeviceText.ok)
                    alert.runModal()
                }
            }
            let changed = session.data.path != previous
            DispatchQueue.main.async { [self] in
                moving = nil
                progress = nil
                if changed {
                    observations.removeAll()
                    edits.clear()
                    game?.releaseSources()
                    noteStart = nil
                    pendingChanges = false
                    hasGame = false
                    needsPreparation = false
                    modsState = ModsState()
                    search = ""
                    dataSize = nil
                    intake = nil
                    mods = nil
                    game = nil
                    start()
                }
            }
        }
    }

    private func ask(_ question: Relocation.Question) -> Relocation.Answer {
        let alert = NSAlert()
        var buttons: [(String, Relocation.Answer)]
        switch question {
        case let .existing(there, here, missing, replace):
            alert.messageText = ManagerText.existing(there, here, missing)
            buttons = [(ManagerText.useThere, .use)]
            if replace { buttons.append((ManagerText.replace, .replace)) }
            buttons.append((DeviceText.cancel, .cancel))
        case let .start(path, occupied, last):
            alert.messageText = ManagerText.startOver(path)
            buttons = occupied ? [(ManagerText.useOld(last), .use), (ManagerText.moveAside, .fresh)]
                               : [(ManagerText.startEmpty, .fresh)]
            buttons.append((DeviceText.cancel, .cancel))
        case .remove(let path, let bytes):
            alert.messageText = ManagerText.removeOld(path, bytes)
            buttons = [(ManagerText.keepOld, .cancel), (ManagerText.removeOld, .remove)]
        case .left(let path):
            alert.messageText = ManagerText.left(path)
            buttons = [(DeviceText.ok, .cancel)]
        case .aside(let path):
            alert.messageText = ManagerText.aside(path)
            buttons = [(DeviceText.ok, .cancel)]
        }
        for (title, answer) in buttons {
            let button = alert.addButton(withTitle: title)
            if answer == .remove || answer == .replace { button.hasDestructiveAction = true }
            if answer == .cancel { button.keyEquivalent = "\u{1b}" }
        }
        return buttons[alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue].1
    }
}
