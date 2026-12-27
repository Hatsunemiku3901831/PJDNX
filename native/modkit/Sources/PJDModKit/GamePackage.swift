import CommonCrypto
import Foundation

protocol GameBytes {
    var size: Int { get }
    func read(_ at: Int, into out: UnsafeMutableRawBufferPointer) throws
}

extension GameBytes {
    func bytes(_ at: Int, _ count: Int) throws -> Data {
        try require(at >= 0 && count >= 0 && count <= 1 << 28 && at <= size - count, GameText.damaged)
        var out = Data(count: count)
        try out.withUnsafeMutableBytes { try read(at, into: $0) }
        return out
    }
}

struct GameSlice: GameBytes {
    let inner: GameBytes, start: Int, size: Int
    func read(_ at: Int, into out: UnsafeMutableRawBufferPointer) throws { try inner.read(start + at, into: out) }
}

extension UnsafeMutableRawBufferPointer {
    func slice(_ range: Range<Int>) -> Self { Self(rebasing: self[range]) }
}

extension Data {
    func long(_ offset: Int) throws -> Int { try word(offset) | word(offset + 4) << 32 }
}

// A single read can span package parts, counters or relocation records.
private func walk(_ at: Int, _ count: Int, _ starts: [Int],
                  _ body: (_ run: Int, _ from: Int, _ to: Int) throws -> Void) rethrows {
    var run = 0, high = starts.count, from = at
    while high - run > 1 {
        let middle = (run + high) / 2
        if starts[middle] <= at { run = middle } else { high = middle }
    }
    while from < at + count {
        let to = run + 1 < starts.count ? min(starts[run + 1], at + count) : at + count
        try body(run, from, to)
        (from, run) = (to, run + 1)
    }
}

final class GamePackage: GameBytes {
    let url: URL, size: Int
    private let parts: [URL], files: [FileHandle], starts: [Int]

    init(_ url: URL, parts: [URL]) throws {
        guard let files = try? parts.map(FileHandle.init(forReadingFrom:)) else { throw ModKitError(GameText.gone) }
        var starts = [Int](), end = 0
        for file in files {
            starts.append(end)
            end += Int(try file.seekToEnd())
        }
        (self.url, self.parts, self.files, self.starts, size) = (url, parts, files, starts, end)
    }

    convenience init(_ url: URL) throws { try self.init(url, parts: [url]) }

    func read(_ at: Int, into out: UnsafeMutableRawBufferPointer) throws {
        try walk(at, out.count, starts) { i, from, to in
            let n = pread(files[i].fileDescriptor, out.baseAddress! + (from - at), to - from, off_t(from - starts[i]))
            try require(n == to - from, GameText.interrupted(url.lastPathComponent))
        }
    }

    func zero(_ range: Range<Int>) throws {
        try walk(range.lowerBound, range.count, starts) { i, from, to in
            let file = try FileHandle(forUpdating: parts[i])
            try file.seek(toOffset: UInt64(from - starts[i]))
            try file.write(contentsOf: Data(count: to - from))
        }
    }

    func punch(_ range: Range<Int>) throws {
        try walk(range.lowerBound, range.count, starts) { i, from, to in
            let first = (from - starts[i] + 4095) / 4096 * 4096, last = (to - starts[i]) / 4096 * 4096
            guard first < last else { return }
            let file = try FileHandle(forUpdating: parts[i])
            var hole = fpunchhole_t(fp_flags: 0, reserved: 0, fp_offset: off_t(first), fp_length: off_t(last - first))
            try require(fcntl(file.fileDescriptor, F_PUNCHHOLE, &hole) == 0,
                        "“\(url.lastPathComponent)”腾不出空间：\(String(cString: strerror(errno)))")
        }
    }
}

struct GameEntry: GameBytes {
    let name: String, package: GamePackage, start: Int, size: Int

    init(name: String, package: GamePackage, start: Int, size: Int) {
        (self.name, self.package, self.start, self.size) = (name.lowercased(), package, start, size)
    }

    func read(_ at: Int, into out: UnsafeMutableRawBufferPointer) throws { try package.read(start + at, into: out) }
}

