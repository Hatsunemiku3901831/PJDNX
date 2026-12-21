import Foundation

public struct DevicePending: Equatable {
    public let url: URL
    public let bytes: Int
    public let inbox: Bool
    public var name: String { url.lastPathComponent }
}

public struct DeviceInbox {
    public let mods: URL
    private let inbox: URL
    private let tmp: URL
    private let folder: URL
    private var samples = [URL:(snapshot: Snapshot, since: Date)]()

    public init(mods: URL, documents: URL) {
        self.mods = mods
        inbox = mods.appendingPathComponent("Inbox")
        tmp = mods.appendingPathComponent("tmp")
        folder = documents.appendingPathComponent("MOD 导入")
    }

    public func start() throws {
        let fm = FileManager.default
        for directory in [inbox, folder.appendingPathComponent("已导入"), folder.appendingPathComponent("未通过")] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        var root = mods, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        if exists(tmp) { try fm.removeItem(at: tmp) }
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
    }

    public func receive(_ source: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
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
        return try directories.map { dir in
            let date = try dir.resourceValues(forKeys: [.creationDateKey]).creationDate!
            let file = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])[0]
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize!
            return (date, DevicePending(url: file, bytes: size, inbox: true))
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    public mutating func scan(at now: Date) throws -> (items: [DevicePending], unsettled: Bool) {
        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
        var current = [URL:(snapshot: Snapshot, since: Date)](), items = [DevicePending]()
        for url in entries {
            let name = url.lastPathComponent
            if name.hasPrefix(".") || name == "已导入" || name == "未通过" { continue }
            let directory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory!
            if !directory && !["zip", "7z", "rar"].contains(url.pathExtension.lowercased()) { continue }
            let snapshot = try Snapshot(url, directory: directory)
            let previous = samples[url]
            let since = previous?.snapshot == snapshot ? previous!.since : now
            current[url] = (snapshot, since)
            if now.timeIntervalSince(since) >= 3 {
                items.append(DevicePending(url: url, bytes: snapshot.bytes, inbox: false))
            }
        }
        samples = current
        items.sort { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
        return (items, items.count < current.count)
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
