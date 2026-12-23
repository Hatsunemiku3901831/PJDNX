import Foundation

func looseProperties(_ blob: Data) throws -> SongFields {
    guard let text = String(data: blob.withoutBOM, encoding: .utf8) else {
        throw ModKitError("invalid UTF-8 properties")
    }
    var result = SongFields()
    let spaces = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{1c}\u{1d}\u{1e}\u{1f}"))
    for input in text.components(separatedBy: .newlines.union(CharacterSet(charactersIn: "\u{1c}\u{1d}\u{1e}"))) {
        let line = input.trimmingCharacters(in: spaces)
        if line.isEmpty || line.hasPrefix("#") { continue }
        let fields = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        if fields.count == 2 {
            result[fields[0].trimmingCharacters(in: spaces)] = fields[1].trimmingCharacters(in: spaces)
        }
    }
    return result
}

func propertyGroup(_ fields: SongFields, _ name: String) -> [Int: SongFields] {
    var result = [Int: SongFields]()
    for (key, value) in fields {
        let parts = key.utf8.split(separator: 46, maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].elementsEqual(name.utf8), let index = Data(parts[1]).decimal else {
            continue
        }
        result[index, default: [:]][String(decoding: parts[2], as: UTF8.self)] = value
    }
    return result
}

func propertyData(_ fields: SongFields) -> Data {
    var result = Data()
    for (key, value) in fields.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }) {
        result.append(contentsOf: "\(key)=\(value)\n".utf8)
    }
    return result
}

func propertyTable(_ groups: [(name: String, count: String, rows: [SongFields])]) -> Data {
    var fields = SongFields()
    for (name, count, rows) in groups {
        fields["\(name).\(count)"] = String(rows.count)
        for (i, row) in rows.enumerated() {
            for (key, value) in row {
                fields["\(name).\(i).\(key)"] = value
            }
        }
    }
    return propertyData(fields)
}

struct ObjectSet: Equatable {
    let id: Int, name: String, object: String, texture: String, archive: String
}

struct ObjectMesh: Equatable {
    let id: Int, set: Int, name: String
}

struct ObjectDB: Equatable {
    let sets: [ObjectSet], meshes: [ObjectMesh]

    init(_ sets: [ObjectSet], _ meshes: [ObjectMesh]) {
        self.sets = sets
        self.meshes = meshes
    }

    init(_ bytes: Data) throws {
        let header = try bytes.words(0, 5)
        let groups = try bytes.part(header[2], header[0] * 36)
        let objects = try bytes.part(header[4], header[3] * 8)
        sets = try (0..<header[0]).map { i in
            let row = try groups.words(i * 36, 5)
            return try ObjectSet(id: row[1], name: bytes.text(row[0]), object: bytes.text(row[2]),
                                 texture: bytes.text(row[3]), archive: bytes.text(row[4]))
        }
        meshes = try (0..<header[3]).map { i in
            let row = try objects.words(i * 8, 2)
            return try ObjectMesh(id: row[0] & 0xffff, set: row[0] >> 16, name: bytes.text(row[1]))
        }
    }

    func serialized() -> Data {
        let offset = (32 + sets.count * 36 + 15) / 16 * 16
        var bytes = Data(count: offset + meshes.count * 8), pool = [Data: Int]()
        func intern(_ name: String) -> Int {
            let key = Data(name.utf8)
            if let index = pool[key] { return index }
            let index = bytes.count
            pool[key] = index
            bytes.append(key)
            bytes.append(0)
            return index
        }
        bytes.put(0, [sets.count, sets.map(\.id).max()!, 32, meshes.count, offset])
        for (i, set) in sets.enumerated() {
            let row = [intern(set.name), set.id, intern(set.object), intern(set.texture), intern(set.archive)]
            bytes.put(32 + i * 36, row)
        }
        for (i, mesh) in meshes.enumerated() {
            let name = intern(mesh.name)
            bytes.put(offset + i * 8, [mesh.id | mesh.set << 16, name])
        }
        while bytes.count % 16 != 0 { bytes.append(0) }
        return bytes
    }
}

struct TextureRow: Equatable {
    let id: Int, name: String
}

func textureRows(_ bytes: Data) throws -> [TextureRow] {
    let count = try bytes.word(0)
    let table = try bytes.part(bytes.word(4), count * 8)
    return try (0..<count).map { i in
        let row = try table.words(i * 8, 2)
        return try TextureRow(id: row[0], name: bytes.text(row[1]))
    }
}

func textureDB(_ rows: [TextureRow]) -> Data {
    var bytes = Data(count: 16 + rows.count * 8)
    bytes.put(0, [rows.count, 16])
    for (i, row) in rows.enumerated() {
        bytes.put(16 + i * 8, [row.id, bytes.count])
        bytes.append(contentsOf: row.name.utf8)
        bytes.append(0)
    }
    while bytes.count % 16 != 0 { bytes.append(0) }
    return bytes
}
