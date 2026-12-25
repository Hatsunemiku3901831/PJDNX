import PJDModKit
import SwiftUI

final class PJDGameManager: ObservableObject {
    private let queue = DispatchQueue(label: "pjd.devmods.game")
    private let importer = GameImport(pjdHome)
    private var picked = [URL](), scoped = [URL](), sources = [URL]()
    private var task: PJDLongTask?
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
    let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as! String
    let package = ProcessInfo.processInfo.environment["PJD_PACKAGE"]!
    var onBase: (() -> Void)?
    @Published var scan: GameScan
    private var disk: GameScan
    @Published var scanning = false
    @Published var receiving = false
    @Published var consume = false
    @Published var completed = false
    @Published var checked = Set<String>()
    @Published var doing: String?
    @Published var phase: String?
    @Published var message: String?
    @Published var refused: String?
    @Published var progress: (title: String, line: String, value: Double)?
    @Published var failed = [GameResult]()
    @Published var prepareError: GameNote?
    @Published var received = pjdPending().count
    private(set) var available = 0, mods = 0, originals = 0, keys = 0
    private(set) var external = false, canConsume = false
    private var pickedKeys = false

    init() {
        let initial = queue.sync { [importer] in try! importer.scan([]) }
        scan = initial
        disk = initial
    }

    var selected: Bool { pickedKeys || !sources.isEmpty }
    var installed: [GameScan.Row] { disk.rows.filter { $0.state != .missing } }
    var base: Bool { installed.contains { $0.name == "romfs" && $0.state == .installed } }
    var content: String {
        GameText.content(version: version, base: base,
                         dlc: installed.filter { $0.state == .installed && $0.name != "romfs" }.count)
    }
    var used: Int { installed.reduce(0) { $0 + $1.bytes } }
    var missing: [GameScan.Row] {
        sorted(scan.rows.filter { row in row.name != "romfs" && !installed.contains { $0.name == row.name } })
    }
    var write: Int { importer.need(Array(checked), consume: false) }
    var need: Int { importer.need(Array(checked), consume: consume) }
    func record(_ name: String) -> GameRecord? { importer.records.first { $0.name == name } }
    func title(_ name: String) -> String {
        if name == "romfs" { return GameText.base(version: version) }
        if let row = record(name), !row.label.isEmpty { return row.label }
        return String(format: "DLC %05X", 0x47000 + Int(name)!)
    }
    func sorted(_ rows: [GameScan.Row]) -> [GameScan.Row] {
        rows.sorted { title($0.name).localizedStandardCompare(title($1.name)) == .orderedAscending }
    }

    func pick(folder: Bool) {
        PJDPicker.show(folder: folder, from: controller!) { urls in
            self.receiving = true
            pjdTake(urls, game: self) { _, failures in
                self.receiving = false
                if !failures.isEmpty { self.refused = failures.joined(separator: "\n") }
            }
        }
    }

    func take(_ intake: DeviceIntake, scoped: [URL]) {
        self.scoped += scoped
        picked += intake.game
        if !intake.keys.isEmpty { pickedKeys = true }
        look(keys: intake.keys)
    }

    func releaseSources() {
        for url in scoped { url.stopAccessingSecurityScopedResource() }
        scoped = []
        picked = []
        sources = []
        pickedKeys = false
    }

    func discard() {
        releaseSources()
        checked = []
        consume = false
        failed = []
        scan = disk
    }

    func look(keys: [URL] = [], keepFailures: Bool = false) {
        if !keepFailures { failed = [] }
        scanning = true
        queue.async { [self, picked, inbox = pjdInbox] in
            let intake: DeviceIntake
            do {
                intake = try DeviceIntake(inbox.entries())
            } catch {
                fputs("[RED] devmods: game inbox: \(error.localizedDescription)\n", stderr)
                intake = try! DeviceIntake([])
            }
            let urls = picked + intake.game
            do {
                for key in keys { try importer.storeKeys(key) }
                var found = try importer.scan(urls)
                for key in intake.keys where found.keys != .fine {
                    try importer.storeKeys(key)
                    found = try importer.scan(urls)
                }
                let disk = urls.isEmpty ? found : try importer.scan([])
                let space = try Self.capacity()
                let mods = try Self.size([pjdHome.mods]), originals = try Self.size(intake.game)
                let stored = importer.hasKeys ? try Self.size([pjdHome.keys]) : 0
                let inside = pjdHome.inbox.standardizedFileURL.path + "/"
                let external = urls.contains {
                    (try? $0.resourceValues(forKeys: [.volumeIsInternalKey]).volumeIsInternal) == false
                }
                DispatchQueue.main.async { [self, found] in
                    let names = Set(found.rows.filter { $0.state == .found }.map(\.name))
                    let old = scan.rows.filter { $0.state == .found }.map(\.name)
                    checked = checked.intersection(names).union(names.subtracting(old))
                    sources = urls
                    self.external = external
                    canConsume = !urls.isEmpty && urls.allSatisfy { $0.standardizedFileURL.path.hasPrefix(inside) }
                    if !canConsume { consume = false }
                    self.disk = disk
                    (available, self.mods, self.originals, self.keys) = (space, mods, originals, stored)
                    scan = found
                    scanning = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.refused = DeviceText.reason(error)
                    self.scanning = false
                }
            }
        }
    }

