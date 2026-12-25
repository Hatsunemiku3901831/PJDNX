import CryptoKit
import Foundation

public struct DeviceHome {
    public let content: URL, aoc: URL, inbox: URL, base: URL, mods: URL, keys: URL, records: URL

    public init(_ root: URL) {
        let documents = root.appendingPathComponent("Documents")
        let support = root.appendingPathComponent("Library/Application Support")
        content = documents.appendingPathComponent("游戏内容")
        aoc = content.appendingPathComponent("aoc")
        inbox = documents.appendingPathComponent("导入")
        base = support.appendingPathComponent("Base")
        mods = support.appendingPathComponent("Mods")
        keys = support.appendingPathComponent("Keys/prod.keys")
        records = support.appendingPathComponent("JP108-user1-records.sqlite3")
    }

    // Together the two visible folders can hold the game twice.
    public func prepare() throws {
        let fm = FileManager.default
        for folder in [aoc, inbox] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try [content, inbox].forEach(keepOutOfBackups)
    }
}

func keepOutOfBackups(_ url: URL) throws {
    var url = url, values = URLResourceValues()
    values.isExcludedFromBackup = true
    try url.setResourceValues(values)
}

public struct GameRecord {
    public let name: String, title: String, bytes: Int, label: String, songs: [String]
    let version: Int, sha256: String, index: String
}

func gameRecords(_ package: String) -> [GameRecord] {
    let tables = try! JSON.parse(Data(tablesJSON[package]!.utf8), name: "tables")
    return try! tables["images"].items.map {
        try GameRecord(name: $0["name"].text, title: $0["title"].text, bytes: $0["bytes"].integer,
                       label: $0["label"].text, songs: $0["songs"].strings, version: $0["version"].integer,
                       sha256: $0["sha256"].text, index: $0["index"].text)
    }
}

struct GameMemory: GameBytes {
    let data: Data
    var size: Int { data.count }
    func read(_ at: Int, into out: UnsafeMutableRawBufferPointer) throws {
        data.copyBytes(to: out, from: at..<(at + out.count))
    }
}

