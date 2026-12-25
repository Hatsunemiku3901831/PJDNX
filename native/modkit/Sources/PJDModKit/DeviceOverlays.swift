import Foundation

private let overlayROM = "romfs/rom_switch_dlc/dlc_patch/rom/"
// The game looks for this prefix, and no official file uses it. dlc19_ belongs to DLC 47025 and would hide its tables.
private let tablePrefix = "end_"

package func costumeLayer(_ folders: [URL], out: URL, base: String) throws -> String {
    try overlay(folders, out: out, base: base, costumes: true)
}

package func resourceLayer(_ folders: [URL], out: URL, base: String) throws -> String {
    try overlay(folders, out: out, base: base, costumes: false)
}

private func overlay(_ folders: [URL], out: URL, base: String, costumes: Bool) throws -> String {
    var parts = [JSON](), files = [(String, JSON)](), seen = Set<Data>()
    for folder in folders {
        let part = try JSON.read(folder.appendingPathComponent("part.json").path)
        if costumes { parts.append(part) }
        for (path, entry) in try part["files"].pairs {
            guard seen.insert(Data(path.utf8)).inserted else { continue }
            let target = out.appendingPathComponent(overlayROM + path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: folder.appendingPathComponent("files/" + path), to: target)
            files.append((overlayROM + path, entry))
        }
    }
    if costumes { files += try costumeTables(parts, out: out) }
    let doc: JSON = ["format": .string("pjdios-device-layer/1"), "base": .string(base), "files": .object(files)]
    let manifest = out.appendingPathComponent("layer.json").path
    try doc.save(manifest)
    return try digest(manifest)
}

private func costumeTables(_ parts: [JSON], out: URL) throws -> [(String, JSON)] {
    var files = [(String, JSON)]()
    func join(_ key: String) throws -> [JSON] {
        try parts.flatMap { try $0[key].items }
    }
    func write(_ path: String, _ data: Data) throws {
        let target = out.appendingPathComponent(path)
        try data.writeFile(target)
        files.append((path, try record(target.path)))
    }
    func archive(_ name: String, _ members: [(String, [Data])]) throws {
        let target = out.appendingPathComponent(overlayROM + name)
        try autoreleasepool { try writeArchive(members, to: target, compressed: true) }
        files.append((overlayROM + name, try record(target.path)))
    }
    func menu(_ key: String, group: String, name: String) throws {
        let rows = try join(key)
        if rows.isEmpty { return }
        // Imported outfits are owned already, so the shop may not ask a price for them.
        let table = try propertyTable([(group, "data_list.length",
                                        rows.map { try $0.merging(["shop_price": .string("0")]).fields })])
        try archive("\(tablePrefix)gm_\(name)_tbl.farc", [("gm_\(name)_id.bin", [table])])
        var owned = ["\(name).length": String(rows.count)]
        for (i, row) in rows.enumerated() { owned["\(name).\(i + 1)"] = try row["id"].text }
        try write(overlayROM + "\(tablePrefix)\(name)_info.txt", propertyData(owned))
    }
    func groups(_ entries: [(String, [JSON])]) throws -> Data {
        try propertyTable(entries.filter { !$0.1.isEmpty }.map { name, rows in
            (name, "length", try rows.map { try $0.fields })
        })
    }

    try menu("modules", group: "module", name: "module")
    try menu("customs", group: "cstm_item", name: "customize_item")
    let roles = try Set(parts.flatMap { part in
        try (part["cos"].pairs + part["items"].pairs).map { Data($0.0.utf8) }
    })
    if !roles.isEmpty {
        let members = try roles.sorted { $0.lexicographicallyPrecedes($1) }.map { key in
            let role = String(decoding: key, as: UTF8.self)
            let cos = try parts.flatMap { try $0["cos"].get(role)?.items ?? [] }
            let items = try parts.flatMap { try $0["items"].get(role)?.items ?? [] }
            return ("\(role)_tbl.txt", [try groups([("cos", cos), ("item", items)])])
        }
        try archive("\(tablePrefix)chritm_prop.farc", members)
    }
    let sets = try join("sets").map { row in
        let s = try row.items
        return try ObjectSet(id: s[0].integer, name: s[1].text, object: s[2].text,
                             texture: s[3].text, archive: s[4].text)
    }
    if !sets.isEmpty {
        let meshes = try join("meshes").map { row in
            let m = try row.items
            return try ObjectMesh(id: m[0].integer, set: m[1].integer, name: m[2].text)
        }
        try write(overlayROM + "objset/\(tablePrefix)obj_db.bin", ObjectDB(sets, meshes).serialized())
    }
    let textures = try join("textures").map { row in
        let t = try row.items
        return try TextureRow(id: t[0].integer, name: t[1].text)
    }
    if !textures.isEmpty { try write(overlayROM + "objset/\(tablePrefix)tex_db.bin", textureDB(textures)) }
    let osage = try join("osage")
    if !osage.isEmpty {
        let table = try groups([("cat", join("categories")), ("obj", osage)])
        try write(overlayROM + "skin_param/\(tablePrefix)osage_setting.txt", table)
    }
    let previews = try join("previews")
    if !previews.isEmpty { try write(overlayROM + "2d/\(tablePrefix)spr_db.bin", previewDB(previews)) }
    var names = ""
    for row in try join("names") {
        let fields = try row.items
        names += try "\(fields[0].integer)\t\(fields[1].integer)\t\(fields[2].text)\n"
    }
    try write("tables/names.tsv", Data(names.utf8))
    return files
}

private func previewDB(_ previews: [JSON]) throws -> Data {
    var groups = [SpriteGroup](), rows = [SpriteRow]()
    for (k, preview) in previews.enumerated() {
        let file = try preview["file"].text, name = file.uppercased()
        groups.append(SpriteGroup(0x10000 + k, name, file + ".bin", k))
        for (j, texture) in try preview["textures"].strings.enumerated() {
            let label = "SPRTEX_\(name.dropFirst(4))_\(texture)"
            rows.append(SpriteRow(0x20000 + rows.count, label, textureFlag | k << 15 | j))
        }
        for (j, sprite) in try preview["sprites"].strings.enumerated() {
            rows.append(SpriteRow(0x20000 + rows.count, "\(name)_\(sprite)", k << 15 | j))
        }
    }
    return try SpriteDB(groups, rows).serialized()
}