    func run() {
        let job = PJDLongTask(title: "导入游戏内容")
        task = job
        failed = []
        message = nil
        completed = false
        prepareError = nil
        progress = nil
        doing = GameText.importing
        queue.async { [self, sources, checked, consume] in
            let start = ProcessInfo.processInfo.systemUptime
            var last = 0.0, offset = 0
            let results = try? importer.run(sources, names: Array(checked), consume: consume, available: Self.capacity,
                                            progress: { item in
                if item.bytes == offset + record(item.name)!.bytes {
                    offset = item.bytes
                    pjdLogMemory("gameimport \(item.name)")
                }
                let now = ProcessInfo.processInfo.systemUptime
                guard now - last >= 0.25 || item.bytes == item.total else { return }
                last = now
                let title = GameText.item(self.title(item.name), index: item.index, count: item.count)
                let line = GameText.progress(verb: GameText.write, done: item.bytes, total: item.total,
                                             seconds: now - start)
                DispatchQueue.main.async {
                    self.progress = (title, line, Double(item.bytes) / Double(item.total))
                    job.update(title, (item.bytes, item.total))
                }
            }, cancelled: { job.flag.isCancelled })
            let stopped = results == nil || job.flag.isCancelled
            let success = results?.filter(\.ok) ?? []
            if !stopped {
                let bytes = success.reduce(0) { $0 + record($1.name)!.bytes }
                let time = String(format: "%.1f", ProcessInfo.processInfo.systemUptime - start)
                fputs("PJDIOS: gameimport \(success.count) images \(bytes) bytes in \(time) s\n", stderr)
            }
            let current = try! importer.scan([])
            DispatchQueue.main.async { [self] in
                job.finish(success: !stopped)
                task = nil
                disk = current
                failed = results?.filter { !$0.ok } ?? []
                if base && !stopped {
                    prepare(imported: !success.isEmpty)
                } else {
                    if stopped { message = GameText.stopped }
                    completed = !stopped && !success.isEmpty
                    doing = nil
                    look(keepFailures: true)
                }
            }
        }
    }

    func cancel() { task?.flag.cancel() }
    func quit() { pjdQuit() }

    func prepare(imported: Bool = true) {
        let job = PJDLongTask(title: "正在收尾", background: false)
        prepareError = nil
        if doing == nil {
            failed = []
            doing = GameText.preparingTitle
        }
        phase = GameText.finishing
        let names = installed.filter { $0.state == .installed }.map(\.name)
        queue.async { [self] in
            var changed = false, failure: GameNote?, update: String?
            do {
                if !DeviceBase.isCurrent(pjdHome, installed: names) {
                    let start = ProcessInfo.processInfo.systemUptime
                    try DeviceBase.build(pjdHome)
                    changed = true
                    let time = String(format: "%.1f", ProcessInfo.processInfo.systemUptime - start)
                    fputs("PJDIOS: gamebase in \(time) s\n", stderr)
                    pjdLogMemory("gamebase")
                    let library = try pjdLibrary()
                    if try !library.management().packs.isEmpty {
                        DispatchQueue.main.async { self.phase = GameText.updating }
                        try library.apply(mounted: pjdBoot.mounted)
                        pjdLogMemory("gameapply")
                    }
                }
            } catch {
                if changed { update = GameText.updateFailed(DeviceText.reason(error)) }
                else { failure = GameNote(error) }
            }
            DispatchQueue.main.async { [self, changed, failure, update] in
                job.finish(success: failure == nil)
                if changed { onBase?() }
                completed = imported && failure == nil
                message = update
                prepareError = failure
                doing = nil
                phase = nil
                look(keepFailures: true)
            }
        }
    }

    private static func capacity() throws -> Int {
        let volume = URL(fileURLWithPath: pjdHome.mods.path, isDirectory: true)
        let values = try volume.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Int(values.volumeAvailableCapacityForImportantUsage!)
    }

    private static func size(_ urls: [URL]) throws -> Int {
        var bytes = 0
        for url in urls {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values.isDirectory! {
                let files = try FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])
                bytes += try size(files)
            } else {
                bytes += values.fileSize!
            }
        }
        return bytes
    }
}