func gameStream(_ pieces: [() throws -> GameBytes], _ sink: (UnsafeRawBufferPointer) throws -> Void) throws -> String {
    let room = UnsafeMutableRawBufferPointer.allocate(byteCount: 4 << 20, alignment: 16384)
    defer { room.deallocate() }
    var hash = SHA256(), used = 0
    func flush() throws {
        let ready = UnsafeRawBufferPointer(rebasing: room[..<used])
        hash.update(bufferPointer: ready)
        try sink(ready)
        used = 0
    }
    for piece in pieces {
        let source = try piece()
        var at = 0
        while at < source.size {
            let count = min(source.size - at, room.count - used)
            try source.read(at, into: room.slice(used..<(used + count)))
            (at, used) = (at + count, used + count)
            if used == room.count { try flush() }
        }
    }
    try flush()
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

// The registered hashes require the same breadth-first layout as romfs_image.py.
struct GameImage {
    let size: Int
    private let files: [GameNode], head: Data, index: Data

    init(_ root: GameNode) {
        var nodes = [root], files = [GameNode](), index = Data(), names = Data(), at = 32, i = 0
        func put<T: FixedWidthInteger>(_ value: T, _ out: inout Data) {
            withUnsafeBytes(of: value.littleEndian) { out += $0 }
        }
        while i < nodes.count {
            let node = nodes[i], file = node.open != nil, name = i == 0 ? [] : node.name
            node.children.sort { $0.name.lexicographicallyPrecedes($1.name) }
            put(UInt64(file ? at : nodes.count), &index)
            put(UInt64(file ? node.size : node.children.count), &index)
            put(UInt32(names.count), &index)
            put(UInt16(name.count), &index)
            put(UInt16(file ? 1 : 0), &index)
            names += name
            if file { files.append(node); at += node.size }
            nodes += node.children
            i += 1
        }
        index += names
        var head = Data("DMROMFS1".utf8)
        for value in [at, index.count, nodes.count] { put(UInt64(value), &head) }
        (self.files, self.head, self.index, size) = (files, head, index, at + index.count)
    }

    func stream(_ sink: (UnsafeRawBufferPointer) throws -> Void) throws -> String {
        let head = GameMemory(data: head), index = GameMemory(data: index)
        return try gameStream([{ head }] + files.map { $0.open! } + [{ index }], sink)
    }
}

package final class GameVolume {
    package let paths: [String]
    private let file: FileHandle, ranges: [String: Range<Int>]

    init(_ url: URL) throws {
        let source = try GamePackage(url), head = try source.bytes(0, 32)
        let index = try source.bytes(head.long(8), head.long(16)), names = try head.long(24) * 24
        var ranges = [String: Range<Int>]()
        func walk(_ entry: Int, _ path: String) throws {
            let at = try index.long(entry * 24), size = try index.long(entry * 24 + 8)
            guard try index.word(entry * 24 + 20) >> 16 & 0xff == 0 else {
                ranges[path] = at..<(at + size)
                return
            }
            for child in at..<(at + size) {
                let length = try index.word(child * 24 + 20) & 0xFFFF
                let name = try String(decoding: index.part(names + index.word(child * 24 + 16), length), as: UTF8.self)
                try walk(child, path.isEmpty ? name : path + "/" + name)
            }
        }
        try walk(0, "")
        self.ranges = ranges
        paths = ranges.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        file = try FileHandle(forReadingFrom: url)
    }

    package func has(_ path: String) -> Bool { ranges[path] != nil }

    package func data(_ path: String) throws -> Data {
        guard let range = ranges[path] else { throw ModKitError("镜像里没有 \(path)") }
        let skip = range.lowerBound % Int(getpagesize()), length = range.count + skip
        let pages = mmap(nil, length, PROT_READ, MAP_PRIVATE, file.fileDescriptor, off_t(range.lowerBound - skip))!
        return Data(bytesNoCopy: pages + skip, count: range.count,
                    deallocator: .custom { _, _ in munmap(pages, length) })
    }
}

public struct GameContent {
    public let installed: [String], wrong: [(name: String, reason: String)]
    private let home: DeviceHome

    public init(_ home: DeviceHome) { self.init(home, gameRecords(gamePackage)) }

    init(_ home: DeviceHome, _ records: [GameRecord]) {
        self.home = home
        var installed = [String](), wrong = [(name: String, reason: String)]()
        for record in records {
            let url = Self.url(home, record.name)
            guard exists(url) else { continue }
            if Self.matches(url, record) {
                installed.append(record.name)
            } else {
                wrong.append((record.name, GameText.broken))
            }
        }
        // The runtime reports every numbered image in this folder to the game, registered or not.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.aoc.path)) ?? []
        for name in names.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) where name.hasSuffix(".img") {
            let number = String(name.dropLast(4))
            if !number.isEmpty && number.utf8.allSatisfy({ (48...57).contains($0) })
                && !records.contains(where: { $0.name == number }) {
                wrong.append((number, GameText.stray))
            }
        }
        (self.installed, self.wrong) = (installed, wrong)
    }

    static func url(_ home: DeviceHome, _ name: String) -> URL {
        (name == "romfs" ? home.content : home.aoc).appendingPathComponent(name + ".img")
    }

    // An image gets its name only after every byte has been checked.
    private static func matches(_ url: URL, _ record: GameRecord) -> Bool {
        guard let file = try? GamePackage(url), file.size == record.bytes, let head = try? file.bytes(0, 32),
              let index = try? file.bytes(head.long(8), head.long(16)) else { return false }
        var hash = SHA256()
        hash.update(data: head)
        hash.update(data: index)
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == record.index
    }

    package func volume(_ name: String) throws -> GameVolume { try GameVolume(Self.url(home, name)) }
}