// PFS0 and HFS0 use the same table layout apart from the length of a row.
private func partition(_ file: GameBytes, at: Int, hfs: Bool = false)
    throws -> [(name: String, start: Int, size: Int)]? {
    let head = try file.bytes(at, 16)
    guard try head.part(0, 4).elementsEqual((hfs ? "HFS0" : "PFS0").utf8) else { return nil }
    let stride = hfs ? 64 : 24, count = try head.word(4)
    let table = try file.bytes(at + 16, count * stride + head.word(8)), data = at + 16 + table.count
    guard let rows = try? (0..<count).map({
        try (table.text(count * stride + table.word($0 * stride + 16)),
             data + table.long($0 * stride), table.long($0 * stride + 8))
    }) else { throw ModKitError(GameText.damaged) }
    let end = rows.map { $0.1 + $0.2 }.max() ?? 0
    try require(end <= file.size, GameText.cut(end, file.size))
    return rows
}

func gameEntries(_ package: GamePackage) throws -> [GameEntry] {
    var start: Int?
    for base in [0, 0x1000] where package.size >= base + 0x200 {   // some dumps keep the card's key area in front
        let head = try package.bytes(base, 0x200)
        guard try head.part(0x100, 4).elementsEqual("HEAD".utf8) else { continue }
        guard let root = try partition(package, at: base + head.long(0x130), hfs: true) else {
            throw ModKitError(GameText.noPackage)
        }
        guard let secure = root.first(where: { $0.name == "secure" }) else {
            throw ModKitError(GameText.damaged)
        }
        start = secure.start
        break
    }
    guard let rows = try partition(package, at: start ?? 0, hfs: start != nil) else {
        throw ModKitError(GameText.noPackage)
    }
    return rows.map { GameEntry(name: $0.name, package: package, start: $0.start, size: $0.size) }
}

struct NCA {
    static let rom: UInt8 = 0, files: UInt8 = 1
    let entry: GameEntry, head: Data, isMeta: Bool
    private let sealed: Bool

    // An update also carries delta fragments. They need no section keys or tickets.
    init?(_ entry: GameEntry, _ keys: GameKeys) throws {
        let raw = try entry.bytes(0, 0xC00)
        if raw.allSatisfy({ $0 == 0 }) {
            // An import only releases an image's own content, so empty metadata was never copied.
            try require(!entry.name.hasSuffix(".cnmt.nca"), GameText.damaged)
            return nil
        }
        sealed = try !raw.part(0x200, 4).elementsEqual("NCA3".utf8)
        if sealed {
            head = Data(aesXTS(try keys.key("header_key"), [UInt8](raw)))
            guard try head.part(0x200, 4).elementsEqual("NCA3".utf8) else { throw keys.reject("header_key") }
        } else {
            head = raw
        }
        isMeta = try head.word(0x205) & 0xff == 1
        self.entry = entry
    }

    func section(_ kind: UInt8, _ keys: GameKeys, _ tickets: GameTickets) throws -> NCASection {
        for i in 0..<4 {
            let start = try head.word(0x240 + i * 16) * 0x200, end = try head.word(0x244 + i * 16) * 0x200
            let fs = try head.part(0x400 + i * 0x200, 0x200)
            guard end > start, try fs.word(2) & 0xff == kind else { continue }
            let encryption = try fs.word(4) & 0xff
            try require([1, 3, 4].contains(encryption) && fs.long(0x180) == 0 && fs.word(0x170) & 0xFFFF == 0,
                        GameText.altered)
            let key = sealed && encryption != 1 ? try contentKey(keys, tickets) : nil
            return try NCASection(file: entry, start: start, size: end - start, key: key, fs: fs,
                                  generations: [fs.word(0x140)])
        }
        throw ModKitError(GameText.altered)
    }

