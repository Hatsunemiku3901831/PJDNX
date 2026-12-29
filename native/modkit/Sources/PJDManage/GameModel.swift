import PJDModKit
import Combine
import Foundation

// A full check takes long, so its result outlives the page. Each data directory keeps its own.
private var checks = [String: Set<String>]()

public final class GameModel: ObservableObject {
    private let host: ManageHost
    private var queue: DispatchQueue { host.gameQueue }
    private let importer: GameImport
    private let folder: String
    private var damaged: Set<String> {
        get { checks[folder] ?? [] }
        set { checks[folder] = newValue }
    }
    private var picked = [URL](), scoped = [URL](), sources = [URL]()
    private var originalFiles = [URL](), keyFiles = [URL]()
    private var task: ManageTask?
    public var version: String { host.version }
    public var app: String { host.app }
    public var package: String { ProcessInfo.processInfo.environment["PJD_PACKAGE"]! }
    public var onApply: (() -> Void)?
    public var onBase: (() -> Void)?
    @Published public var scan: GameScan
    private var disk: GameScan
    @Published public var scanning = false
    @Published public var receiving = false
    @Published public var consume = false
    @Published public var completed = false
    @Published public var deleted = false
    @Published public var deleteError: String?
    @Published public var checked = Set<String>()
    @Published public var doing: String?
    @Published public var phase: String?
    @Published public var message: String?
    @Published public var refused: String?
    @Published public var progress: (title: String, line: String, value: Double)?
    @Published public var failed = [GameResult]()
    @Published public var prepareError: GameNote?
    @Published public var received: Int
    public private(set) var available = 0, mods = 0, originals = 0, keys = 0
    public private(set) var external = false, canConsume = false
    private var pickedKeys = false

    public init(host: ManageHost, importer: GameImport, received: Int) {
        self.host = host
        self.importer = importer
        folder = host.home.content.path
        self.received = received
        let initial = host.gameQueue.sync { try! importer.scan([]) }
        scan = initial
        disk = initial
    }

    public enum Status { case preparing, deleted, ready, failed(GameNote), damaged, empty, installed }
    public var status: Status {
        if doing == GameText.preparingTitle { return .preparing }
        if deleted { return .deleted }
        if completed { return .ready }
        if let error = prepareError { return .failed(error) }
        if installed.contains(where: bad) { return .damaged }
        return base ? .installed : .empty
    }

    public func enter(_ state: DeviceBoot.State) {
        if state == .prepare { prepare() }
        else if !scanning { look() }
    }

    public var busy: Bool { doing != nil || receiving || scanning }
    public var canRemoveDLC: Bool { host.canRemoveDLC }
    public func canStart(available: Int) -> Bool { !checked.isEmpty && GameText.fits(need: need, available: available) }
    public var selected: Bool { pickedKeys || !sources.isEmpty }
    public var installed: [GameScan.Row] { disk.rows.filter { $0.state != .missing } }
    public func bad(_ row: GameScan.Row) -> Bool {
        row.state == .wrong || (row.state == .installed && damaged.contains(row.name))
    }
    public var base: Bool { installed.contains { $0.name == "romfs" && $0.state == .installed } }
    public var content: String {
        GameText.content(version: version, base: base,
                         dlc: installed.filter { $0.state == .installed && $0.name != "romfs" }.count)
    }
    public var used: Int { installed.reduce(0) { $0 + $1.bytes } }
    public var missing: [GameScan.Row] {
        sorted(scan.rows.filter { row in row.name != "romfs" && !installed.contains { $0.name == row.name } })
    }
    public var installedBase: GameScan.Row? { installed.first { $0.name == "romfs" } }
    public var installedDLC: [GameScan.Row] { sorted(installed.filter { $0.name != "romfs" }) }
    public var foundBase: GameScan.Row? { scan.rows.first { $0.state == .found && $0.name == "romfs" } }
    private var foundDLC: [GameScan.Row] { scan.rows.filter { $0.state == .found && $0.name != "romfs" } }
    public var foundSongs: [GameScan.Row] { sorted(foundDLC.filter { !record($0.name)!.songs.isEmpty }) }
    public var unlocks: Int { foundDLC.filter { record($0.name)!.songs.isEmpty }.count }
    public var wrong: [GameScan.Row] {
        scan.rows.filter { row in
            row.state == .wrong && !installed.contains { $0.name == row.name && $0.note == row.note }
        }
    }
    public func toggle(_ name: String) {
        if checked.contains(name) { checked.remove(name) }
        else { checked.insert(name) }
    }
    public var write: Int { importer.need(Array(checked), consume: false) }
    public var need: Int { importer.need(Array(checked), consume: consume) }
    public func record(_ name: String) -> GameRecord? { importer.records.first { $0.name == name } }
    public func title(_ name: String) -> String {
        if name == "romfs" { return GameText.base(version: version) }
        if let row = record(name), !row.label.isEmpty { return row.label }
        return String(format: "DLC %05X", 0x47000 + Int(name)!)
    }
    private func sorted(_ rows: [GameScan.Row]) -> [GameScan.Row] {
        rows.sorted { title($0.name).localizedStandardCompare(title($1.name)) == .orderedAscending }
    }

