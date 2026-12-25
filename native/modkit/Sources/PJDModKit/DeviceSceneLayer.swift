import Foundation

struct SceneLayerPlan {
    let states: [String: (shown: Bool, notes: [String])]
    let keys: [(pack: String, key: String)]
    let songs: [(pack: String, song: String)]
}

private struct SceneAsset: Hashable {
    let pack: Int
    let key: String
}

func scenePlan(_ packs: [(id: String, title: String, part: JSON)], official: Set<String>) throws -> SceneLayerPlan {
    let shared = try packs.indices.filter { try !packs[$0].part["songs"].truth }
    var owner = [String: Int](), chosen = [String: Int]()
    var states = [String: (shown: Bool, notes: [String])](), shown = [(String, String)]()
    var used = Set<SceneAsset>()

    func give(_ need: String) throws -> SceneAsset? {
        for i in shared {
            let part = packs[i].part
            let key = try part["names"].get(need)?.text ?? need
            if try part["assets"].get(key) != nil { return SceneAsset(pack: i, key: key) }
        }
        return nil
    }

    for (i, pack) in packs.enumerated() {
        let songs = try pack.part["songs"].pairs.sorted { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }
        for (name, song) in songs {
            let notes = try song["notes"].strings
            if try song["refused"].truth {
                states[name] = try (false, [song["refused"].text] + notes)
                continue
            }
            var required = [SceneAsset](), lack = [String](), short = [String]()
            for need in try song["must"].strings where !official.contains(need) {
                if let found = try give(need) { required.append(found) } else { lack.append(need) }
            }
            if !lack.isEmpty {
                let reason = "缺\(missing(lack))，先用别的背景。装上带它的 DLC，或者导入带它的公共包，就会变成 3D"
                states[name] = (false, [reason] + notes)
                continue
            }
            var todo = try song["assets"].strings.map { SceneAsset(pack: chosen[$0] ?? i, key: $0) } + required
            for need in try song["may"].strings where !official.contains(need) {
                if let found = try give(need) { todo.append(found) } else { short.append(need) }
            }
            var reach = Set<SceneAsset>(), wanted = [String: Int]()
            while let item = todo.popLast() {
                if !reach.insert(item).inserted { continue }
                let asset = try packs[item.pack].part["assets"][item.key]
                for key in try asset["needs"].strings { todo.append(SceneAsset(pack: item.pack, key: key)) }
                for path in try asset["files"].strings { wanted[path] = item.pack }
            }
            for path in try song["files"].strings { wanted[path] = i }
            let clash = wanted.compactMap { path, who in (owner[path] ?? who) == who ? nil : path }
            if let path = clash.min(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
                let reason = "和《\(packs[owner[path]!].title)》里的 \(path) 撞名，先用别的背景"
                states[name] = (false, [reason] + notes)
                continue
            }
            owner.merge(wanted) { _, new in new }
            for item in reach where chosen[item.key] == nil { chosen[item.key] = item.pack }
            used.formUnion(reach)
            shown.append((pack.id, name))
            states[name] = (true, (short.isEmpty ? [] : ["缺" + missing(short)]) + notes)
        }
    }
    let keys = used.sorted {
        $0.pack == $1.pack ? $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) : $0.pack < $1.pack
    }.map { (packs[$0.pack].id, $0.key) }
    return SceneLayerPlan(states: states, keys: keys, songs: shown)
}

private func missing(_ keys: [String]) -> String {
    let words = [("stage", "舞台"), ("motion", "动作"), ("back", "背景图"), ("aet", "特效"),
                 ("item", "手持道具"), ("auth3d", "舞台机关"), ("object", "手持物")]
    return words.compactMap { kind, word in
        let names = keys.filter { $0.hasPrefix(kind + ":") }
        guard let first = names.first else { return nil }
        let name = first.dropFirst(kind.count + 1).trimmingPrefix("AET_GAM_EFF").trimmingPrefix("000X")
        return "\(word) \(name)" + (names.count > 1 ? " 等 \(names.count) 个" : "")
    }.joined(separator: "、")
}

