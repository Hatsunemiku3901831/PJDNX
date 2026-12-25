import Foundation

let deviceRoles: [(chara: String, table: String)] = [
    ("HAKU", "hakitm"), ("KAITO", "kaiitm"), ("LEN", "lenitm"), ("LUKA", "lukitm"), ("MEIKO", "meiitm"),
    ("MIKU", "mikitm"), ("NERU", "neritm"), ("RIN", "rinitm"), ("SAKINE", "sakitm"), ("TETO", "tetitm"),
]

private let chineseSprites = "rom_switch_cn/rom/2d/spr_db.bin"
private let searchOrder = ["rom_switch_dlc/", "rom_switch_cn/rom/", "rom_switch/rom/", "rom_ps4_dlc/rom/",
                           "rom_ps4_patch/rom/", "rom_ps4/rom/", "rom/"]

struct MountedGame {
    let volumes: [GameVolume]
    var rom: GameVolume { volumes[0] }
}

extension MountedGame {
    func deviceAssets() throws -> JSON {
        let (files, info) = try gameFiles()
        var modules = try menuIDs(rom.data(switchRoot + "gm_module_tbl.farc"), "gm_module_id.bin", "module")
        var customs = try menuIDs(rom.data(switchRoot + "gm_customize_item_tbl.farc"),
                                  "gm_customize_item_id.bin", "cstm_item")
        for file in info {
            for (key, value) in try looseProperties(file) {
                if key.hasPrefix("module."), Data(key.utf8.dropFirst(7)).decimal != nil {
                    modules.insert(try assetNumber(value, key))
                }
                if key.hasPrefix("customize_item."), Data(key.utf8.dropFirst(15)).decimal != nil {
                    customs.insert(try assetNumber(value, key))
                }
            }
        }
        let sprites = try SpriteDB(rom.data(chineseSprites))
        for group in sprites.groups {
            let name = group.name
            if name.hasPrefix("SPR_SEL_MD"), name.hasSuffix("CMN"),
               let id = Data(name.utf8.dropFirst(10).dropLast(3)).decimal { modules.insert(id) }
            if name.hasPrefix("SPR_CMNITM_THMB"), let id = Data(name.utf8.dropFirst(15)).decimal { customs.insert(id) }
        }
        let fields = try looseProperties(rom.data(switchRoot + "skin_param/osage_setting.txt"))
        let categories = try propertyGroup(fields, "cat").map { i, row in
            guard let name = row["name"] else { throw ModKitError("osage_setting.txt: cat.\(i).name") }
            return name
        }
        let paths = files.values.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
        let archives = try files.compactMap { key, file -> (String, JSON)? in
            guard key.hasPrefix("sound/") || key.hasPrefix("auth_3d/"), key.hasSuffix(".farc"),
                  key.split(separator: "/").count == 2 else { return nil }
            return try autoreleasepool { try (key, .strings(DeviceArchive(file.data()).names)) }
        }
        return try [
            "format": .string("pjdios-device-assets/1"), "modules": .array(modules.sorted().map(JSON.int)),
            "customs": .array(customs.sorted().map(JSON.int)), "roles": roleIDs(), "sets": modelGroups(),
            "textures": textureSpans(),
            "categories": .strings(categories.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }),
            "files": .strings(paths.map(\.path)), "chinese": .strings(paths.filter(\.chinese).map(\.path)),
            "archives": .object(archives),
        ]
    }

    private func roleIDs() throws -> JSON {
        var cos = [String: Set<Int>](), items = [String: Set<Int>]()
        let sources = [(switchRoot + "chritm_prop.farc", true), ("rom_ps4_patch/rom/chritm_prop.farc", false),
                       ("rom_ps4_dlc/rom/mdata_chritm_prop.farc", true)]
        for (source, live) in sources {
            try autoreleasepool {
                let archive = try DeviceArchive(rom.data(source))
                for (i, name) in archive.names.enumerated() {
                    let table = String(name.dropLast("_tbl.txt".count))
                    let fields = try looseProperties(archive.data(i))
                    cos[table, default: []].formUnion(try assetIDs(fields, "cos", "id"))
                    if live { items[table, default: []].formUnion(try assetIDs(fields, "item", "no")) }
                }
            }
        }
        return .object(deviceRoles.map { _, table in
            (table, ["cos": .array(cos[table, default: []].sorted().map(JSON.int)),
                     "items": .array(items[table, default: []].sorted().map(JSON.int))])
        })
    }

    private func modelGroups() throws -> JSON {
        var groups = [String: JSON]()
        for file in [switchRoot + "objset/obj_db.bin", "rom_ps4_dlc/rom/objset/mdata_obj_db.bin"] {
            let db = try ObjectDB(rom.data(file))
            let meshes = Dictionary(grouping: db.meshes, by: \.set)
            for set in db.sets {
                let key = set.name.uppercased()
                if groups[key] != nil { continue }
                let rows = meshes[set.id, default: []].map { JSON.array([.int($0.id), .string($0.name.uppercased())]) }
                groups[key] = .array([.string(set.archive), .string(set.object), .string(set.texture), .array(rows)])
            }
        }
        return .object(groups.map { ($0.key, $0.value) })
    }

    private func textureSpans() throws -> JSON {
        var ids = Set<Int>(), spans = [[Int]]()
        for file in [switchRoot + "objset/tex_db.bin", "rom_ps4_dlc/rom/objset/mdata_tex_db.bin"] {
            let rows = try textureRows(rom.data(file))
            ids.formUnion(rows.map(\.id))
        }
        for n in ids.sorted() {
            if spans.last?[1] == n - 1 { spans[spans.count - 1][1] = n }
            else { spans.append([n, n]) }
        }
        return .array(spans.map { .array($0.map(JSON.int)) })
    }
}