    // The generation moved from 0x206 to 0x220 after the first two generations.
    private func contentKey(_ keys: GameKeys, _ tickets: GameTickets) throws -> (name: String, value: [UInt8]) {
        let generation = try max(head.word(0x206) & 0xff, head.word(0x220) & 0xff)
        let number = String(format: "%02x", max(generation - 1, 0))
        let rights = try head.part(0x230, 16)
        if rights.allSatisfy({ $0 == 0 }) {
            let name = "key_area_key_application_" + number
            let area = try aesECB(kCCDecrypt, keys.key(name), [UInt8](head.part(0x300, 64)))
            return (name, Array(area[32..<48]))
        }
        let name = "titlekek_" + number
        return (name, aesECB(kCCDecrypt, try keys.key(name), try tickets.key(rights)))
    }
}

struct GameTickets {
    private var keys = [Data: (value: [UInt8], source: URL)](), bound = Set<Data>()

    init(_ entries: [GameEntry]) throws {
        for entry in entries where entry.name.hasSuffix(".tik") && entry.size >= 0x2C0 {
            let raw = try entry.bytes(0, 0x2C0), rights = try raw.part(0x2A0, 16)
            if try raw.word(0x281) & 0xff == 0 {
                keys[rights] = try ([UInt8](raw.part(0x180, 16)), entry.package.url)
            } else {
                bound.insert(rights)
            }
        }
    }

    func key(_ rights: Data) throws -> [UInt8] {
        guard let key = keys[rights] else {
            throw ModKitError(bound.contains(rights) ? GameText.boundTicket : GameText.noTicket)
        }
        return key.value
    }

    func source(_ nca: NCA) throws -> URL? {
        try keys[nca.head.part(0x230, 16)]?.source
    }
}

// The runs in an update's RomFS each have their own counter.
struct NCASection: GameBytes {
    let file: GameBytes, start: Int, size: Int, key: (name: String, value: [UInt8])?, fs: Data
    var starts = [0], generations: [Int]

    func read(_ at: Int, into out: UnsafeMutableRawBufferPointer) throws {
        try file.read(start + at, into: out)
        guard let key else { return }
        let secure = try [UInt8](fs.part(0x144, 4).reversed())
        walk(at, out.count, starts) { i, from, to in
            let upper = secure + withUnsafeBytes(of: UInt32(generations[i]).bigEndian, Array.init)
            aesCTR(key.value, upper, at: start + from, out.slice((from - at)..<(to - at)))
        }
    }

    // The first bucket has number zero, so a different number signals a wrong key.
    fileprivate func rows(_ info: Int, _ stride: Int) throws -> [Data]? {
        let at = try fs.long(info), raw = try bytes(at, fs.long(info + 8))
        // These tables end the section. Still empty on disk, they were never copied, and no key is to blame.
        try require(!file.bytes(start + at, 16).allSatisfy { $0 == 0 }, GameText.damaged)
        guard try raw.word(0) == 0 else { return nil }
        return try (0..<raw.word(4)).flatMap { set in
            let base = (set + 1) * 0x4000
            return try (0..<raw.word(base + 4)).map { Data(try raw.part(base + 16 + $0 * stride, stride)) }
        }
    }

    // The sixth IVFC level holds the files.
    func rom(over base: NCASection?) throws -> GameBytes? {
        let patched = try fs.word(4) & 0xff == 4
        guard let whole: GameBytes = patched ? try PatchedSection(self, over: base!) : self else { return nil }
        return try GameSlice(inner: whole, start: fs.long(0x90), size: fs.long(0x98))
    }
}

// An update only carries the runs that changed. The others still come from the application.
private struct PatchedSection: GameBytes {
    let size: Int
    private let own: NCASection, base: NCASection, starts: [Int], moves: [(from: Int, own: Bool)]

    init?(_ patch: NCASection, over base: NCASection) throws {
        guard let rows = try patch.rows(0x100, 20), let runs = try patch.rows(0x120, 16) else { return nil }
        let tables = try patch.fs.long(0x100)
        var own = patch
        own.starts = try runs.map { try $0.long(0) } + [tables]
        own.generations = try runs.map { try $0.word(12) } + patch.generations
        starts = try rows.map { try $0.long(0) }
        moves = try rows.map { try ($0.long(8), $0.word(16) == 1) }
        size = try patch.bytes(tables + 8, 8).long(0)
        (self.own, self.base) = (own, base)
    }