    public func pick(folder: Bool) { host.pick(folder: folder, game: self) }

    public func take(_ intake: DeviceIntake, scoped: [URL]) {
        self.scoped += scoped
        picked += intake.game
        if !intake.keys.isEmpty { pickedKeys = true }
        look(keys: intake.keys)
    }

    public func releaseSources() {
        for url in scoped { url.stopAccessingSecurityScopedResource() }
        scoped = []
        picked = []
        sources = []
        pickedKeys = false
    }

    public func discard() {
        releaseSources()
        checked = []
        consume = false
        failed = []
        scan = disk
    }

    public func look(keys: [URL] = [], keepFailures: Bool = false) {
        if !keepFailures { failed = [] }
        scanning = true
        queue.async { [self, picked, damaged, inbox = DeviceInbox(host.home)] in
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
                let space = try host.capacity()
                let inside = host.home.inbox.standardizedFileURL.path + "/"
                var paths = Set<String>()
                let files = found.originals.filter {
                    let path = $0.standardizedFileURL.path
                    return path.hasPrefix(inside) && paths.insert(path).inserted
                }
                // Layers are clones of the files in ready, so they take almost no space of their own.
                let library = try FileManager.default.contentsOfDirectory(at: host.home.mods, includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent != "Layers" }
                let mods = try Self.size(library), originals = try Self.size(files)
                let stored = importer.hasKeys ? try Self.size([host.home.keys]) : 0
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

    public func run() {
        deleted = false
        let job = host.task(title: "导入游戏内容", background: true)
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
            let results = try? importer.run(sources, names: Array(checked), consume: consume, available: host.capacity,
                                            progress: { item in
                if item.bytes == offset + record(item.name)!.bytes {
                    offset = item.bytes
                    host.logMemory("gameimport \(item.name)")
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

    private func reporter(_ job: ManageTask, verb: String, start: Double) -> (GameProgress) -> Void {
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

    public func verify() {
        deleted = false
        let job = host.task(title: "检查游戏内容", background: true)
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

    public func remove(_ name: String) {
        scanning = true
        queue.async { [self] in
            do {
                guard try host.changeData({ try importer.remove([name]) }) else {
                    DispatchQueue.main.async { self.scanning = false }
                    return
                }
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

    public func clean(keys: Bool) {
        scanning = true
        queue.async { [self, files = keys ? keyFiles : originalFiles] in
            var failures = [String]()
            if keys {
                do { try importer.removeKeys() } catch { failures.append(error.localizedDescription) }
            }
            for file in files {
                do { try FileManager.default.removeItem(at: file) }
                catch { failures.append(error.localizedDescription) }
            }
            DispatchQueue.main.async { [self, failures] in
                if !failures.isEmpty { deleteError = failures.joined(separator: "\n") }
                look()
            }
        }
    }

    public func cancel() { task?.flag.cancel() }
    public func quit() { host.quit() }

    public func prepare(imported: Bool = true) {
        let job = host.task(title: "正在收尾", background: false)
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
                if !DeviceBase.isCurrent(host.home, installed: names) {
                    let start = ProcessInfo.processInfo.systemUptime
                    try DeviceBase.build(host.home)
                    changed = true
                    let time = String(format: "%.1f", ProcessInfo.processInfo.systemUptime - start)
                    fputs("PJDIOS: gamebase in \(time) s\n", stderr)
                    host.logMemory("gamebase")
                    let library = try host.library()
                    if try !library.management().packs.isEmpty {
                        DispatchQueue.main.async { self.phase = GameText.updating }
                        try host.apply(library)
                        DispatchQueue.main.async { self.onApply?() }
                        host.logMemory("gameapply")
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