func deviceCostumes(_ assets: JSON, rom: URL) throws -> JSON {
    let files = Set(try assets["files"].strings.map { $0.lowercased() })
    let groups = try Set(assets["sets"].pairs.compactMap { name, group in
        try files.contains("objset/" + group.items[0].text.lowercased()) ? name : nil
    })
    var costumes = [String: [Int: [Int]]](), items = [String: [Int: Bool]]()
    for path in costumeTables {
        try autoreleasepool {
            let archive = try DeviceArchive(Data(contentsOf: rom.appendingPathComponent(path), options: .alwaysMapped))
            for (i, name) in archive.names.enumerated() where name.hasSuffix("itm_tbl.txt") {
                let role = String(name.prefix(3)).uppercased(), fields = try looseProperties(archive.data(i))
                for (n, row) in propertyGroup(fields, "item").sorted(by: { $0.key < $1.key }) {
                    guard let value = row["no"] else { continue }
                    let no = try assetNumber(value, "item.\(n).no")
                    if items[role]?[no] != nil { continue }
                    items[role, default: [:]][no] = row.allSatisfy { key, group in
                        key.wholeMatch(of: #/objset\.\d+/#) == nil || groups.contains(group.uppercased())
                    }
                }
                for (n, row) in propertyGroup(fields, "cos").sorted(by: { $0.key < $1.key }) {
                    guard let value = row["id"] else { continue }
                    let id = try assetNumber(value, "cos.\(n).id") + 1
                    if costumes[role]?[id] != nil { continue }
                    let count = try assetNumber(row["item.length"] ?? "0", "cos.\(n).item.length")
                    costumes[role, default: [:]][id] = try (0..<count).map {
                        try assetNumber(row["item.\($0)"] ?? "", "cos.\(n).item.\($0)")
                    }
                }
            }
        }
    }
    return .object(deviceRoles.map { chara, _ in
        let role = String(chara.prefix(3))
        let available = costumes[role, default: [:]].compactMap { id, parts in
            parts.allSatisfy { items[role]?[$0] == true } ? id : nil
        }
        return (role, .array(available.sorted().map(JSON.int)))
    })
}

private func assetNumber(_ value: String, _ key: String) throws -> Int {
    guard let number = Int(value) else { throw ModKitError("\(key): expected integer, got \(value)") }
    return number
}

private func assetIDs(_ fields: SongFields, _ group: String, _ field: String) throws -> [Int] {
    try propertyGroup(fields, group).compactMap { i, row in
        try row[field].map { try assetNumber($0, "\(group).\(i).\(field)") }
    }
}

private func menuIDs(_ archive: Data, _ member: String, _ group: String) throws -> Set<Int> {
    try Set(assetIDs(looseProperties(DeviceArchive(archive).member(member)), group, "id"))
}

struct GameFile {
    let rank: Int, root: String, path: String, volume: GameVolume, name: String
    var chinese: Bool

    func data() throws -> Data { try volume.data(name) }
}

extension MountedGame {
    func gameFiles() throws -> ([String: GameFile], [Data]) {
        var found = [String: GameFile](), info = [Data]()
        for (volume, name) in volumes.flatMap({ volume in volume.paths.map { (volume, $0) } }) {
            if name.hasSuffix("_info.txt") { try info.append(volume.data(name)) }
            let full = "/" + name
            guard let mark = full.range(of: "/rom/", options: .backwards) else { continue }
            let root = String(full[..<mark.upperBound].dropFirst()), path = String(full[mark.upperBound...])
            guard let rank = searchOrder.firstIndex(where: { root.hasPrefix($0) }) else { continue }
            let key = path.lowercased(), chinese = root == "rom_switch_cn/rom/" || found[key]?.chinese == true
            if let old = found[key],
               old.rank < rank || old.rank == rank && old.root.utf8.lexicographicallyPrecedes(root.utf8) {
                found[key]!.chinese = chinese
            } else {
                found[key] = GameFile(rank: rank, root: root, path: path, volume: volume, name: name, chinese: chinese)
            }
        }
        return (found, info)
    }
}

struct DeviceModelGroup {
    let archive: String, object: String, texture: String, meshes: [(id: Int, name: String)]
}

struct DeviceFacts {
    let modules: Set<Int>, customs: Set<Int>
    let cos: [String: Set<Int>], items: [String: Set<Int>]
    let groups: [String: DeviceModelGroup]
    let textures: Set<Int>, categories: Set<String>
    let paths: [String: String], chinese: Set<String>
    let archives: [String: [String]]
    let sprites: [String: [String]]
}

extension DeviceFacts {
    init(_ files: URL) throws {
        let doc = try JSON.read(files.appendingPathComponent("assets.json").path)
        func ids(_ array: JSON) throws -> Set<Int> { Set(try array.items.map { try $0.integer }) }
        modules = try ids(doc["modules"])
        customs = try ids(doc["customs"])
        let roles = try Dictionary(doc["roles"].pairs, uniquingKeysWith: { _, b in b })
        cos = try roles.mapValues { try ids($0["cos"]) }
        items = try roles.mapValues { try ids($0["items"]) }
        let sets = try Dictionary(doc["sets"].pairs, uniquingKeysWith: { _, b in b })
        groups = try sets.mapValues { group in
            let row = try group.items
            let meshes = try row[3].items.map { mesh in
                let fields = try mesh.items
                return try (fields[0].integer, fields[1].text)
            }
            return try DeviceModelGroup(archive: row[0].text, object: row[1].text, texture: row[2].text, meshes: meshes)
        }
        var textureIDs = Set<Int>()
        for span in try doc["textures"].items {
            let ends = try span.items
            textureIDs.formUnion(try ends[0].integer...ends[1].integer)
        }
        textures = textureIDs
        categories = try Set(doc["categories"].strings)
        paths = try Dictionary(doc["files"].strings.map { ($0.lowercased(), $0) }, uniquingKeysWith: { _, b in b })
        chinese = try Set(doc["chinese"].strings.map { $0.lowercased() })
        archives = try Dictionary(doc["archives"].pairs.map { ($0, try $1.strings) }, uniquingKeysWith: { _, b in b })
        let file = files.appendingPathComponent("rom/" + spriteSource)
        let db = try SpriteDB(Data(contentsOf: file, options: .alwaysMapped))
        let rows = Dictionary(grouping: db.rows.filter { $0.info >> 28 == 0 }, by: { $0.info >> 16 })
        var sprites = [String: [String]]()
        for group in db.groups {
            let ordered = rows[group.index, default: []].sorted { ($0.info & 0xffff) < ($1.info & 0xffff) }
            sprites[group.file] = ordered.map { String($0.name.dropFirst(group.name.count + 1)) }
        }
        self.sprites = sprites
    }
}