    func read(_ at: Int, into out: UnsafeMutableRawBufferPointer) throws {
        try walk(at, out.count, starts) { i, from, to in
            try (moves[i].own ? own : base).read(moves[i].from + from - starts[i],
                                                 into: out.slice((from - at)..<(to - at)))
        }
    }
}

struct GameTitle {
    static let application: UInt8 = 0x80, update: UInt8 = 0x81, addOn: UInt8 = 0x82
    let type: UInt8, id: String, version: Int, package: GamePackage, contents: [(id: String, type: UInt8)]

    init(_ nca: NCA, _ keys: GameKeys, _ tickets: GameTickets) throws {
        let section = try nca.section(NCA.files, keys, tickets)
        let files = try GameSlice(inner: section, start: section.fs.long(0x40), size: section.fs.long(0x48))
        guard let rows = try partition(files, at: 0), let row = rows.first(where: { $0.name.hasSuffix(".cnmt") }) else {
            throw section.key.map { keys.reject($0.name) } ?? ModKitError(GameText.damaged)
        }
        let raw = try files.bytes(row.start, row.size), first = 32 + (try raw.word(14) & 0xFFFF)
        type = try UInt8(raw.word(12) & 0xff)
        id = String(format: "%016lX", try raw.long(0))
        version = try raw.word(8)
        contents = try (0..<(raw.word(16) & 0xFFFF)).map {
            let record = try raw.part(first + $0 * 56, 56)
            return try (record.part(32, 16).map { String(format: "%02x", $0) }.joined(), record.part(54, 1).first!)
        }
        package = nca.entry.package
    }

    var main: String? { contents.first { $0.type == (type == Self.addOn ? 2 : 1) }?.id }
}

final class GameNode {
    let name: [UInt8], size: Int, url: URL?, open: (() throws -> GameBytes)?
    var children = [GameNode]()

    init(_ name: [UInt8], size: Int = 0, url: URL? = nil, open: (() throws -> GameBytes)? = nil) {
        (self.name, self.size, self.url, self.open) = (name, size, url, open)
    }

    // The RomFS header length identifies a wrong key before we read either table.
    static func tree(rom: GameBytes) throws -> GameNode? {
        let head = try rom.bytes(0, 0x50)
        guard try head.long(0) == 0x50 else { return nil }
        let dirs = try rom.bytes(head.long(0x18), head.long(0x20))
        let files = try rom.bytes(head.long(0x38), head.long(0x40))
        // The root has no sibling, which is written as ones. An empty table was never copied and has no end.
        try require(dirs.contains { $0 != 0 }, GameText.damaged)
        let data = try head.long(0x48), none = 0xFFFF_FFFF
        func walk(_ dir: Int, _ name: [UInt8]) throws -> GameNode {
            let node = GameNode(name)
            var file = try files.isEmpty ? none : dirs.word(dir + 12), child = try dirs.word(dir + 8)
            while file != none {
                let part = try GameSlice(inner: rom, start: data + files.long(file + 8), size: files.long(file + 16))
                let name = try [UInt8](files.part(file + 32, files.word(file + 28)))
                node.children.append(GameNode(name, size: part.size) { part })
                file = try files.word(file + 4)
            }
            while child != none {
                node.children.append(try walk(child, [UInt8](dirs.part(child + 24, dirs.word(child + 20)))))
                child = try dirs.word(child + 4)
            }
            return node
        }
        return try walk(0, [])
    }

    static func tree(folder: URL, name: [UInt8] = []) throws -> GameNode {
        let node = GameNode(name, url: folder), keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
        for url in entries where !url.lastPathComponent.hasPrefix(".") {
            let values = try url.resourceValues(forKeys: keys), name = Array(url.lastPathComponent.utf8)
            node.children.append(try values.isDirectory! ? tree(folder: url, name: name)
                : GameNode(name, size: values.fileSize!, url: url) { try GamePackage(url) })
        }
        return node
    }
}
