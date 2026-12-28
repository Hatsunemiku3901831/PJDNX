#if os(macOS)
import Foundation
import PJDModKit

extension Session {
    public func relocate(_ request: Relocation, app: String, progress: Progress = Progress(totalUnitCount: 0),
                         ask: (Relocation.Question) -> Relocation.Answer) throws {
        try withExtendedLifetime(lockForRelocation()) { _ in
            guard !playing else { throw ModKitError(DeviceText.quitForMove) }
            try request.run(from: data, place: place, app: app, progress: progress, ask: ask, commit: setLocation)
        }
    }
}

private struct DataFiles {
    var items = [(path: String, bytes: Int?)]()
    var bytes = 0

    init(_ root: URL) throws {
        for name in ["Documents", "Library"] {
            let folder = root.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: folder.path) { try add(folder, name) }
        }
    }

    private mutating func add(_ file: URL, _ path: String) throws {
        if path == "Documents/temp" || path == "Library/Application Support/Mods/tmp" { return }
        let values = try file.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        if values.isDirectory! {
            items.append((path, nil))
            for child in try FileManager.default.contentsOfDirectory(at: file, includingPropertiesForKeys: nil) {
                try add(child, path + "/" + child.lastPathComponent)
            }
        } else {
            let size = values.fileSize!
            items.append((path, size))
            bytes += size
        }
    }

    func copy(from root: URL, to staging: URL, progress: Progress) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        progress.totalUnitCount = Int64(bytes)
        for (path, size) in items {
            if progress.isCancelled { return }
            let source = root.appendingPathComponent(path), target = staging.appendingPathComponent(path)
            if let size {
                let start = progress.completedUnitCount
                try copyFile(source, to: target, progress: progress)
                if progress.isCancelled { return }
                guard try target.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else {
                    throw ModKitError(target.path)
                }
                progress.completedUnitCount = start + Int64(size)
            } else {
                try fm.createDirectory(at: target, withIntermediateDirectories: false)
                if copyfile(source.path, target.path, nil, UInt32(COPYFILE_METADATA)) != 0 {
                    throw ModKitError(target.path + "\n" + String(cString: strerror(errno)))
                }
            }
        }
    }

    // Most of the game is a single image. A cross-volume copy must be cancellable inside that file.
    private func copyFile(_ file: URL, to target: URL, progress: Progress) throws {
        let state = copyfile_state_alloc()!
        defer { copyfile_state_free(state) }
        let callback: copyfile_callback_t = { what, stage, state, _, _, context in
            let (item, start) = context!.assumingMemoryBound(to: (Progress, Int64).self).pointee
            if what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS {
                var copied: Int64 = 0
                copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
                item.completedUnitCount = start + copied
            }
            return item.isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        var context = (progress, progress.completedUnitCount)
        try withUnsafePointer(to: &context) { pointer in
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), pointer)
            if copyfile(file.path, target.path, state, UInt32(COPYFILE_ALL | COPYFILE_CLONE)) != 0,
               !progress.isCancelled {
                throw ModKitError(target.path + "\n" + String(cString: strerror(errno)))
            }
        }
    }
}

public enum Relocation {
    case move(URL), home, use(URL), fresh

    public enum Question {
        case existing(there: Date?, here: Date?, missing: Bool, replace: Bool)
        case start(path: String, occupied: Bool, last: Date?)
        case remove(path: String, bytes: Int)
        case left(String), aside(String)
    }

    public enum Answer { case use, replace, fresh, remove, cancel }

    public static func bytes(at root: URL) throws -> Int { try DataFiles(root).bytes }

    private func target(_ name: String, home: URL) -> URL {
        switch self {
        case .home, .fresh: return home
        case .use(let folder): return folder
        case .move(let folder):
            return folder.lastPathComponent == name ? folder : folder.appendingPathComponent(name, isDirectory: true)
        }
    }
}

private struct SavedData {
    var present = false
    var last: Date?

    init(_ root: URL) throws {
        let home = DeviceHome(root), save = root.appendingPathComponent("Documents/save")
        for folder in [save, home.content, home.mods.appendingPathComponent("Packs")] {
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            var failure: Error?
            let entries = FileManager.default.enumerator(at: folder,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]) { _, error in
                failure = error
                return false
            }
            for case let file as URL in entries! {
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                if info.isRegularFile == true {
                    present = true
                    if folder != save { return }
                    last = max(last ?? .distantPast, info.contentModificationDate!)
                }
            }
            if let failure { throw failure }
            if present { return }
        }
    }
}

// The name does not tell who made a folder. One that is deleted whole may hold nothing but game data.
private func holdsOnlyData(_ root: URL) throws -> Bool {
    try FileManager.default.contentsOfDirectory(atPath: root.path)
        .allSatisfy { ["Documents", "Library", ".DS_Store"].contains($0) }
}

