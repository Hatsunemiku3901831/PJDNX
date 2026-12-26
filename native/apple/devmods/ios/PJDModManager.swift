import PJDModKit
import SwiftUI
import UIKit

private var focusGame: (@convention(c) (Int32) -> Void)!
private var quitGame: (@convention(c) () -> Void)!
private(set) var controller: UIHostingController<PJDPage>?
private var awaitingScene = false

@_cdecl("pjd_devmods_hooks")
public func pjdDevModsHooks(_ focus: @escaping @convention(c) (Int32) -> Void,
                            _ quit: @escaping @convention(c) () -> Void) {
    focusGame = focus
    quitGame = quit
}

@_cdecl("pjd_devmods_launch")
public func pjdDevModsLaunch() {
    let center = NotificationCenter.default
    center.addObserver(forName: pjdPendingChanged, object: nil, queue: .main) { _ in
        pendingChanged()
    }
    center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { _ in
        if awaitingScene { pjdShowMods() }
    }
    PJDLongTask.register()
}

@_cdecl("pjd_devmods_showing")
public func pjdDevModsShowing() -> Bool { controller != nil }

private func pendingChanged() {
    let items = pjdPending()
    if let page = controller?.rootView {
        page.mods?.pending = items
        page.game.received = items.count
    } else if pjdBoot.state == .ready && !items.isEmpty {
        pjdShowMods()
    }
}

func pjdShowMods() {
    guard controller == nil else { return }
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    guard let scene = scenes.first(where: { $0.session.role == .windowApplication && $0.activationState == .foregroundActive }) else {
        // A cold share can finish before the scene has delivered the game's focus events.
        awaitingScene = true
        return
    }
    let root = scene.keyWindow!.rootViewController!
    let mods = pjdBoot.state == .ready ? PJDModManager() : nil
    let game = PJDGameManager()
    game.onBase = { mods?.reload() }
    let view = UIHostingController(rootView: PJDPage(mods: mods, game: game))
    view.modalPresentationStyle = .fullScreen
    root.present(view, animated: false)
    guard root.presentedViewController === view else {
        awaitingScene = true
        return
    }
    awaitingScene = false
    controller = view
    dm_rotation_set(nil)
    focusGame(0)
    focusGame(1)
    pjdLogMemory("modui open")
}

func pjdQuit() {
    controller!.rootView.game.releaseSources()
    quitGame()
    exit(0)
}

func pjdLibrary() throws -> DeviceLibrary {
    try DeviceLibrary(mods: pjdHome.mods, base: pjdHome.base, mod: pjdHome.base.appendingPathComponent("MOD"))
}

final class PJDModManager: ObservableObject {
    private var library: DeviceLibrary
    private let queue = DispatchQueue(label: "pjd.devmods.library")
    private var task: PJDLongTask?
    @Published var page: DeviceManagement
    @Published var pending = pjdPending()
    @Published var receiving = false
    @Published var showingGame = false
    @Published var showingImport = false
    @Published var importing = false
    @Published var source = ""
    @Published var step: DeviceLine?
    @Published var results = [DeviceResultRow]()
    @Published var applying = false
    @Published var applied = false
    @Published var applyError: String?
    @Published var refused: (title: String, reason: String)?

    init() {
        library = try! pjdLibrary()
        page = try! library.management()
    }

    func reload() {
        library = try! pjdLibrary()
        page = try! library.management()
    }

    func close() {
        controller!.dismiss(animated: false) {
            controller!.rootView.game.releaseSources()
            controller = nil
            dm_rotation_set(nil)
            pjdLogMemory("modui close")
            focusGame(2)
            focusGame(3)
        }
    }

    func quit() {
        pjdQuit()
    }

    func toggle(_ pack: DevicePack, enabled: Bool) {
        edit(enabled ? DeviceText.cannotEnable : DeviceText.cannotDisable) {
            try library.setEnabled(pack.id, enabled: enabled)
        }
    }

    func delete(_ pack: DevicePack) {
        edit(DeviceText.cannotDelete) { try library.delete(pack.id) }
    }

    private func edit(_ title: String, _ change: () throws -> Void) {
        do {
            try change()
        } catch {
            refused = (title, DeviceText.reason(error))
        }
        page = try! library.management()
    }

