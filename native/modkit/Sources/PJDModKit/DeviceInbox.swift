import Foundation

public struct DevicePending: Equatable {
    public let url: URL
    public let bytes: Int
    public let inbox: Bool
    var pc: PCOrder?
    public var name: String { url.lastPathComponent }
}

public struct DeviceInbox {
    public let mods: URL
    private let home: DeviceHome
    private let inbox: URL
    private let tmp: URL
    private let folder: URL
    private var samples = [URL:(snapshot: Snapshot, since: Date)]()

    public init(_ home: DeviceHome) {
        self.home = home
        mods = home.mods
        inbox = mods.appendingPathComponent("Inbox")
        tmp = mods.appendingPathComponent("tmp")
        folder = home.inbox
    }

    public func start() throws {
        try home.prepare()
        let fm = FileManager.default
        for directory in [folder.appendingPathComponent("已导入"), folder.appendingPathComponent("未通过")] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        if exists(tmp) { try fm.removeItem(at: tmp) }
        for name in ["Packs", "ready", "Layers", "Inbox", "tmp"] {
            let directory = mods.appendingPathComponent(name)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try keepOutOfBackups(directory)
        }
        var root = mods, values = URLResourceValues()
        values.isExcludedFromBackup = false
        try root.setResourceValues(values)
        if exists(home.base) { try keepOutOfBackups(home.base) }
    }

    public func receive(_ source: URL, intake: DeviceIntake? = nil) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        if intake == nil, try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory!,
           let batch = try pcList(source, receiving: true) {
            for (pack, order) in batch.packs { try copy(pack, pc: order) }
        } else {
            try copy(source, pc: intake?.orders[source])
        }
    }

    private func copy(_ source: URL, pc: PCOrder?) throws {
        let fm = FileManager.default, id = UUID().uuidString
        let work = tmp.appendingPathComponent(id)
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        let target = work.appendingPathComponent(source.lastPathComponent)
        var coordination: NSError?, failure: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordination) { file in
            do {
                let volume = try fm.attributesOfItem(atPath: file.path)[.systemNumber] as! NSNumber
                if try volume == fm.attributesOfItem(atPath: work.path)[.systemNumber] as! NSNumber {
                    if clonefile(file.path, target.path, 0) != 0 {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                } else {
                    try fm.copyItem(at: file, to: target)
                }
                // Every start measures the inbox, so what cannot be measured must not get in.
                let directory = try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory!
                do { _ = try Snapshot(target, directory: directory) }
                catch is ModKitError { throw ModKitError(DeviceText.linked) }
                if let pc {
                    try JSONEncoder().encode(pc).write(to: work.appendingPathComponent(".pc.json"))
                }
                try fm.moveItem(at: work, to: inbox.appendingPathComponent(id))
            } catch {
                failure = error
            }
        }
        if let error = failure ?? coordination {
            try fm.removeItem(at: work)
            throw error
        }
    }

    public func list() throws -> [DevicePending] {
        let fm = FileManager.default
        let directories = try fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.creationDateKey])
            .filter { !$0.lastPathComponent.hasPrefix(".") }
        let items = try directories.compactMap { dir -> (Date, DevicePending)? in
            let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])
            guard let file = files.first(where: { !$0.lastPathComponent.hasPrefix(".") }) else { return nil }
            let date = try dir.resourceValues(forKeys: [.creationDateKey]).creationDate!
            let directory = try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory!
            let size = try Snapshot(file, directory: directory).bytes
            let record = dir.appendingPathComponent(".pc.json")
            let pc = try exists(record) ? JSONDecoder().decode(PCOrder.self, from: Data(contentsOf: record)) : nil
            return (date, DevicePending(url: file, bytes: size, inbox: true, pc: pc))
        }.sorted { $0.0 < $1.0 }.map(\.1)
        return ordered(items)
    }

    private func ordered(_ items: [DevicePending]) -> [DevicePending] {
        var result = items
        let groups = Dictionary(grouping: items.indices.filter { items[$0].pc != nil }) { items[$0].pc!.group }
        for indices in groups.values {
            let sorted = indices.map { items[$0] }.sorted { $0.pc!.rank < $1.pc!.rank }
            for (index, pack) in zip(indices, sorted) { result[index] = pack }
        }
        return result
    }

    public func entries() throws -> [URL] {
        try DeviceIntake.entries(in: folder).filter {
            $0.lastPathComponent != "已导入" && $0.lastPathComponent != "未通过"
        }
    }

    public mutating func scan(at now: Date) throws -> (items: [DevicePending], unsettled: Bool) {
        var current = [URL:(snapshot: Snapshot, since: Date)](), items = [DevicePending]()
        let intake = try DeviceIntake(entries())
        for url in intake.mods {
            let directory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory!
            let snapshot = try Snapshot(url, directory: directory)
            let previous = samples[url]
            let since = previous?.snapshot == snapshot ? previous!.since : now
            current[url] = (snapshot, since)
            if now.timeIntervalSince(since) >= 3 {
                var pc = intake.orders[url]
                pc?.group = url.deletingLastPathComponent().path
                items.append(DevicePending(url: url, bytes: snapshot.bytes, inbox: false, pc: pc))
            }
        }
        samples = current
        let ordinary = items.filter { $0.pc == nil }.sorted { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
        return (ordinary + items.filter { $0.pc != nil }, items.count < current.count)
    }

    package func forImport(_ pending: [DevicePending]) throws -> [DevicePending] {
        guard pending.contains(where: { !$0.inbox }) else { return pending }
        let intake = try DeviceIntake(entries())
        let items = pending.map { item in
            if item.inbox { return item }
            return DevicePending(url: item.url, bytes: item.bytes, inbox: false, pc: intake.orders[item.url])
        }
        return ordered(items)
    }

    public func finish(_ item: DevicePending, failure: String?) throws {
        let fm = FileManager.default
        if item.inbox {
            try fm.removeItem(at: item.url.deletingLastPathComponent())
            return
        }
        let destination = folder.appendingPathComponent(failure == nil ? "已导入" : "未通过")
        let directory = try item.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory!
        let stem = directory ? item.name : item.url.deletingPathExtension().lastPathComponent
        let suffix = directory ? "" : "." + item.url.pathExtension
        var name = item.name, number = 2
        while exists(destination.appendingPathComponent(name)) ||
              (failure != nil && exists(destination.appendingPathComponent(name + ".txt"))) {
            name = "\(stem) (\(number))\(suffix)"
            number += 1
        }
        try fm.moveItem(at: item.url, to: destination.appendingPathComponent(name))
        if let failure {
            try failure.write(to: destination.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
        }
    }
}

private struct Snapshot: Equatable {
    let bytes: Int, count: Int
    let latest: Date?

    init(_ url: URL, directory: Bool) throws {
        let files = directory ? try inventory(url.path).map { url.appendingPathComponent($0) } : [url]
        var size = 0, time: Date?
        for file in files {
            let values = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            size += values.fileSize!
            time = max(time ?? .distantPast, values.contentModificationDate!)
        }
        bytes = size
        count = files.count
        latest = time
    }
}
