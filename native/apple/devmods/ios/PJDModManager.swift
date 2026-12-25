import BackgroundTasks
import PJDModKit
import SwiftUI
import UIKit

private var focusGame: (@convention(c) (Int32) -> Void)!
private var quitGame: (@convention(c) () -> Void)!
private var controller: UIHostingController<PJDModView>?
private var awaitingScene = false
private let taskID = Bundle.main.bundleIdentifier! + ".modimport"
private let importTitle = "导入 MOD"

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
        if awaitingScene { pendingChanged() }
    }
    BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
        if let manager = controller?.rootView.manager, manager.importing {
            manager.attach(task as! BGContinuedProcessingTask)
        } else {
            task.setTaskCompleted(success: true)
        }
    }
}

@_cdecl("pjd_devmods_showing")
public func pjdDevModsShowing() -> Bool { controller != nil }

private func pendingChanged() {
    // Creating the manager without a base would crash. The game page lists pending imports then.
    guard pjdBoot.state == .ready else { return }
    awaitingScene = false
    let items = pjdPending()
    if let manager = controller?.rootView.manager {
        manager.pending = items
    } else if !items.isEmpty {
        pjdShowMods()
    }
}

func pjdShowMods() {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    guard let scene = scenes.first(where: { $0.session.role == .windowApplication && $0.activationState == .foregroundActive }) else {
        // A cold share can finish before the scene has delivered the game's focus events.
        awaitingScene = true
        return
    }
    let root = scene.keyWindow!.rootViewController!
    let view = UIHostingController(rootView: PJDModView(manager: PJDModManager()))
    view.modalPresentationStyle = .fullScreen
    root.present(view, animated: false)
    guard root.presentedViewController === view else {
        awaitingScene = true
        return
    }
    awaitingScene = false
    controller = view
    focusGame(0)
    focusGame(1)
    pjdLogMemory("modui open")
}

final class PJDModManager: ObservableObject {
    private let library: DeviceLibrary
    private let queue = DispatchQueue(label: "pjd.devmods.library")
    private var background: BGContinuedProcessingTask?
    private var cancellation: Progress?
    private var songProgress: (Int64, Int64)?
    @Published var page: DeviceManagement
    @Published var pending = pjdPending()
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
        library = try! DeviceLibrary(mods: pjdInbox.mods, base: pjdHome.base,
                                     mod: pjdHome.base.appendingPathComponent("MOD"))
        page = try! library.management()
    }

    func close() {
        controller!.dismiss(animated: false) {
            controller = nil
            pjdLogMemory("modui close")
            focusGame(2)
            focusGame(3)
        }
    }

    func quit() {
        quitGame()
        exit(0)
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

    func discard(_ item: DevicePending) {
        try! pjdInbox.finish(item, failure: nil)
        rescan()
    }

    private func rescan() {
        pjdDevModsActive()
        pending = pjdPending()
    }

    func apply() {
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

    func importAll() {
        let items = pending, flag = Progress(totalUnitCount: 0)
        cancellation = flag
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
                let result = autoreleasepool { self.receive(item, inbox: inbox, flag: flag) }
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
                self.background?.setTaskCompleted(success: !cancelled)
                self.background = nil
                self.cancellation = nil
                self.results = rows
                self.importing = false
                self.rescan()
                self.page = try! self.library.management()
            }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: taskID, title: importTitle, subtitle: "准备中")
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            fputs("PJDIOS: import without background task: \(error.localizedDescription)\n", stderr)
        }
    }

    func cancel() {
        cancellation?.cancel()
    }

    private func beginSource(_ item: DevicePending, index: Int, count: Int) {
        source = DeviceText.source(item.name, index: index, count: count)
        step = nil
        songProgress = nil
    }

    private func receive(_ item: DevicePending, inbox: DeviceInbox, flag: Progress) -> DeviceImportReport {
        let volume = URL(fileURLWithPath: inbox.mods.path, isDirectory: true)
        let values = try! volume.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let media = inbox.mods.appendingPathComponent("tmp/" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: media, withIntermediateDirectories: false)
        defer { try! FileManager.default.removeItem(at: media) }
        let imported = ISO8601DateFormatter().string(from: Date())
        let start = ProcessInfo.processInfo.systemUptime
        return try! library.importReport(item.url, available: Int(values.volumeAvailableCapacityForImportantUsage!),
                                         media: media, imported: imported, progress: { stage, done, total, written in
            if ["转制", "试合并", "场景", "衣装", "资源"].contains(stage) {
                pjdLogMemory("modimport \(stage) \(done)/\(total)")
            }
            let line = DeviceText.progress(stage, done: done, total: total, written: written,
                                           seconds: ProcessInfo.processInfo.systemUptime - start)
            DispatchQueue.main.async {
                self.step = line
                self.songProgress = stage == "解包" ? nil : (Int64(done), Int64(total))
                self.updateBackground(line)
            }
        }, cancelled: { flag.isCancelled })
    }

    func attach(_ task: BGContinuedProcessingTask) {
        background = task
        let flag = cancellation!
        task.expirationHandler = { flag.cancel() }
        if let step { updateBackground(step) }
    }

    private func updateBackground(_ line: DeviceLine) {
        if let (done, total) = songProgress {
            background?.progress.totalUnitCount = total
            background?.progress.completedUnitCount = done
        }
        background?.updateTitle(importTitle, subtitle: line.title)
    }
}