    func move(_ offsets: IndexSet, to target: Int) {
        var ids = page.resources.map(\.id)
        ids.move(fromOffsets: offsets, toOffset: target)
        try! library.setOrder(ids)
        page = try! library.management()
    }

    func pick(folder: Bool, game: PJDGameManager) {
        PJDPicker.show(folder: folder, from: controller!) { urls in
            self.receiving = true
            pjdTake(urls, game: game) { showGame, failures in
                self.receiving = false
                self.showingGame = showGame
                if showGame {
                    game.refused = failures.isEmpty ? nil : failures.joined(separator: "\n")
                } else if !failures.isEmpty {
                    self.refused = (DeviceText.cannotReceive, failures.joined(separator: "\n"))
                }
            }
        }
    }

    func discard(_ item: DevicePending) {
        try! pjdInbox.finish(item, failure: nil)
        rescan()
    }

    private func rescan() {
        pjdDevModsActive()
        pending = pjdPending()
    }

    func apply() {
        let task = PJDLongTask(title: "应用更改", background: false)
        applying = true
        queue.async {
            let failure: String?
            do {
                try self.library.apply(mounted: pjdBoot.mounted)
                failure = nil
            } catch {
                failure = DeviceText.reason(error)
            }
            pjdLogMemory("modapply")
            DispatchQueue.main.async {
                task.finish(success: true)
                self.applying = false
                if let failure {
                    self.applyError = failure
                } else {
                    self.page = try! self.library.management()
                    self.applied = true
                }
            }
        }
    }

    func importAll(movies: Bool = true) {
        let task = PJDLongTask(title: "导入 MOD")
        self.task = task
        let items = pending, flag = task.flag
        results = []
        importing = true
        beginSource(items[0], index: 1, count: items.count)
        showingImport = true
        queue.async { [inbox = pjdInbox] in
            var rows = [DeviceResultRow](), cancelled = false
            for (i, item) in items.enumerated() {
                if i > 0 {
                    DispatchQueue.main.async { self.beginSource(item, index: i + 1, count: items.count) }
                }
                let result = autoreleasepool { self.receive(item, inbox: inbox, flag: flag, movies: movies) }
                let report = DispatchQueue.main.sync {
                    if flag.isCancelled { return DeviceImportReport(cancelled: item.name) }
                    try! inbox.finish(item, failure: result.failure)
                    return result
                }
                rows += report.rows
                if report.cancelled {
                    cancelled = true
                    break
                }
            }
            DispatchQueue.main.async { [rows, cancelled] in
                task.finish(success: !cancelled)
                self.task = nil
                self.results = rows
                self.importing = false
                self.rescan()
                self.page = try! self.library.management()
            }
        }
    }

    func cancel() {
        task?.flag.cancel()
    }

    private func beginSource(_ item: DevicePending, index: Int, count: Int) {
        source = DeviceText.source(item.name, index: index, count: count)
        step = nil
    }

    private func receive(_ item: DevicePending, inbox: DeviceInbox, flag: Progress,
                         movies: Bool) -> DeviceImportReport {
        let volume = URL(fileURLWithPath: inbox.mods.path, isDirectory: true)
        let values = try! volume.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let media = inbox.mods.appendingPathComponent("tmp/" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: media, withIntermediateDirectories: false)
        defer { try! FileManager.default.removeItem(at: media) }
        let imported = ISO8601DateFormatter().string(from: Date())
        let start = ProcessInfo.processInfo.systemUptime
        return try! library.importReport(item.url, available: Int(values.volumeAvailableCapacityForImportantUsage!),
                                         media: media, imported: imported, movies: movies,
                                         progress: { stage, done, total, written in
            if ["转制", "试合并", "场景", "衣装", "资源"].contains(stage) {
                pjdLogMemory("modimport \(stage) \(done)/\(total)")
            }
            let line = DeviceText.progress(stage, done: done, total: total, written: written,
                                           seconds: ProcessInfo.processInfo.systemUptime - start)
            DispatchQueue.main.async {
                self.step = line
                self.task?.update(line.title, stage == "解包" ? nil : (done, total))
            }
        }, cancelled: { flag.isCancelled })
    }
}