func sceneLayer(_ plan: SceneLayerPlan, ready: URL, songs: [String: (slot: Int, movie: Bool)], database: URL,
                bones: [String], out: URL, base: String) throws -> String {
    let rom = "romfs/rom_switch_dlc/dlc_patch/rom/"
    var parts = [String: JSON](), rows = [String: JSON](), files = [(String, JSON)]()
    for id in Set(plan.keys.map(\.pack) + plan.songs.map(\.pack)) {
        let folder = ready.appendingPathComponent("scenes/" + id)
        parts[id] = try JSON.read(folder.appendingPathComponent("part.json").path)
        rows[id] = try JSON.read(folder.appendingPathComponent("rows.json").path)
    }
    var sources = [String: String]()
    for (id, key) in plan.keys {
        for path in try parts[id]!["assets"][key]["files"].strings { sources[path] = id }
    }
    for (id, name) in plan.songs {
        for path in try parts[id]!["songs"][name]["files"].strings { sources[path] = id }
    }
    for (path, id) in sources {
        let target = out.appendingPathComponent(rom + path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let source = ready.appendingPathComponent("scenes/\(id)/files/" + path)
        try FileManager.default.copyItem(at: source, to: target)
        files.append((rom + path, try parts[id]!["files"][path]))
    }

    func put(_ path: String, _ data: Data) throws {
        let target = out.appendingPathComponent(rom + path)
        try data.writeFile(target)
        files.append((rom + path, try record(target.path)))
    }
    let found = try plan.keys.map { try rows[$0.pack]!["assets"][$0.key] }
    func ordered(_ key: String) throws -> [JSON] {
        try found.filter { $0.get(key) != nil }.sorted {
            try $0[key].items[0].integer < $1[key].items[0].integer
        }
    }
    let sets = try ordered("set")
    if !sets.isEmpty {
        try put("objset/dlc_patch_obj_db.bin", sceneObjects(sets))
        var textures = [Int: String]()
        for (asset, row) in zip(plan.keys, found) {
            for image in try row.get("textures")?.items ?? [] {
                let number = try image.integer
                textures[number] = try rows[asset.pack]!["textures"][String(number)].text
            }
        }
        let table = textures.sorted { $0.key < $1.key }.map { TextureRow(id: $0.key, name: $0.value) }
        try put("objset/dlc_patch_tex_db.bin", textureDB(table))
    }
    let groups = try ordered("group")
    if !groups.isEmpty {
        let db = try MotionDB(groups: groups.map(sceneGroup), bones: bones).serialized()
        let path = rom + "rob/dlc_patch_mot_db.farc"
        let target = out.appendingPathComponent(path)
        try writeArchive([("mot_db.bin", [db])], to: target, compressed: true)
        files.append((path, try record(target.path)))
    }
    let auths = found.filter { $0.get("category") != nil }
    if !auths.isEmpty { try put("auth_3d/dlc_patch_auth_3d_db.bin", sceneAuths(auths)) }
    let sheets = try ordered("sheet")
    if !sheets.isEmpty {
        let (sprites, effects) = try sceneSheets(sheets)
        try put("2d/dlc_patch_spr_db.bin", sprites)
        if let effects { try put("2d/dlc_patch_aet_db.bin", effects) }
    }
    let stages = try found.filter { $0.get("raw") != nil }.map(sceneStage)
    if !stages.isEmpty { try put("dlc_patch_stage_data.bin", stageTable(stages)) }
    let items = try found.compactMap { try $0.get("row")?.fields }
    if !items.isEmpty {
        try put("dlc_patch_hand_item_data.txt", propertyTable([("data", "length", items)]))
    }
    let (db, field) = try scenePV(plan, rows: rows, songs: songs, database: database)
    try put("dlc_patch_pv_db.txt", propertyData(db))
    if !field.isEmpty { try put("dlc_patch_pv_field.txt", propertyData(field)) }
    let doc: JSON = ["format": .string("pjdios-device-layer/1"), "base": .string(base), "files": .object(files)]
    let manifest = out.appendingPathComponent("layer.json").path
    try doc.save(manifest)
    return try digest(manifest)
}

private func sceneObjects(_ rows: [JSON]) throws -> Data {
    var sets = [ObjectSet](), meshes = [ObjectMesh]()
    for row in rows {
        let set = try row["set"].items, id = try set[0].integer
        sets.append(try ObjectSet(id: id, name: set[1].text, object: set[2].text,
                                  texture: set[3].text, archive: set[4].text))
        for mesh in try row["meshes"].items {
            let data = try mesh.items
            meshes.append(try ObjectMesh(id: data[0].integer, set: id, name: data[1].text))
        }
    }
    return ObjectDB(sets, meshes).serialized()
}

private func sceneGroup(_ row: JSON) throws -> MotionGroup {
    let group = try row["group"].items
    let motions = try row["motions"].items.map { motion in
        let fields = try motion.items
        return try MotionRow(id: fields[0].integer, name: fields[1].text)
    }
    return try MotionGroup(id: group[0].integer, name: group[1].text, motions: motions)
}

private func sceneAuths(_ rows: [JSON]) throws -> Data {
    let ordered = try rows.sorted { try $0["category"].text.utf8.lexicographicallyPrecedes($1["category"].text.utf8) }
    var categories = [String](), uids = [(name: String, id: Int, category: String, size: Int)]()
    for row in ordered {
        let category = try row["category"].text
        categories.append(category)
        for uid in try row["uids"].items {
            let data = try uid.items
            uids.append(try (data[0].text, data[1].integer, category, data[2].integer))
        }
    }
    return sceneUIDTable(categories: categories, rows: uids.sorted { $0.id < $1.id })
}

private func sceneSheets(_ rows: [JSON]) throws -> (Data, Data?) {
    var groups = [SpriteGroup](), images = [SpriteRow](), effects = [AetGroup](), scenes = [AetScene]()
    for (index, row) in rows.enumerated() {
        let sheet = try row["sheet"].items, id = try sheet[0].integer
        groups.append(try SpriteGroup(id, sheet[1].text, sheet[2].text, index))
        for image in try row["images"].items {
            let data = try image.items, info = try data[2].integer
            let wide = info & textureFlag | index << 15 | info & 0x7fff
            images.append(try SpriteRow(data[0].integer, data[1].text, wide))
        }
        if let aet = try row.get("aet")?.items {
            let k = effects.count
            effects.append(try AetGroup(id: aet[0].integer, name: aet[1].text, file: aet[2].text,
                                        index: k, sprites: id))
            for scene in try row["scenes"].items {
                let data = try scene.items
                scenes.append(try AetScene(id: data[0].integer, name: data[1].text, info: k << 16 | data[2].integer))
            }
        }
    }
    let aet = effects.isEmpty ? nil : AetDB(groups: effects, scenes: scenes).serialized()
    return try (SpriteDB(groups, images).serialized(), aet)
}

private func sceneStage(_ row: JSON) throws -> StageRow {
    func bytes(_ key: String) throws -> Data {
        var hex = try row[key].text[...], result = Data()
        while !hex.isEmpty {
            result.append(UInt8(hex.prefix(2), radix: 16)!)
            hex = hex.dropFirst(2)
        }
        return result
    }
    let collision: String?
    if case .null = try row["collision"] { collision = nil } else { collision = try row["collision"].text }
    return try StageRow(name: row["name"].text, auth: row["auth"].text, collision: collision,
                        raw: row["raw"].items.map { try Int32(truncatingIfNeeded: $0.integer) },
                        effects: bytes("effects"), reflect: bytes("reflect"), refract: bytes("refract"),
                        uids: row["uids"].items.map { try $0.integer })
}

private func scenePV(_ plan: SceneLayerPlan, rows: [String: JSON], songs: [String: (slot: Int, movie: Bool)],
                     database: URL) throws -> (SongFields, SongFields) {
    let slots = try Set(plan.songs.map { try Data(pvName(songs[$0.song]!.slot).utf8) })
    let data = try Data(contentsOf: database, options: .alwaysMapped)
    var selected = Data()
    for line in data.withoutBOM.lines(keepingEnds: true) where slots.contains(line.prefix { $0 != 46 }) {
        selected.append(line)
    }
    let table = try parsePV(selected, database.path).songs
    var db = SongFields(), field = SongFields()
    for (id, name) in plan.songs {
        let (slot, movie) = songs[name]!, pv = try pvName(slot) + "."
        let song = try rows[id]!["songs"][name]
        let base = table[slot]!
        for (key, value) in base where movie || !key.hasPrefix("movie_") {
            db[pv + key] = key.hasSuffix(".script_file_name") ? String(value.dropLast(4)) + "_3d.dsc" : value
        }
        guard let date = Int((base["date"] ?? "0").trimmingCharacters(in: .whitespaces)) else {
            throw ModKitError("\(database.path): \(pv)date")
        }
        db[pv + "date"] = String(date + 1)
        for (key, value) in try song["db"].fields { db[pv + key] = value }
        for (key, value) in try song["field"].fields { field[pv + key] = value }
    }
    return (db, field)
}
