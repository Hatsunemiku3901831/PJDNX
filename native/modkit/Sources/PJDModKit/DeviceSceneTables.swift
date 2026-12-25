import Foundation

private struct ScenePool {
    private var offsets = [Data: Int]()

    mutating func put(_ name: String, in bytes: inout Data) -> Int {
        let key = Data(name.utf8)
        if let offset = offsets[key] { return offset }
        let offset = bytes.count
        offsets[key] = offset
        bytes.append(key)
        bytes.append(0)
        return offset
    }
}

private extension Data {
    mutating func align(_ size: Int = 16) {
        append(Data(count: (size - count % size) % size))
    }
}

struct StageRow: Equatable {
    var name: String, auth: String, collision: String?
    var raw: [Int32]
    var effects: Data, reflect: Data, refract: Data
    var uids: [Int]
}

func stageRows(_ bytes: Data) throws -> [StageRow] {
    let header = try bytes.words(0, 5)
    let rows = try bytes.part(header[1], header[0] * 112)
    return try (0..<header[0]).map { i in
        let raw = try rows.words(i * 112, 28)
        let count = try bytes.word(header[3] + i * 4)
        let start = try bytes.word(header[4] + i * 8 + 4)
        let ids = try bytes.part(start, count * 4).words(0, count)
        return try StageRow(
            name: bytes.text(raw[0]), auth: bytes.text(raw[1]), collision: raw[16] == 0 ? nil : bytes.text(raw[16]),
            raw: raw.map { Int32(bitPattern: UInt32($0)) }, effects: bytes.part(header[2] + i * 96, 96),
            reflect: raw[19] == 0 ? Data() : bytes.part(raw[19], 12),
            refract: raw[20] == 0 ? Data() : bytes.part(raw[20], 8),
            uids: ids.prefix { $0 != 0xffffffff }.map { Int(Int32(bitPattern: UInt32($0))) }
        )
    }
}

func stageTable(_ stages: [StageRow]) -> Data {
    var bytes = Data(count: 32 + 112 * stages.count)
    var spots = [(Int, Int)]()
    for stage in stages {
        let reflect = stage.reflect.isEmpty ? 0 : bytes.count
        bytes.append(stage.reflect)
        let refract = stage.refract.isEmpty ? 0 : bytes.count
        bytes.append(stage.refract)
        spots.append((reflect, refract))
    }
    bytes.align()
    let effects = bytes.count
    for stage in stages { bytes.append(stage.effects) }
    bytes.align()
    let counts = bytes.count
    bytes.append(Data.words(stages.map { $0.uids.count + 1 }))
    bytes.align()
    let lists = bytes.count
    bytes.append(Data(count: 8 * stages.count))
    bytes.align()
    for (i, stage) in stages.enumerated() {
        bytes.put(lists + i * 8, [i, bytes.count])
        bytes.append(Data.words(stage.uids.map { Int(UInt32(truncatingIfNeeded: $0)) } + [0xffffffff]))
    }
    var pool = ScenePool()
    for (i, stage) in stages.enumerated() {
        var raw = stage.raw.map { Int(UInt32(bitPattern: $0)) }
        raw[0] = pool.put(stage.name, in: &bytes)
        raw[1] = pool.put(stage.auth, in: &bytes)
        raw[16] = stage.collision.map { pool.put($0, in: &bytes) } ?? 0
        (raw[19], raw[20]) = spots[i]
        bytes.put(32 + 112 * i, raw)
    }
    bytes.put(0, [stages.count, 32, effects, counts, lists])
    bytes.align()
    return bytes
}

struct MotionRow: Equatable {
    let id: Int, name: String
}

struct MotionGroup: Equatable {
    let id: Int, name: String, motions: [MotionRow]
}

struct MotionDB: Equatable {
    let groups: [MotionGroup], bones: [String]
}

extension MotionDB {
    init(_ bytes: Data) throws {
        let header = try bytes.words(0, 6)
        let table = try bytes.part(header[1], 16 * header[3])
        let numbers = try bytes.words(header[2], header[3])
        groups = try numbers.enumerated().map { i, id in
            let row = try table.words(i * 16, 4)
            let names = try bytes.part(row[1], row[2] * 4)
            let ids = try bytes.part(row[3], row[2] * 4)
            let motions = try (0..<row[2]).map { j in
                try MotionRow(id: ids.word(j * 4), name: bytes.text(names.word(j * 4)))
            }
            return try MotionGroup(id: id, name: bytes.text(row[0]), motions: motions)
        }
        let names = try bytes.part(header[4], header[5] * 4)
        bones = try names.words(0, header[5]).map { try bytes.text($0) }
    }

