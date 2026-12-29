import PJDModKit
import SwiftUI

public final class ModModel: ObservableObject {
    private var library: DeviceLibrary
    private let intake: Intake
    private var host: ManageHost { intake.host }
    private var queue: DispatchQueue { host.modQueue }
    private var task: ManageTask?
    @Published public var page: DeviceManagement
    @Published public var pending: [DevicePending]
    @Published public var receiving = false
    @Published public var showingGame = false
    @Published public var showingImport = false
    @Published public var importing = false
    @Published public var source = ""
    @Published public var step: DeviceLine?
    @Published public var results = [DeviceResultRow]()
    @Published public var applying = false
    @Published public var applied = false
    @Published public var applyError: String?
    @Published public var refused: (title: String, reason: String)?

    @Published public var applyProgress: (line: String, value: Double?)?

    public convenience init(intake: Intake) {
        self.init(intake: intake, library: try! intake.host.library())
    }

    init(intake: Intake, library: DeviceLibrary) {
        self.intake = intake
        self.library = library
        pending = intake.pending
        page = try! library.management()
    }

    public func reload() {
        library = try! host.library()
        page = try! library.management()
    }

    public func quit() {
        host.quit()
    }

    public func toggle(_ pack: DevicePack, enabled: Bool) {
        edit(enabled ? DeviceText.cannotEnable : DeviceText.cannotDisable) {
            try library.setEnabled(pack.id, enabled: enabled)
        }
    }

    public func delete(_ pack: DevicePack) {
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

    public func move(_ offsets: IndexSet, to target: Int) {
        var ids = page.resources.map(\.id)
        ids.move(fromOffsets: offsets, toOffset: target)
        try! library.setOrder(ids)
        page = try! library.management()
    }

    public func take(_ urls: [URL], game: GameModel) {
        receiving = true
        intake.take(urls, game: game) { showGame, failures in
            self.receiving = false
            self.showingGame = showGame
            if showGame {
                game.refused = failures.isEmpty ? nil : failures.joined(separator: "\n")
            } else if !failures.isEmpty {
                self.refused = (DeviceText.cannotReceive, failures.joined(separator: "\n"))
            }
        }
    }

    public func discard(_ item: DevicePending) {
        try! intake.inbox.finish(item, failure: nil)
        rescan()
    }

    private func rescan() {
        intake.scan()
        pending = intake.pending
    }

    public func apply() {
        let task = host.task(title: DeviceText.apply, background: false)
        self.task = task
        applyProgress = nil
        applying = true
        queue.async {
            let failure: String?
            do {
                try self.host.apply(self.library, progress: { stage, index, total in
                    let line = DeviceText.applyProgress(stage, index, total)
                    let value = total == 0 ? nil : (stage == "读歌" ? 0.0 : 0.5) + Double(index) / Double(2 * total)
                    DispatchQueue.main.async { self.applyProgress = (line, value) }
                }, cancelled: { task.flag.isCancelled })
                failure = nil
            } catch {
                failure = DeviceText.reason(error)
            }
            self.host.logMemory("modapply")
            DispatchQueue.main.async {
                task.finish(success: !task.flag.isCancelled)
                self.task = nil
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

    public func importAll(movies: Bool = true) {
        let task = host.task(title: "导入 MOD", background: true)
        self.task = task
        let selected = pending, flag = task.flag
        results = []
        source = ""
        step = nil
        importing = true
        showingImport = true
        queue.async { [inbox = intake.inbox] in
            let items: [DevicePending]
            do {
                items = try inbox.forImport(selected)
            } catch {
                DispatchQueue.main.async {
                    task.finish(success: false)
                    self.task = nil
                    self.importing = false
                    self.showingImport = false
                    self.refused = (DeviceText.cannotReceive, DeviceText.reason(error))
                }
                return
            }
            var rows = [DeviceResultRow](), cancelled = false
            for (i, item) in items.enumerated() {
                DispatchQueue.main.async { self.beginSource(item, index: i + 1, count: items.count) }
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

    public func cancel() {
        task?.flag.cancel()
    }

    private func beginSource(_ item: DevicePending, index: Int, count: Int) {
        source = DeviceText.source(item.name, index: index, count: count)
        step = nil
    }

    private func receive(_ item: DevicePending, inbox: DeviceInbox, flag: Progress,
                         movies: Bool) -> DeviceImportReport {
        let available = try! host.capacity()
        let media = inbox.mods.appendingPathComponent("tmp/" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: media, withIntermediateDirectories: false)
        defer { try! FileManager.default.removeItem(at: media) }
        let imported = ISO8601DateFormatter().string(from: Date())
        let start = ProcessInfo.processInfo.systemUptime
        return try! library.importReport(item.url, available: available,
                                         media: media, imported: imported, movies: movies, pending: item,
                                         progress: { stage, done, total, written in
            if ["转制", "试合并", "场景", "衣装", "资源"].contains(stage) {
                self.host.logMemory("modimport \(stage) \(done)/\(total)")
            }
            let line = DeviceText.progress(stage, done: done, total: total, written: written,
                                           seconds: ProcessInfo.processInfo.systemUptime - start)
            DispatchQueue.main.async {
                self.step = line
                self.task?.update(line.title, stage == "解包" || total == 0 ? nil : (done, total))
            }
        }, cancelled: { flag.isCancelled })
    }
}

extension ModModel {
    public func setOrder(_ ids: [String]) throws { try library.setOrder(ids) }

    public func setEnabled(_ ids: [String], enabled: Bool) throws {
        for id in ids { try library.setEnabled(id, enabled: enabled) }
    }

    public func delete(_ ids: [String], notes: inout Notes) throws {
        for id in ids {
            try library.delete(id)
            var profiles = try Profiles(home: host.home)
            try profiles.remove(id, home: host.home)
            notes[id] = ""
            try notes.save(home: host.home)
        }
    }

    public func changeProfile(_ change: Profiles.Change) throws {
        var profiles = try Profiles(home: host.home)
        try profiles.change(change, home: host.home, library: library)
    }

    public func management() throws -> DeviceManagement { try library.management() }
}