extension Relocation {
    func run(from old: URL, place: URL, app: String, progress: Progress, ask: (Question) -> Answer,
             commit: (URL) throws -> Void) throws {
        let fm = FileManager.default, home = place.appendingPathComponent("Data", isDirectory: true)
        // One folder reached through a link must not pass for two: the other path would be deleted as the old copy.
        let name = app + " 数据", old = old.real, destination = target(name, home: home).real
        let source = old.path, target = destination.path
        guard target != source else { throw ModKitError(DeviceText.sameData) }
        let parent = destination.deletingLastPathComponent()
        let exists = try validate(destination)
        let found = try SavedData(destination)
        if case .fresh = self {
            let answer = ask(.start(path: old.path, occupied: found.present, last: found.last))
            if answer == .cancel { return }
            if found.present && answer == .fresh {
                let date = Date.now.formatted(.iso8601.year().month().day())
                let saved = place.appendingPathComponent("Data " + date)
                try fm.moveItem(at: home, to: saved)
                _ = ask(.aside(saved.path))
            }
            return try commit(home)
        }

        let useOnly = if case .use = self { true } else { false }
        if found.present {
            let missing = !fm.isReadableFile(atPath: old.path)
            let here = try missing ? nil : SavedData(old).last
            switch ask(.existing(there: found.last, here: here, missing: missing, replace: !useOnly)) {
            case .use: return try commit(destination)
            case .replace: break
            default: return
            }
        } else if useOnly { throw ModKitError(DeviceText.noData) }

        // Replacing a parent or removing it afterwards would also delete the other copy.
        guard !target.hasPrefix(source + "/"), !source.hasPrefix(target + "/") else {
            throw ModKitError(DeviceText.nestedData)
        }
        // A shell is replaced without asking, so anywhere but in our own place it must really be empty.
        let known = try found.present || target == home.path || DataFiles(destination).bytes == 0
        guard try !exists || known && holdsOnlyData(destination) else {
            throw ModKitError(DeviceText.mixedData(destination.path))
        }
        guard fm.isWritableFile(atPath: parent.path) else { throw ModKitError(DeviceText.unwritableData) }
        let files = try DataFiles(old)
        let staging = parent.appendingPathComponent("." + destination.lastPathComponent + Self.unfinished)
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        let volume = try fm.attributesOfItem(atPath: old.path)[.systemNumber] as! NSNumber
        if try volume != fm.attributesOfItem(atPath: parent.path)[.systemNumber] as! NSNumber,
           try freeSpace(at: parent) < files.bytes {
            throw ModKitError(DeviceText.fullData)
        }
        try files.copy(from: old, to: staging, progress: progress)
        if progress.isCancelled { return try fm.removeItem(at: staging) }
        let backup = parent.appendingPathComponent("." + UUID().uuidString)
        if exists { try fm.moveItem(at: destination, to: backup) }
        try fm.moveItem(at: staging, to: destination)
        try commit(destination)
        if exists { try fm.removeItem(at: backup) }
        let volumeRoot = try old.resourceValues(forKeys: [.isVolumeKey]).isVolume == true
        if try !volumeRoot && (old.path == home.path || old.lastPathComponent == name) && holdsOnlyData(old) {
            if ask(.remove(path: old.path, bytes: files.bytes)) == .remove { try fm.removeItem(at: old) }
        } else {
            _ = ask(.left(old.path))
        }
    }
}

private extension URL {
    // Foundation resolves nothing when the last part does not exist yet.
    var real: URL {
        deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(lastPathComponent, isDirectory: true).resolvingSymlinksInPath()
    }
}

private extension Relocation {
    static let unfinished = ".pjd-copy"

    func validate(_ target: URL) throws -> Bool {
        let fm = FileManager.default
        let parent = target.deletingLastPathComponent()
        var directory: ObjCBool = false
        let exists = fm.fileExists(atPath: target.path, isDirectory: &directory)
        guard !exists || directory.boolValue else { throw ModKitError(DeviceText.occupiedData) }
        let folder = exists ? target : parent
        var volume = statfs()
        guard statfs(folder.path, &volume) == 0 else { throw ModKitError(DeviceText.unwritableData) }
        let apfs = withUnsafeBytes(of: volume.f_fstypename) {
            String(cString: $0.bindMemory(to: CChar.self).baseAddress!) == "apfs"
        }
        guard apfs, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw ModKitError(DeviceText.apfsData) }
        guard !target.path.contains(":") else { throw ModKitError(DeviceText.colonData) }
        // The next copy clears a folder left by an unfinished one, so the data must never live in it.
        guard !target.pathComponents.contains(where: { $0.hasSuffix(Self.unfinished) }) else {
            throw ModKitError(DeviceText.unfinishedData)
        }
        let home = DeviceHome(target)
        let layer = home.mods.appendingPathComponent("Layers/\(Int.max)")
        let path = overlayPath(Array(repeating: layer, count: 4), base: home.base, installed: [])
        guard path.utf8.count < 4096 else { throw ModKitError(DeviceText.longData) }
        if exists && !fm.isWritableFile(atPath: folder.path) { throw ModKitError(DeviceText.unwritableData) }
        return exists
    }
}

private extension DeviceText {
    static let nestedData = "两个数据文件夹不能放在彼此里面。"
    static let quitForMove = "先退出游戏"
    static let sameData = "已经在这里。"
    static let occupiedData = "这里有个同名文件，请换个位置。"
    static let apfsData = "请选择本机或外接盘上的 APFS 文件夹。"
    static let colonData = "路径里不能有冒号。"
    static let longData = "路径太长，请选一个离盘根目录近些的文件夹。"
    static let unwritableData = "这个位置写不进去。"
    static let fullData = "这块盘放不下。"
    static let noData = "这里没有游戏数据。"
    static let unfinishedData = "这是上次没拷完留下的文件夹，请换一个。"
    static func mixedData(_ path: String) -> String { "“\(path)”里还有别的东西，先挪走，或者换个位置。" }
}
#endif
