import Foundation

let coverTables = try! tables["cover"]
let textureFlag = try! coverTables["TEXTURE"].integer
let setCapacity = try! coverTables["SET_CAPACITY"].integer
let wideCapacity = try! coverTables["WIDE_CAPACITY"].integer
let jpSets = try! coverTables["JP_SETS"].integer
let edenSets = try! coverTables["EDAN_SETS"].integer
let jpShape = try! coverTables["JP_ATLAS"].items.map { try $0.integer }
let edenShape = try! coverTables["EDAN_ATLAS"].items.map { try $0.integer }
let tilesPerPage = try! coverTables["TILES_PER_PAGE"].integer

package func wideSprites(_ count: Int, fromJP: Bool = false) -> Bool {
    (fromJP ? jpSets : edenSets) + count > setCapacity
}

func require(_ ok: Bool, _ message: @autoclosure () -> String) throws {
    if !ok { throw ModKitError(message()) }
}

extension Data {
    package func word(_ offset: Int) throws -> Int {
        guard offset >= 0, offset + 4 <= count else { throw ModKitError("out-of-bounds integer") }
        return withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian) }
    }

    func words(_ offset: Int, _ n: Int) throws -> [Int] {
        try (0..<n).map { try word(offset + $0 * 4) }
    }

    package static func words(_ values: [Int]) -> Data {
        values.map { UInt32($0).littleEndian }.withUnsafeBytes { Data($0) }
    }

    mutating func put(_ offset: Int, _ values: [Int]) {
        replaceSubrange(offset..<(offset + 4 * values.count), with: Data.words(values))
    }

    mutating func align4() {
        while count % 4 != 0 { append(0) }
    }

    package func ascii(_ offset: Int, sprite: Bool = false) throws -> String {
        guard offset >= 0, offset < count else {
            throw ModKitError(sprite ? "invalid string offset" : "string offset outside DB")
        }
        let start = startIndex + offset
        guard let end = self[start...].firstIndex(of: 0) else {
            throw ModKitError(sprite ? "unterminated name" : "unterminated string")
        }
        guard let name = String(data: self[start..<end], encoding: .ascii) else {
            throw ModKitError("non-ASCII string at \(offset)")
        }
        return name
    }
}

package struct SpriteGroup: Equatable {
    package let id: Int, name: String, file: String, index: Int
    package init(_ id: Int, _ name: String, _ file: String, _ index: Int) {
        self.id = id
        self.name = name
        self.file = file
        self.index = index
    }
}

package struct SpriteRow: Equatable {
    package let id: Int, name: String, info: Int
    package init(_ id: Int, _ name: String, _ info: Int) {
        self.id = id
        self.name = name
        self.info = info
    }
}

package func wideRows(_ rows: [SpriteRow]) throws -> [SpriteRow] {
    try rows.map { row in
        let local = row.info & 0xffff
        try require(local < 0x8000, "\(row.name) 的组内序号 \(local) 超出扩展格式容量")
        let group = (row.info >> 16) & 0xfff
        return SpriteRow(row.id, row.name, (row.info & textureFlag) | group << 15 | local)
    }
}

package struct SpriteDB: Equatable {
    package var groups: [SpriteGroup]
    package var rows: [SpriteRow]

    package init(_ groups: [SpriteGroup], _ rows: [SpriteRow]) {
        self.groups = groups
        self.rows = rows
    }

    package init(_ bytes: Data, wide: Bool = false) throws {
        try require(bytes.count >= 16, "short sprite DB")
        let ns = try bytes.word(0), so = try bytes.word(4), n = try bytes.word(8), io = try bytes.word(12)
        let capacity = wide ? wideCapacity : setCapacity
        try require((1...capacity).contains(ns) && n <= 1000000 && so + ns * 16 <= bytes.count &&
                    io + n * 12 <= bytes.count, "invalid DB tables")
        groups = try (0..<ns).map { i in
            let offset = so + 16 * i
            try require(bytes.word(offset + 12) == i, "unsupported set index")
            return try SpriteGroup(bytes.word(offset), bytes.ascii(bytes.word(offset+4)), bytes.ascii(bytes.word(offset+8)), i)
        }
        rows = try (0..<n).map { i in
            let offset = io + 12 * i
            let info = try bytes.word(offset + 8), index = (info >> (wide ? 15 : 16)) & (capacity - 1)
            try require(index < ns && info & 0xe0000000 == 0, "invalid sprite set reference")
            return try SpriteRow(bytes.word(offset), bytes.ascii(bytes.word(offset+4)), info)
        }
        try require(Set(groups.map(\.id)).count == ns, "duplicate set ID")
        try require(Set(groups.map(\.name)).count == ns, "duplicate set name")
        try require(Set(rows.map(\.id)).count == n, "duplicate sprite ID")
        try require(Set(rows.map(\.name)).count == n, "duplicate sprite name")
    }

    func wideSerialized() throws -> Data { try SpriteDB(groups, wideRows(rows)).serialized() }

    package func serialized() throws -> Data {
        let io = 16 + groups.count * 16
        var bytes = Data(count: io + rows.count * 12), pool = [String: Int]()
        func intern(_ s: String) throws -> Int {
            if let offset = pool[s] { return offset }
            guard let name = s.data(using: .ascii) else { throw ModKitError("non-ASCII sprite name") }
            let offset = bytes.count
            pool[s] = offset
            bytes.append(name)
            bytes.append(0)
            return offset
        }
        bytes.put(0, [groups.count, 16, rows.count, io])
        for (i, group) in groups.enumerated() {
            let name = try intern(group.name), file = try intern(group.file)
            bytes.put(16 + 16 * i, [group.id, name, file, group.index])
        }
        for (i, row) in rows.enumerated() {
            let name = try intern(row.name)
            bytes.put(io + 12 * i, [row.id, name, row.info])
        }
        return bytes
    }
}
