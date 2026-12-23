import CryptoKit
import Foundation

package func inspectFormat(_ file: URL) throws -> JSON {
    try autoreleasepool {
        let bytes = try Data(contentsOf: file, options: .alwaysMapped)
        if file.lastPathComponent.hasSuffix("obj_db.bin") {
            let db = try ObjectDB(bytes)
            let sets = db.sets.map { row -> JSON in
                .array([.int(row.id), .string(row.name), .string(row.object),
                        .string(row.texture), .string(row.archive)])
            }
            let meshes = db.meshes.map { JSON.array([.int($0.id), .int($0.set), .string($0.name)]) }
            return ["kind": .string("obj_db"), "sets": .array(sets), "meshes": .array(meshes),
                    "again": again([db.serialized()])]
        }
        if file.lastPathComponent.hasSuffix("tex_db.bin") {
            let rows = try textureRows(bytes)
            return ["kind": .string("tex_db"), "rows": .array(rows.map { .array([.int($0.id), .string($0.name)]) }),
                    "again": again([textureDB(rows)])]
        }
        let archive = try DeviceArchive(bytes)
        let members = try archive.names.enumerated().map { i, name in
            try autoreleasepool { try inspectMember(name, archive.data(i)) }
        }
        return ["kind": .string(archive.kind), "members": .array(members)]
    }
}

private func inspectMember(_ name: String, _ raw: Data) throws -> JSON {
    var row: [(String, JSON)] = [("name", .string(name)), ("bytes", .int(raw.count)), ("sha256", .string(sha256(raw)))]
    if name.hasSuffix("_obj.bin") {
        let model = try DeviceModel(raw)
        let objects = model.meshes.map { JSON.array([.string($0.name), .int($0.id)]) }
        row.append(("model", ["objects": .array(objects), "ids": .array(model.textures.map(JSON.int)),
                              "spots": .int(model.spots.count)]))
    } else if name.hasSuffix("_tex.bin") {
        let textures = try DeviceTextures(raw)
        let items = textures.items.map { item -> JSON in
            let sizes = item.mips.map { JSON.array([.int($0.width), .int($0.height), .int($0.pixels.count)]) }
            return .array([.int(item.levels), .int(item.faces), .array(sizes)])
        }
        row.append(("textures", ["items": .array(items), "again": again(textures.parts)]))
    } else if name.hasPrefix("spr_") {
        let sprites = try DeviceSprites(raw)
        row.append(("sprites", ["textures": .strings(sprites.textures), "names": .strings(sprites.names),
                                "again": again(sprites.parts)]))
    }
    return .object(row)
}

private func again(_ parts: [Data]) -> JSON {
    var hash = SHA256()
    for part in parts { hash.update(data: part) }
    return .string(hash.finalize().map { String(format: "%02x", $0) }.joined())
}
