import PJDModKit
import SwiftUI

private var damaged = Set<String>()

final class PJDGameManager: ObservableObject {
    private let queue = DispatchQueue(label: "pjd.devmods.game")
    private let importer = GameImport(pjdHome)
    private var picked = [URL](), scoped = [URL](), sources = [URL]()
    private var originalFiles = [URL](), keyFiles = [URL]()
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
    @Published var deleted = false
    @Published var deleteError: String?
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
    func bad(_ row: GameScan.Row) -> Bool {
        row.state == .wrong || (row.state == .installed && damaged.contains(row.name))
    }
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
        queue.async { [self, picked, damaged, inbox = pjdInbox] in
            let intake: DeviceIntake
            do {
                intake = try DeviceIntake(inbox.entries())
            } catch {
                fputs("[RED] devmods: game inbox: \(error.localizedDescription)\n", stderr)
                intake = try! DeviceIntake([])
            }
            let urls = picked + intake.game
            do {
                // Imports share this queue, so whatever is half written here was left by a killed one.
                try importer.clearParts()
                try importer.storeKeys(keys)
                var found = try importer.scan(urls, again: damaged)
                for key in intake.keys where found.keys != .fine {
                    guard (try? importer.storeKeys(key)) != nil else { continue }
                    found = try importer.scan(urls, again: damaged)
                }
                let disk = try importer.scan([])
                let space = try Self.capacity()
                let inside = pjdHome.inbox.standardizedFileURL.path + "/"
                var paths = Set<String>()
                let files = found.originals.filter {
                    let path = $0.standardizedFileURL.path
                    return path.hasPrefix(inside) && paths.insert(path).inserted
                }
                let mods = try Self.size([pjdHome.mods]), originals = try Self.size(files)
                let stored = importer.hasKeys ? try Self.size([pjdHome.keys]) : 0
                let external = urls.contains {
                    (try? $0.resourceValues(forKeys: [.volumeIsInternalKey]).volumeIsInternal) == false
                }
                DispatchQueue.main.async { [self, found] in
                    let names = Set(found.rows.filter { $0.state == .found }.map(\.name))
                    let old = scan.rows.filter { $0.state == .found }.map(\.name)
                    checked = checked.intersection(names).union(names.subtracting(old))
                    sources = urls
                    originalFiles = files
                    keyFiles = intake.keys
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
            let report = reporter(job, verb: GameText.write, start: start)
            var offset = 0
            let results = try? importer.run(sources, names: Array(checked), consume: consume, available: Self.capacity,
                                            progress: { item in
                if item.bytes == offset + record(item.name)!.bytes {
                    offset = item.bytes
                    pjdLogMemory("gameimport \(item.name)")
                }
                report(item)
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
                damaged.subtract(success.map(\.name))
                failed = results?.filter { !$0.ok } ?? []
                if base && !stopped {
                    prepare(imported: !success.isEmpty)
                } else {
                    if stopped { message = GameText.stopped }
                    doing = nil
                    look(keepFailures: true)
                }
            }
        }
    }

    private func reporter(_ job: PJDLongTask, verb: String, start: Double) -> (GameProgress) -> Void {
        var last = 0.0
        return { item in
            let now = ProcessInfo.processInfo.systemUptime
            guard now - last >= 0.25 || item.bytes == item.total else { return }
            last = now
            let title = GameText.item(self.title(item.name), index: item.index, count: item.count)
            let line = GameText.progress(verb: verb, done: item.bytes, total: item.total, seconds: now - start)
            DispatchQueue.main.async {
                self.progress = (title, line, Double(item.bytes) / Double(item.total))
                job.update(title, (item.bytes, item.total))
            }
        }
    }

    func verify() {
        let job = PJDLongTask(title: "检查游戏内容")
        task = job
        progress = nil
        doing = GameText.checking
        queue.async { [self] in
            let start = ProcessInfo.processInfo.systemUptime
            let result = Result {
                try importer.verify(progress: reporter(job, verb: GameText.read, start: start),
                                    cancelled: { job.flag.isCancelled })
            }
            DispatchQueue.main.async { [self] in
                task = nil
                doing = nil
                guard !job.flag.isCancelled else { job.finish(success: false); return }
                switch result {
                case .success(let results):
                    job.finish(success: true)
                    let time = String(format: "%.1f", ProcessInfo.processInfo.systemUptime - start)
                    fputs("PJDIOS: gameverify \(results.count) images in \(time) s\n", stderr)
                    damaged = Set(results.filter { !$0.ok }.map(\.name))
                    message = installed.contains(where: bad) ? nil : GameText.verified(results.count)
                case .failure(let error):
                    job.finish(success: false)
                    message = DeviceText.reason(error)
                }
                look()
            }
        }
    }

    func remove(_ name: String) {
        scanning = true
        queue.async { [self] in
            do {
                try importer.remove([name])
                let current = try! importer.scan([])
                DispatchQueue.main.async { [self] in
                    disk = current
                    deleted = true
                    scanning = false
                    prepare(imported: false)
                }
            } catch {
                DispatchQueue.main.async {
                    self.deleteError = DeviceText.reason(error)
                    self.scanning = false
                }
            }
        }
    }

    func clean(keys: Bool) {
        scanning = true
        queue.async { [self, files = keys ? keyFiles : originalFiles] in
            var failures = [String]()
            if keys {
                do { try importer.removeKeys() } catch { failures.append(error.localizedDescription) }
            }
            for file in files {
                do { try FileManager.default.removeItem(at: file) } catch { failures.append(error.localizedDescription) }
            }
            DispatchQueue.main.async { [self, failures] in
                if !failures.isEmpty { deleteError = failures.joined(separator: "\n") }
                look()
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
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileAllocatedSizeKey])
            if values.isDirectory! {
                let files = try FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileAllocatedSizeKey])
                bytes += try size(files)
            } else {
                bytes += values.fileAllocatedSize!
            }
        }
        return bytes
    }
}