    func serialized() -> Data {
        var bytes = Data(count: 64 + 16 * groups.count)
        var spots = [(names: Int, ids: Int)]()
        for group in groups {
            let start = bytes.count
            bytes.append(Data(count: group.motions.count * 4))
            spots.append((start, bytes.count))
            bytes.append(Data.words(group.motions.map(\.id)))
        }
        bytes.align()
        let numbers = bytes.count
        bytes.append(Data.words(groups.map(\.id)))
        bytes.align()
        let names = bytes.count
        bytes.append(Data(count: 4 * bones.count))
        var pool = ScenePool()
        for (i, group) in groups.enumerated() {
            let offset = pool.put(group.name, in: &bytes)
            let strings = group.motions.map { pool.put($0.name, in: &bytes) }
            bytes.put(spots[i].names, strings)
            bytes.put(64 + i * 16, [offset, spots[i].names, group.motions.count, spots[i].ids])
        }
        let strings = bones.map { pool.put($0, in: &bytes) }
        bytes.put(names, strings)
        bytes.put(0, [1, 64, numbers, groups.count, names, bones.count])
        bytes.align()
        return bytes
    }
}

func sceneUIDs(_ bytes: Data) throws -> [String: (id: Int, category: String, size: Int)] {
    let rows = try propertyGroup(looseProperties(bytes), "uid")
    var result = [String: (Int, String, Int)]()
    for (i, row) in rows.sorted(by: { $0.key < $1.key }) {
        guard let value = row["value"], value.hasPrefix("A "), let category = row["category"] else { continue }
        guard let id = Int(row["org_uid"] ?? String(i)), let size = Int(row["size"] ?? "0") else {
            throw ModKitError("auth_3d_db.bin: uid.\(i)")
        }
        result[String(value.dropFirst(2))] = (id, category, size)
    }
    return result
}

func sceneUIDTable(categories: [String], rows: [(name: String, id: Int, category: String, size: Int)]) -> Data {
    var fields = ["category.length": String(categories.count), "uid.length": String(rows.count),
                  "uid.max": String(rows.map(\.id).max()! + 1)]
    for (i, category) in categories.enumerated() {
        fields["category.\(i).value"] = category
    }
    for (i, row) in rows.enumerated() {
        fields["uid.\(i).category"] = row.category
        fields["uid.\(i).org_uid"] = String(row.id)
        fields["uid.\(i).size"] = String(row.size)
        fields["uid.\(i).value"] = "A " + row.name
    }
    return Data("#A3DA__________\n# date time was eliminated.\n".utf8) + propertyData(fields)
}

struct AetGroup: Equatable {
    let id: Int, name: String, file: String, index: Int, sprites: Int
}

struct AetScene: Equatable {
    let id: Int, name: String, info: Int
}

struct AetDB: Equatable {
    let groups: [AetGroup], scenes: [AetScene]
}

extension AetDB {
    init(_ bytes: Data) throws {
        let header = try bytes.words(0, 4)
        let sets = try bytes.part(header[1], header[0] * 20)
        let entries = try bytes.part(header[3], header[2] * 12)
        groups = try (0..<header[0]).map { i in
            let row = try sets.words(i * 20, 5)
            return try AetGroup(id: row[0], name: bytes.text(row[1]), file: bytes.text(row[2]),
                                index: row[3], sprites: row[4])
        }
        scenes = try (0..<header[2]).map { i in
            let row = try entries.words(i * 12, 3)
            return try AetScene(id: row[0], name: bytes.text(row[1]), info: row[2])
        }
    }

    func serialized() -> Data {
        var bytes = Data(count: 32 + 20 * groups.count)
        bytes.align()
        let start = bytes.count
        bytes.append(Data(count: 12 * scenes.count))
        var pool = ScenePool()
        for (i, group) in groups.enumerated() {
            let name = pool.put(group.name, in: &bytes), file = pool.put(group.file, in: &bytes)
            bytes.put(32 + i * 20, [group.id, name, file, group.index, group.sprites])
        }
        for (i, scene) in scenes.enumerated() {
            let name = pool.put(scene.name, in: &bytes)
            bytes.put(start + i * 12, [scene.id, name, scene.info])
        }
        bytes.put(0, [groups.count, 32, scenes.count, start])
        bytes.align()
        return bytes
    }
}

func aetSpots(_ bytes: Data) throws -> [Int] {
    let first = try bytes.word(0)
    var spots = [Int]()
    for offset in stride(from: 0, to: first, by: 4) {
        let scene = try bytes.word(offset)
        if scene == 0 { break }
        let videos = try bytes.words(scene + 40, 2)
        for i in 0..<videos[0] {
            let images = try bytes.words(videos[1] + i * 20 + 12, 2)
            if images[1] != 0 {
                for j in 0..<images[0] { spots.append(images[1] + j * 8 + 4) }
            }
        }
    }
    return spots
}

func spriteTable(_ bytes: Data) throws -> SpriteDB {
    let header = try bytes.words(0, 4)
    let sets = try bytes.part(header[1], header[0] * 16)
    let entries = try bytes.part(header[3], header[2] * 12)
    let groups = try (0..<header[0]).map { i in
        let row = try sets.words(i * 16, 4)
        return try SpriteGroup(row[0], bytes.text(row[1]), bytes.text(row[2]), row[3])
    }
    let rows = try (0..<header[2]).map { i in
        let row = try entries.words(i * 12, 3)
        return try SpriteRow(row[0], bytes.text(row[1]), row[2])
    }
    return SpriteDB(groups, rows)
}

func cutMotion(_ bytes: Data, index: Int) throws -> Data {
    let offsets = try bytes.words(16 * index, 4)
    let start = offsets[0]
    var end = bytes.count, offset = 0
    while true {
        let row = try bytes.words(offset, 4)
        if row.allSatisfy({ $0 == 0 }) { break }
        if row[0] > start { end = min(end, row[0]) }
        offset += 16
    }
    let body = try bytes.part(start, end - start)
    return Data.words(offsets.map { $0 - start + 32 }) + Data(count: 16) + body
}

func cutHead(_ bytes: Data, motion: Int, group: Int, number: Int) throws -> Data {
    let header = try bytes.words(0, 3)
    var head = MotionHead(bytes: bytes)
    let span = try head.motionSpan(motion)
    var body = Data()
    if let (start, end) = span {
        try head.stopLoop(start)
        let original = try head.bytes.part(32 + start, end - start)
        body = Data(original)
        for offset in try head.motionFields(start) {
            let value = try original.word(offset - start)
            body.put(offset - start, [value - start + 32])
        }
        body.align()
    }
    var data = Data.words([group, number, number, 32 + body.count]) + Data(count: 16) + body
    data.append(Data.words([span == nil ? 0 : 32]))
    data.align(32)
    let tail = header[0] == 2 ? try bytes.part(header[2], bytes.count - header[2]) : Data()
    return Data.words([header[0], 32, tail.isEmpty ? 0 : 32 + data.count, 0, 0, 0, 0, 0]) + data + tail
}

private struct MotionHead {
    var bytes: Data

    // Offsets in the first section are relative to the end of the 32-byte header.
    func words(_ offset: Int, _ count: Int = 1) throws -> [Int] {
        try bytes.words(32 + offset, count)
    }

    func motionSpan(_ motion: Int) throws -> (Int, Int)? {
        let info = try words(0, 4)
        // A pack may register more motions than the head covers. The game falls back to defaults.
        if motion < info[1] || motion > info[2] { return nil }
        let count = info[2] - info[1] + 1
        let table = try bytes.part(32 + info[3], count * 4)
        let start = try table.word((motion - info[1]) * 4)
        if start == 0 || start == 0xffffffff { return nil }
        var end = info[3]
        for pointer in try table.words(0, count) where pointer > start && pointer < 0xffffffff {
            end = min(end, pointer)
        }
        return (start, end)
    }

    func motionFields(_ start: Int) throws -> [Int] {
        var fields = [Int]()
        for (spot, size, slot) in [(0x14, 8, 4), (0x18, 12, 8)] {
            var entry = try words(start + spot)[0]
            if entry == 0 { continue }
            fields.append(start + spot)
            while try words(entry)[0] < 0x80000000 {
                if try words(entry + slot)[0] != 0 { fields.append(entry + slot) }
                entry += size
            }
        }
        return fields
    }

    mutating func stopLoop(_ start: Int) throws {
        var entry = try words(start + 0x18)[0]
        while entry != 0 {
            let kind = try words(entry)[0]
            if kind >= 0x80000000 { return }
            if kind == 0x40, try words(entry + 4)[0] == 0 { break }
            entry += 12
        }
        if entry == 0 { return }
        entry = try words(start + 0x14)[0]
        while entry != 0 {
            let kind = try words(entry)[0]
            if kind >= 0x80000000 { break }
            if kind == 0 {
                let spot = try words(entry + 4)[0]
                if spot != 0 {
                    let range = try bytes.part(32 + spot, 2).indices
                    bytes.replaceSubrange(range, with: [0, 0])
                }
            }
            entry += 8
        }
    }
}
