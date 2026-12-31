import Foundation

func isPublic(_ pack: DevicePackFiles) throws -> Bool {
    if pack.costumes { return false }
    for path in ["mod_stage_data.bin", "rob/mod_mot_db.farc", "mod_hand_item_data.txt"] {
        if pack.files[path] != nil { return true }
    }
    if pack.files["2d/mod_aet_db.bin"] != nil {
        let db = try AetDB(pack.read("2d/mod_aet_db.bin"))
        if db.groups.contains(where: { $0.name.prefixMatch(of: #/AET_GAM_EFF\d/#) != nil }) { return true }
    }
    if pack.files["2d/mod_spr_db.bin"] != nil {
        let db = try spriteTable(pack.read("2d/mod_spr_db.bin"))
        if db.groups.contains(where: { $0.name.hasPrefix("SPR_EDIT_") }) { return true }
    }
    return !pack.keys.isEmpty && pack.keys.allSatisfy {
        $0.wholeMatch(of: #/2d/(aet|spr)_gam_eff\d{3}\.(bin|farc)/#) != nil
    }
}

private let noSceneCodes = "带 3D 的歌太多，场景用的短码不够了。删掉一些带 3D 的包再导入"

func convertScenes(_ pack: DevicePackFiles, songs: [SceneSong], facts: SceneFacts, taken: [JSON], out: URL,
                   step: DeviceStep) throws -> (part: JSON, rows: JSON, counts: [(SceneKind, Int)]) {
    let active = songs.filter(\.isScene)
    do {
        let job = try SceneConversion(pack, facts: facts, shared: songs.isEmpty, out: out)
        return try job.convert(active, taken: taken, step: step).save(out)
    } catch let error as ModKitError where error.message == "已取消" {
        throw error
    } catch {
        if songs.isEmpty { throw error }
        let files = out.appendingPathComponent("files")
        if exists(files) { try FileManager.default.removeItem(at: files) }
        var result = SceneManifest()
        let reason = importReason(error)
        for song in active { result.refuse(song, reason == noSceneCodes ? reason : "场景素材转不了：" + reason) }
        return try result.save(out)
    }
}

struct SceneSong {
    let id: String, original: Int, slot: Int
    let rows: SongFields, dropped: SongFields
    let field: SongFields
    let movie: Bool, movieOnly: Bool
    let charts: [(source: String, name: String)]

    var isScene: Bool {
        if movie && movieOnly { return false }
        return dropped.merging(field) { _, b in b }.contains { key, value in
            key.wholeMatch(of: #/field\.\d+\.((ex_)?stage|spr_set_back)/#) != nil ||
                (key.wholeMatch(of: #/motion(\dP)?\.\d+/#) != nil && !poses.contains(value))
        }
    }

    func notes(_ pack: DevicePackFiles) -> [String] {
        let keys = Set(dropped.keys).union(field.keys), old = String(format: "%03d", original)
        var notes = [String]()
        if keys.contains(where: isParticle) { notes.append("没有放粒子") }
        if keys.contains("pv_expression.file_name") { notes.append("没有放表情") }
        if keys.contains(where: { $0.hasPrefix("effect_se_") }) { notes.append("没有放歌内音效") }
        if pack.keys.contains(where: { $0.hasPrefix("material_adjust_param/pv\(old)/") }) {
            notes.append("没有放材质微调")
        }
        if pack.files["light_param/light_pv\(old).farc"] != nil { notes.append("没有放整曲灯光") }
        return notes
    }
}

private let poses = ["CMN_POSE_DEFAULT_T", "CMN_MRA00_13_01"]
private let sceneCode = #/[Pp][Vv]([0-9]{3})(?![0-9])/#
private let sceneFirst = [
    "sets": 10000, "textures": 200000, "motionSets": 2000, "motions": 8000, "auth3d": 11500,
    "aets": 1400, "scenes": 1400, "sprites": 0x18000, "images": 0x40000, "items": 1000, "codes": 0,
]

private func isParticle(_ key: String) -> Bool {
    key.wholeMatch(of: #/field\.\d+\.(play_eff_list|stop_eff_list|effect_rs_list|effect_emision_rs_list)\..+/#) != nil
}

private func sceneField(_ key: String) -> Bool {
    switch key {
    case "edit", "edit_chara_scale", "disable_calc_motfrm_limit", "eyes_base_adjust_type", "eyes_xrot_adjust",
         "npr.chara_lightness", "is_old_pv", "resolution_scale", "resolution_scale_neo", "s3d.screen_dist",
         "mdata.flag", "pre_play_script":
        return true
    default:
        return key.wholeMatch(of: #/(field|chrcam|chreff|chrmot|osage_init|hand_a3d|hand_item|pv_item)\..+/#) != nil ||
            key.wholeMatch(of: #/(stage_param|disp2d|edit_effect|edit_effect_low_field|motion(\dP)?)\..+/#) != nil ||
            key.wholeMatch(of: #/frame_texture\w*|performer\.\d+\.(size|fixed|pseudo_same_id|item_\w+)/#) != nil
    }
}

private func sceneEffect(_ name: String) -> String {
    guard let m = name.wholeMatch(of: #/AET_GAM_EFF([0-9]{3})/#), Int(m.1)! > 83 else { return name }
    return "AET_GAM_EFF000X" + m.1
}

extension SceneKind {
    func dependency(_ name: String) -> String {
        rawValue + ":" + (self == .aet ? sceneEffect(name) : name)
    }
}

private func sceneSheet(_ file: String) -> String {
    let lower = file.lowercased()
    return "2d/" + (lower.hasSuffix(".bin") ? String(lower.dropLast(4)) : lower) + ".farc"
}

private func byteOrder(_ a: String, _ b: String) -> Bool {
    a.utf8.lexicographicallyPrecedes(b.utf8)
}

private struct SceneKey: Hashable, Comparable {
    enum Kind: String { case stage, set, auth, motions, motion, aet, item, back }
    let kind: Kind, name: String

    init(_ kind: Kind, _ name: String) {
        self.kind = kind
        self.name = name
    }

    static func < (a: Self, b: Self) -> Bool {
        a.kind == b.kind ? byteOrder(a.name, b.name) : byteOrder(a.kind.rawValue, b.kind.rawValue)
    }
}

private struct SceneSource {
    var sets = [String: ObjectSet](), setName = [Int: String]()
    var meshes = [Int: [ObjectMesh]](), object = [String: String](), textures = [Int: String]()
    var stage = [String: StageRow]()
    var auth3d = [String: (id: Int, category: String, size: Int)](), uidName = [Int: String]()
    var auth = [String: [String]]()
    var motions = [String: [MotionRow]](), motion = [String: String]()
    var sheets = [Int: (group: SpriteGroup, images: [SpriteRow])](), back = [String: Int]()
    var aet = [String: (group: AetGroup, scenes: [AetScene])]()
    var item = [String: SongFields]()
    var registered = Set<[UInt8]>()

    init(_ pack: DevicePackFiles, facts: SceneFacts) throws {
        func has(_ file: String) -> Bool { pack.files[file.lowercased()] != nil }
        if has("objset/mod_obj_db.bin") {
            let db = try ObjectDB(pack.read("objset/mod_obj_db.bin"))
            meshes = Dictionary(grouping: db.meshes, by: \.set)
            var order = [String]()
            for set in db.sets where has("objset/" + set.archive) {
                if sets[set.name] == nil { order.append(set.name) }
                sets[set.name] = set
            }
            for name in order {
                let set = sets[name]!
                setName[set.id] = set.name
                for mesh in meshes[set.id, default: []] { object[mesh.name] = set.name }
            }
        }
        if has("objset/mod_tex_db.bin") {
            for row in try textureRows(pack.read("objset/mod_tex_db.bin")) { textures[row.id] = row.name }
        }
        if has("mod_stage_data.bin") {
            for row in try stageRows(pack.read("mod_stage_data.bin")) where setName[Int(row.raw[2])] != nil {
                stage[row.name] = row
            }
        }
        if has("auth_3d/mod_auth_3d_db.bin") {
            // org_uid can differ from the row number, which determines the allocation order.
            let rows = try propertyGroup(looseProperties(pack.read("auth_3d/mod_auth_3d_db.bin")), "uid")
            var order = [String]()
            for (i, row) in rows.sorted(by: { $0.key < $1.key }) {
                guard let value = row["value"], value.hasPrefix("A "), let category = row["category"] else { continue }
                guard let id = Int(row["org_uid"] ?? String(i)), let size = Int(row["size"] ?? "0") else {
                    throw ModKitError("auth_3d_db.bin: uid.\(i)")
                }
                let name = String(value.dropFirst(2))
                if auth3d[name] == nil { order.append(name) }
                auth3d[name] = (id, category, size)
            }
            auth3d = auth3d.filter { has("auth_3d/\($0.value.category).farc") }
            for name in order {
                if let row = auth3d[name] {
                    uidName[row.id] = name
                    auth[row.category, default: []].append(name)
                }
            }
        }
        var bones = [String]()
        if has("rob/mod_mot_db.farc") {
            let db = try MotionDB(DeviceArchive(pack.read("rob/mod_mot_db.farc")).member("mot_db.bin"))
            bones = db.bones
            var order = [String]()
            for group in db.groups where has("rob/mot_\(group.name).farc") {
                if motions[group.name] == nil { order.append(group.name) }
                motions[group.name] = group.motions
            }
            for name in order {
                for row in motions[name]! { motion[row.name] = name }
            }
        }
        if has("2d/mod_spr_db.bin") {
            let db = try spriteTable(pack.read("2d/mod_spr_db.bin"))
            let images = Dictionary(grouping: db.rows) { $0.info >> 16 & 0xfff }
            var order = [Int]()
            for group in db.groups where has(sceneSheet(group.file)) {
                if sheets[group.id] == nil { order.append(group.id) }
                sheets[group.id] = (group, images[group.index, default: []])
            }
            for id in order {
                let name = sheets[id]!.group.name
                if name.hasPrefix("SPR_EDIT_") { back[name] = id }
            }
        }
        if has("2d/mod_aet_db.bin") {
            let db = try AetDB(pack.read("2d/mod_aet_db.bin"))
            let scenes = Dictionary(grouping: db.scenes) { $0.info >> 16 }
            for group in db.groups where has("2d/" + group.file) && sheets[group.sprites] != nil {
                aet[group.name] = (group, scenes[group.index, default: []])
            }
        }
        if has("mod_hand_item_data.txt") {
            let rows = try propertyGroup(looseProperties(pack.read("mod_hand_item_data.txt")), "data")
            for (i, row) in rows.sorted(by: { $0.key < $1.key }) {
                guard let name = row["item_str"] else {
                    throw ModKitError("mod_hand_item_data.txt: data.\(i).item_str")
                }
                item[name] = row
            }
        }
        for names in [Array(sets.keys), Array(object.keys), Array(textures.values), Array(stage.keys),
                      Array(auth3d.keys), Array(auth.keys), Array(motions.keys), Array(motion.keys)] {
            registered.formUnion(names.map { Array($0.uppercased().utf8) })
        }
        if !bones.isEmpty && bones != facts.bones {
            motions = [:]
            motion = [:]
        }
    }

    func bare(_ pack: DevicePackFiles, facts: SceneFacts) throws -> [String: [String]] {
        var numbers = Set<String>()
        for path in pack.keys {
            guard let m = path.wholeMatch(of: #/2d/(aet|spr)_gam_eff(\d{3})\.(bin|farc)/#) else { return [:] }
            numbers.insert(String(m.2))
        }
        var found = [String: [String]]()
        for number in numbers.sorted() {
            let name = "AET_GAM_EFF" + number
            let paths = ["2d/aet_gam_eff\(number).bin", "2d/spr_gam_eff\(number).farc"]
            try autoreleasepool {
                let body = try pack.read(paths[0])
                if body.isEmpty { return }
                let used = try Set(aetSpots(body).map { try body.word($0) }).subtracting([0xffffffff])
                if let images = facts.empty[name], used.isSubset(of: images), try !pack.read(paths[1]).isEmpty {
                    found[name] = paths
                }
            }
        }
        return found
    }
}

private struct ScenePlan {
    let song: SceneSong
    var roots = Set<SceneKey>()
    var must = Set<String>(), may = Set<String>()
    var db = SongFields(), field = SongFields()
}

private final class SceneConversion {
    let pack: DevicePackFiles, source: SceneSource, facts: SceneFacts, shared: Bool
    var slots = [SceneKey: String](), codes = [Int: String]()
    var cache = [SceneKey: [SceneKey]]()
    var models = [String: (meshes: [(id: Int, name: String)], textures: [Int], spots: [Int])]()
    var ids = SceneNumbers()
    var output: DeviceOutput

    init(_ pack: DevicePackFiles, facts: SceneFacts, shared: Bool, out: URL) throws {
        self.pack = pack
        self.source = try SceneSource(pack, facts: facts)
        self.facts = facts
        self.shared = shared
        self.output = DeviceOutput(root: out)
    }

    func closure(_ roots: Set<SceneKey>) throws -> Set<SceneKey> {
        var done = Set<SceneKey>(), todo = roots.sorted()
        while let key = todo.popLast() {
            if !done.insert(key).inserted { continue }
            if cache[key] == nil {
                cache[key] = try autoreleasepool { try needs(key).subtracting([key]).sorted() }
            }
            todo += cache[key]!
        }
        return done
    }

    private func needs(_ key: SceneKey) throws -> Set<SceneKey> {
        let s = source, name = key.name
        var found = Set<SceneKey>()
        switch key.kind {
        case .stage:
            let row = s.stage[name]!
            found.insert(SceneKey(.set, s.setName[Int(row.raw[2])]!))
            for value in row.raw[3...8] where value != -1 {
                if let group = s.setName[Int(UInt32(bitPattern: value) >> 16)] {
                    found.insert(SceneKey(.set, group))
                }
            }
            for id in row.uids {
                if let uid = s.uidName[id] { found.insert(SceneKey(.auth, s.auth3d[uid]!.category)) }
            }
            if let m = name.prefixMatch(of: #/STGPV.{3}|STGD2PV.{3}/#) {
                for group in [String(m.0), m.0 + "HRC"] where s.sets[group] != nil {
                    found.insert(SceneKey(.set, group))
                }
            }
        case .auth:
            for uid in s.auth[name]! {
                let stage = String(uid.prefix { $0 != "_" })
                if s.stage[stage] != nil { found.insert(SceneKey(.stage, stage)) }
            }
            let archive = try DeviceArchive(pack.read("auth_3d/\(name.lowercased()).farc"))
            let marker = Data("uid_name=".utf8)
            for i in archive.names.indices {
                let body = try archive.data(i)
                var start = body.startIndex
                while let match = body.range(of: marker, in: start..<body.endIndex) {
                    let tail = try body.part(match.upperBound - body.startIndex, body.endIndex - match.upperBound)
                    let word = tail.prefix { $0 != 32 && !(9...13).contains($0) }
                    if let group = s.object[String(decoding: word, as: UTF8.self)] {
                        found.insert(SceneKey(.set, group))
                    }
                    start = match.upperBound + word.count
                }
            }
            if s.sets[name] != nil { found.insert(SceneKey(.set, name)) }
        case .set:
            let row = s.sets[name]!
            let archive = try DeviceArchive(pack.read("objset/" + row.archive.lowercased()))
            guard let index = archive.names.lastIndex(of: row.object), archive.names.contains(row.texture) else {
                throw ModKitError("\(row.archive) 里缺文件")
            }
            let model = try DeviceModel(archive.data(index))
            models[name] = (model.meshes, model.textures, model.spots)
        case .motions:
            let names = Set(s.motions[name]!.map(\.name))
            for (motion, group) in s.motion {
                if let m = motion.wholeMatch(of: #/[A-Z]{3}_FACE_(.*)/#), names.contains(String(m.1)),
                   group.contains(sceneCode) {
                    found.insert(SceneKey(.motions, group))
                }
            }
        case .item:
            for (field, value) in s.item[name]! where field.hasPrefix("objname") {
                if let group = s.object[value] { found.insert(SceneKey(.set, group)) }
            }
        case .aet, .back, .motion:
            break
        }
        return found
    }

    func owned(_ kind: SceneKind, _ name: String) -> SceneKey? {
        if facts.names[kind]!.contains(name) && (shared || !name.contains(sceneCode)) { return nil }
        switch kind {
        case .stage: return source.stage[name] == nil ? nil : SceneKey(.stage, name)
        case .auth3d: return source.auth3d[name].map { SceneKey(.auth, $0.category) }
        case .object: return source.object[name].map { SceneKey(.set, $0) }
        case .motion:
            guard let group = source.motion[name] else { return nil }
            return !shared && group.contains(sceneCode) ? SceneKey(.motions, group) : SceneKey(.motion, name)
        case .aet: return source.aet[name] == nil ? nil : SceneKey(.aet, name)
        case .item: return source.item[name] == nil ? nil : SceneKey(.item, name)
        case .back: return source.back[name] == nil ? nil : SceneKey(.back, name)
        }
    }

    func code(_ name: String) -> String {
        if codes.isEmpty { return name }
        return name.replacing(sceneCode) { m in
            guard let code = codes[Int(m.1)!] else { return String(m.0) }
            let prefix = m.0.prefix(2)
            return prefix + (prefix.last == "v" ? code.lowercased() : code)
        }
    }

    func title(_ key: SceneKey) -> String {
        if let slot = slots[key] { return slot }
        if key.kind == .motion { return key.name }
        return code(key.kind == .aet ? sceneEffect(key.name) : key.name)
    }

    func label(_ key: SceneKey) -> String {
        key.kind.rawValue + ":" + title(key)
    }

    func recode(_ data: Data) -> Data {
        var result = Data(data)
        if codes.isEmpty { return result }
        func digit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
        func word(_ byte: UInt8) -> Bool { digit(byte) || byte == 95 || (65...90).contains(byte & 0xdf) }
        // Match against the original bytes even when one registered word has more than one PV number.
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            result.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
                var i = 0
                while i + 5 <= bytes.count {
                    defer { i += 1 }
                    guard bytes[i] & 0xdf == 80, bytes[i + 1] & 0xdf == 86,
                          digit(bytes[i + 2]), digit(bytes[i + 3]), digit(bytes[i + 4]),
                          i + 5 == bytes.count || !digit(bytes[i + 5]) else { continue }
                    let old = Int(bytes[i + 2] - 48) * 100 + Int(bytes[i + 3] - 48) * 10 + Int(bytes[i + 4] - 48)
                    guard let code = codes[old] else { continue }
                    var start = i, end = i + 5
                    while start > 0 && word(bytes[start - 1]) { start -= 1 }
                    while end < bytes.count && word(bytes[end]) { end += 1 }
                    let token = bytes[start..<end].map { (97...122).contains($0) ? $0 - 32 : $0 }
                    if source.registered.contains(token) {
                        for (j, byte) in code.utf8.enumerated() {
                            out[i + 2 + j] = bytes[i + 1] == 118 && byte >= 65 ? byte + 32 : byte
                        }
                    }
                }
            }
        }
        return result
    }
}

private extension SceneConversion {
    func plan(_ song: SceneSong) -> ScenePlan {
        let old = String(format: "%03d", song.original), new = String(format: "%03d", song.slot)
        var plan = ScenePlan(song: song)
        for stem in ["CAMPV", "ITMPV"] {
            let name = stem + old
            if source.auth[name] != nil {
                slots[SceneKey(.auth, name)] = stem + new
                plan.roots.insert(SceneKey(.auth, name))
            }
            if source.sets[name] != nil {
                slots[SceneKey(.set, name)] = stem + new
                plan.roots.insert(SceneKey(.set, name))
            }
        }
        func refer(_ kind: SceneKind, _ name: String) -> String {
            guard let key = owned(kind, name), key.kind != .motion else { return name }
            return code(name)
        }
        func want(_ kind: SceneKind, _ name: String, required: Bool = false) -> String {
            if let key = owned(kind, name) {
                plan.roots.insert(key)
                return key.kind == .motion ? name : code(name)
            }
            let need = kind.dependency(name)
            if required { plan.must.insert(need) } else { plan.may.insert(need) }
            return name
        }
        func value(_ key: String, _ v: String) -> String? {
            let pattern = key.replacing(#/\.\d+/#, with: ".N")
            switch pattern {
            case "field.N.stage", "field.N.ex_stage":
                return want(.stage, v, required: true)
            case "field.N.spr_set_back":
                return want(.back, v, required: true)
            case "edit_effect.N":
                _ = want(.aet, "AET_GAM_EFF" + v)
                return String(sceneEffect("AET_GAM_EFF" + v).dropFirst("AET_GAM_EFF".count))
            case "field.N.aet_id_front", "field.N.aet_id_front_low":
                let name = v.hasSuffix("_MAIN") ? String(v.dropLast(5)) : v
                return sceneEffect(want(.aet, name)) + v.dropFirst(name.count)
            case "hand_item.N":
                return want(.item, v)
            case "pv_item.N" where v != "DUMMY":
                return want(.object, v)
            case "disp2d.set_name":
                let layer = "AET_GAM_PV" + v
                if let key = owned(.aet, layer) {
                    plan.roots.insert(key)
                    return String(code(layer).dropFirst("AET_GAM_PV".count))
                }
                return facts.names[.aet]!.contains(layer) ? v : nil
            case "chrcam.N.name", "chrcam.N.org_name":
                let prefix = "CAMPV" + old, tail = v.dropFirst(prefix.count)
                return v.hasPrefix(prefix) && tail.first?.isNumber != true ? "CAMPV" + new + tail : v
            case "chrmot.N.name", "chrmot.N.org_name", "osage_init.N.motion":
                return refer(.motion, v)
            case "osage_init.N.stage", "stage_param.N.stage":
                return refer(.stage, v)
            case "stage_param.N.collision_file", "stage_param.N.wind_file":
                return v.lowercased()
            case "chreff.N.data.N.name", "hand_a3d.NP.N.name":
                return want(.auth3d, v)
            default:
                if pattern.wholeMatch(of: #/motion(\dP)?\.N/#) != nil && !poses.contains(v) {
                    return want(.motion, v, required: true)
                }
                if pattern.wholeMatch(of: #/field\.N\.((ex_)?auth_3d(_list\.N)?|light)/#) != nil {
                    return want(.auth3d, v)
                }
                if pattern.hasPrefix("frame_texture") { return String(decoding: recode(Data(v.utf8)), as: UTF8.self) }
                if let m = key.wholeMatch(of: #/performer\.(\d+)\.item_\w+/#) {
                    let chara = "performer.\(m.1).chara"
                    let role = song.dropped[chara].flatMap { $0.isEmpty ? nil : $0 } ?? song.rows[chara] ?? ""
                    guard let id = Int(v), v.allSatisfy(\.isNumber),
                          facts.items[role.lowercased() + "itm"]?.contains(id) == true else { return nil }
                }
                return v
            }
        }
        for key in song.dropped.keys.sorted(by: byteOrder) where sceneField(key) && !isParticle(key) {
            let result = value(key, song.dropped[key]!)
            plan.db[key] = result
        }
        for key in song.field.keys.sorted(by: byteOrder) where !isParticle(key) {
            let result = value(key, song.field[key]!)
            plan.field[key] = result
        }
        return plan
    }

    func publicRoots() -> Set<SceneKey> {
        var roots = Set<SceneKey>()
        for name in source.stage.keys where !facts.names[.stage]!.contains(name) {
            roots.insert(SceneKey(.stage, name))
        }
        for name in source.motion.keys where !facts.names[.motion]!.contains(name) {
            roots.insert(SceneKey(.motion, name))
        }
        for name in source.aet.keys where name.prefixMatch(of: #/AET_GAM_EFF\d/#) != nil &&
            !facts.names[.aet]!.contains(name) {
            roots.insert(SceneKey(.aet, name))
        }
        for name in source.item.keys where !facts.names[.item]!.contains(name) { roots.insert(SceneKey(.item, name)) }
        for name in source.back.keys where !facts.names[.back]!.contains(name) { roots.insert(SceneKey(.back, name)) }
        return roots
    }
}

private struct SceneChild<Value: Hashable>: Hashable {
    let key: SceneKey, value: Value
    init(_ key: SceneKey, _ value: Value) {
        self.key = key
        self.value = value
    }
}

private struct SceneNumbers {
    var ranges = sceneFirst.mapValues { JSON.array([.int($0), .int($0)]) }
    var sets = [String: Int](), textures = [Int: Int]()
    var motionSets = [SceneKey: Int](), motions = [SceneChild<Int>: Int]()
    var auth3d = [String: Int](), aets = [String: Int](), scenes = [SceneChild<String>: Int]()
    var sprites = [SceneKey: Int](), images = [SceneChild<Int>: Int](), items = [String: Int]()
}

private extension SceneConversion {
    func allocate(_ keys: Set<SceneKey>, taken: [JSON]) throws -> [SceneKey] {
        func assign<T: Hashable>(_ kind: String, _ list: [T]) throws -> [T: Int] {
            if list.isEmpty { return [:] }
            let occupied = try taken.map { try $0[kind].items.map { try $0.integer } }
            let start = firstFit(occupied, from: sceneFirst[kind]!, count: list.count)
            if kind == "codes" { try require(start + list.count <= 36 * 36, noSceneCodes) }
            ids.ranges[kind] = .array([.int(start), .int(start + list.count)])
            var result = [T: Int]()
            for (i, key) in list.enumerated() { result[key] = start + i }
            return result
        }
        if !shared {
            var used = Set<Int>()
            for key in keys where key.kind != .motion {
                for m in key.name.matches(of: sceneCode) { used.insert(Int(m.1)!) }
            }
            let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ")
            codes = try assign("codes", used.sorted()).mapValues { "Q\(alphabet[$0 / 36])\(alphabet[$0 % 36])" }
        }
        let order = keys.sorted { byteOrder(label($0), label($1)) }
        var sets = [String](), textures = [Int](), seen = Set<Int>()
        var motionSets = [SceneKey](), motions = [SceneChild<Int>]()
        var auth3d = [String](), aets = [String](), scenes = [SceneChild<String>]()
        var sprites = [SceneKey](), images = [SceneChild<Int>](), items = [String]()
        for key in order {
            let name = key.name
            switch key.kind {
            case .set:
                sets.append(name)
                for id in models[name]!.textures where seen.insert(id).inserted { textures.append(id) }
            case .motions:
                motionSets.append(key)
                motions += source.motions[name]!.map { SceneChild(key, $0.id) }
            case .motion:
                motionSets.append(key)
                motions.append(SceneChild(key, 0))
            case .auth:
                try autoreleasepool {
                    let archive = try DeviceArchive(pack.read("auth_3d/\(name.lowercased()).farc"))
                    let members = Set(archive.names.map { $0.lowercased() })
                    auth3d += source.auth[name]!.filter { members.contains($0.lowercased() + ".a3da") }
                }
            case .aet, .back:
                let number: Int
                if key.kind == .aet {
                    let aet = source.aet[name]!
                    number = aet.group.sprites
                    aets.append(name)
                    scenes += aet.scenes.map { SceneChild(key, $0.name) }
                } else {
                    number = source.back[name]!
                }
                sprites.append(key)
                images += source.sheets[number]!.images.map { SceneChild(key, $0.id) }
            case .item:
                items.append(name)
            case .stage:
                break
            }
        }
        ids.sets = try assign("sets", sets)
        ids.textures = try assign("textures", textures)
        ids.motionSets = try assign("motionSets", motionSets)
        ids.motions = try assign("motions", motions)
        ids.auth3d = try assign("auth3d", auth3d)
        ids.aets = try assign("aets", aets)
        ids.scenes = try assign("scenes", scenes)
        ids.sprites = try assign("sprites", sprites)
        ids.images = try assign("images", images)
        ids.items = try assign("items", items)
        return order
    }
}

private typealias SceneRow = (files: [String], row: JSON)

private extension SceneConversion {
    func write(_ key: SceneKey) throws -> SceneRow {
        switch key.kind {
        case .set: return try writeModel(key)
        case .stage: return try writeStage(key)
        case .auth: return try writeAuth(key)
        case .motions, .motion: return try writeMotion(key)
        case .back, .aet: return try writeSheet(key)
        case .item:
            var row = source.item[key.name]!
            for (field, value) in row where field.hasPrefix("objname") && source.object[value] != nil {
                row[field] = code(value)
            }
            row["uid"] = String(ids.items[key.name]!)
            return ([], ["row": .fields(row)])
        }
    }

    func writeModel(_ key: SceneKey) throws -> SceneRow {
        let name = key.name, model = models[name]!, row = source.sets[name]!
        let file = row.archive.lowercased(), archive = try DeviceArchive(pack.read("objset/" + file))
        var seen = Set<Int>()
        let textures = model.textures.filter { seen.insert($0).inserted }.map { JSON.int(ids.textures[$0]!) }
        let members = try archive.names.enumerated().map { i, member -> (String, [Data]) in
            if member != row.object { return (code(member), [try archive.data(i)]) }
            var body = try recode(archive.data(i))
            for at in model.spots {
                let old = try body.word(at)
                if seen.contains(old) { body.put(at, [ids.textures[old]!]) }
            }
            return (code(member), [body])
        }
        let path = "objset/" + code(file)
        try output.put(path, members, compressed: true)
        let meshes = source.meshes[row.id, default: []].map { JSON.array([.int($0.id), .string(code($0.name))]) }
        return ([path], [
            "set": .array([.int(ids.sets[name]!), .string(title(key)), .string(code(row.object)),
                           .string(code(row.texture)), .string(code(file))]),
            "meshes": .array(meshes), "textures": .array(textures),
        ])
    }

    func writeStage(_ key: SceneKey) throws -> SceneRow {
        let row = source.stage[key.name]!, stem = key.name.dropFirst(3).lowercased()
        var raw = row.raw.map(Int.init)
        raw[2] = ids.sets[source.setName[raw[2]]!]!
        for i in 3...8 where raw[i] != -1 {
            if let group = source.setName[(raw[i] & 0xffffffff) >> 16] {
                raw[i] = ids.sets[group]! << 16 | raw[i] & 0xffff
            }
        }
        for i in [9, 10, 11, 14, 15] { raw[i] = ids.textures[raw[i] & 0xffffffff] ?? raw[i] }
        for i in [0, 1, 16, 19, 20] { raw[i] = 0 }
        let uids = row.uids.compactMap { source.uidName[$0].flatMap { ids.auth3d[$0] } }
        var paths = [String]()
        for path in pack.keys {
            let light = path.hasSuffix("_\(stem).txt") && path.dropLast(stem.count + 5)
                .wholeMatch(of: #/light_param\/(light|glow|fog|face|wind|chara|ibl)/#) != nil
            let stage = ["_\(stem).txt", "_stg\(stem).txt"].contains { suffix in
                path.hasSuffix(suffix) && path.dropLast(suffix.count).wholeMatch(of: #/stage_param\/[a-z_]+/#) != nil
            }
            if light || stage || path == "ibl/\(stem).ibl" {
                let target = code(path)
                try output.put(target, pack.read(path))
                paths.append(target)
            }
        }
        func hex(_ bytes: Data) -> JSON { .string(bytes.map { String(format: "%02x", $0) }.joined()) }
        return (paths, [
            "name": .string(title(key)), "auth": .string(code(row.auth)),
            "collision": row.collision.map(JSON.string) ?? .null, "raw": .array(raw.map(JSON.int)),
            "effects": hex(row.effects), "reflect": hex(row.reflect), "refract": hex(row.refract),
            "uids": .array(uids.map(JSON.int)),
        ])
    }

    func writeAuth(_ key: SceneKey) throws -> SceneRow {
        let name = key.name, target = title(key)
        let archive = try DeviceArchive(pack.read("auth_3d/\(name.lowercased()).farc"))
        func slot(_ value: String) -> String {
            slots[key] != nil && value.uppercased().hasPrefix(name) ? target + value.dropFirst(name.count) : code(value)
        }
        var uids = [String: String](), rows = [JSON]()
        for uid in source.auth[name]! {
            if let id = ids.auth3d[uid] {
                uids[uid.lowercased() + ".a3da"] = uid + ".a3da"
                rows.append(.array([.string(slot(uid)), .int(id), .int(source.auth3d[uid]!.size)]))
            }
        }
        let members = try archive.names.enumerated().map { i, member in
            (slot(uids[member.lowercased()] ?? member), [try recode(archive.data(i))])
        }
        let path = "auth_3d/\(target).farc"
        try output.put(path, members, compressed: false)
        return ([path], ["category": .string(target), "uids": .array(rows)])
    }
}

private extension SceneConversion {
    func writeMotion(_ key: SceneKey) throws -> SceneRow {
        let name = key.name, group = key.kind == .motions ? name : source.motion[name]!
        let number = ids.motionSets[key]!, rows = source.motions[group]!
        let target = key.kind == .motions ? title(key) : "PVM\(number)"
        let archive = try DeviceArchive(pack.read("rob/mot_\(group.lowercased()).farc"))
        // Motion groups rewrite the header, so take a writable copy of the mapped file.
        var head = try pack.read("rob/mothead_\(group.lowercased()).bin").withUnsafeBytes { Data($0) }
        let members: [(String, [Data])], motions: [JSON]
        if key.kind == .motions {
            let first = ids.motions[SceneChild(key, rows[0].id)]!
            members = try archive.names.enumerated().map { (code($0.element), [try archive.data($0.offset)]) }
            if !head.isEmpty {
                _ = try head.part(32, 12)
                head.put(32, [number, first, first + rows.count - 1])
            }
            motions = rows.enumerated().map { .array([.int(first + $0.offset), .string(code($0.element.name))]) }
        } else {
            let fresh = ids.motions[SceneChild(key, 0)]!, index = rows.firstIndex { $0.name == name }!
            let body = try archive.member("mot_\(group).bin")
            members = [("mot_\(target).bin", [try cutMotion(body, index: index)])]
            if !head.isEmpty {
                head = try cutHead(head, motion: rows[index].id, group: number, number: fresh)
            }
            motions = [.array([.int(fresh), .string(name)])]
        }
        var paths = ["rob/mot_\(target).farc"]
        try output.put(paths[0], members, compressed: true)
        if !head.isEmpty {
            paths.append("rob/mothead_\(target).bin")
            try output.put(paths[1], head)
        }
        return (paths, ["group": .array([.int(number), .string(target)]), "motions": .array(motions)])
    }

    func writeSheet(_ key: SceneKey) throws -> SceneRow {
        let name = key.name, target = title(key)
        let number = key.kind == .aet ? source.aet[name]!.group.sprites : source.back[name]!
        let sheet = source.sheets[number]!, file = sheet.group.file.lowercased(), path = sceneSheet(file)
        let archive = try DeviceArchive(pack.read(path))
        let members = try archive.names.enumerated().map { (code($0.element), [try archive.data($0.offset)]) }
        try output.put(code(path), members, compressed: true)
        func label(_ value: String) -> String {
            if key.kind == .aet && target.hasPrefix("AET_GAM_EFF") {
                return code(value.replacing(name.dropFirst(8), with: target.dropFirst(8), maxReplacements: 1))
            }
            return code(value)
        }
        let images = sheet.images.map { image in
            JSON.array([.int(ids.images[SceneChild(key, image.id)]!), .string(code(image.name)),
                        .int(image.info & 0x10007fff)])
        }
        let row: JSON = [
            "sheet": .array([.int(ids.sprites[key]!), .string(label(sheet.group.name)), .string(code(file))]),
            "images": .array(images),
        ]
        if key.kind == .back { return ([code(path)], row) }
        let aet = source.aet[name]!, movie = aet.group.file.lowercased()
        // The image IDs must be patched in writable storage, not in the read-only mapping.
        var body = try pack.read("2d/" + movie).withUnsafeBytes { Data($0) }
        for at in try aetSpots(body) {
            let old = try body.word(at)
            if let fresh = ids.images[SceneChild(key, old)] { body.put(at, [fresh]) }
        }
        let moviePath = "2d/" + code(movie)
        try output.put(moviePath, body)
        let scenes = aet.scenes.map { scene in
            JSON.array([.int(ids.scenes[SceneChild(key, scene.name)]!), .string(label(scene.name)),
                        .int(scene.info & 0xffff)])
        }
        return try ([code(path), moviePath], row.merging([
            "aet": .array([.int(ids.aets[name]!), .string(target), .string(code(movie))]), "scenes": .array(scenes),
        ]))
    }
}

private struct SceneManifest {
    var assets = [String: JSON](), table = [String: JSON](), names = SongFields(), textures = SongFields()
    var songs = [String: JSON](), rows = [String: JSON]()
    var numbers = SceneNumbers().ranges, files = [String: JSON]()

    mutating func refuse(_ song: SceneSong, _ reason: String) {
        songs[song.id] = [
            "assets": .array([]), "files": .array([]), "may": .array([]), "must": .array([]),
            "notes": .array([]), "refused": .string(reason),
        ]
    }

    func save(_ out: URL) throws -> (part: JSON, rows: JSON, counts: [(SceneKind, Int)]) {
        let data: JSON = [
            "assets": .object(table.map { ($0.key, $0.value) }), "songs": .object(rows.map { ($0.key, $0.value) }),
            "textures": .fields(textures),
        ]
        // The library compares packs by part.json, so a change that only touches the rows must show here.
        let part: JSON = [
            "format": .string("pjdios-device-scenes-part/1"), "numbers": .object(numbers.map { ($0.key, $0.value) }),
            "assets": .object(assets.map { ($0.key, $0.value) }), "names": .fields(names),
            "songs": .object(songs.map { ($0.key, $0.value) }), "files": .object(files.map { ($0.key, $0.value) }),
            "rows": .string(sha256(try data.stored)),
        ]
        try part.save(out.appendingPathComponent("part.json").path)
        try data.save(out.appendingPathComponent("rows.json").path)
        let kinds: [SceneKind] = [.motion, .stage, .aet, .item, .back]
        return (part, data, kinds.map { kind in
            (kind, assets.keys.filter { $0.hasPrefix(kind.rawValue + ":") }.count)
        })
    }
}

private extension SceneConversion {
    func convert(_ songs: [SceneSong], taken: [JSON], step: DeviceStep) throws -> SceneManifest {
        var result = SceneManifest(), keys = Set<SceneKey>(), plans = [(SceneSong, Set<SceneKey>)]()
        var bare = [String: [String]]()
        if shared {
            bare = try source.bare(pack, facts: facts)
            keys = try closure(publicRoots())
        } else {
            for song in songs.sorted(by: { $0.original < $1.original }) {
                do {
                    let reach = try closure(plan(song).roots)
                    keys.formUnion(reach)
                    plans.append((song, reach))
                } catch let error as ModKitError where error.message == "已取消" {
                    throw error
                } catch {
                    let reason = importReason(error)
                    let message = reason.hasSuffix(" 里缺文件") ? reason : "场景素材转不了：" + reason
                    result.refuse(song, message)
                }
            }
        }
        let order = try allocate(keys, taken: taken)
        result.numbers = ids.ranges
        for (old, fresh) in ids.textures {
            result.textures[String(fresh)] = source.textures[old].map(code) ?? "PVM_TEX_\(fresh)"
        }
        var paths = [SceneKey: [String]](), sizes = [String: Int](), bytes = 0, done = 0
        func recordAsset(_ name: String, _ needs: [String], _ row: SceneRow, from start: Int) throws {
            result.assets[name] = ["needs": .strings(needs), "files": .strings(row.files.sorted(by: byteOrder))]
            result.table[name] = row.row
            for (path, entry) in output.files.dropFirst(start) {
                let size = try entry["bytes"].integer
                sizes[path] = size
                bytes += size
            }
            done += 1
            try step("场景", done, order.count + bare.count, bytes)
        }
        for key in order {
            try autoreleasepool {
                let start = output.files.count
                let row = try write(key)
                paths[key] = row.files
                try recordAsset(label(key), cache[key]!.map(label).sorted(by: byteOrder), row, from: start)
            }
        }
        for name in bare.keys.sorted(by: byteOrder) {
            try autoreleasepool {
                let start = output.files.count
                for path in bare[name]! { try output.put(path, pack.read(path)) }
                try recordAsset("aet:" + name, [], (bare[name]!, [:]), from: start)
            }
        }
        if shared {
            for (name, row) in source.auth3d where keys.contains(SceneKey(.auth, row.category)) {
                result.names["auth3d:" + name] = "auth:" + row.category
            }
            for (name, group) in source.object where keys.contains(SceneKey(.set, group)) {
                result.names["object:" + name] = "set:" + group
            }
        }
        for (song, reach) in plans {
            try autoreleasepool {
                let size = reach.reduce(0) { total, key in total + paths[key]!.reduce(0) { $0 + sizes[$1]! } }
                try writeSong(plan(song), size: size, to: &result)
            }
        }
        result.files = Dictionary(output.files, uniquingKeysWith: { _, b in b })
        return result
    }

    func writeSong(_ plan: ScenePlan, size: Int, to result: inout SceneManifest) throws {
        let song = plan.song
        var db = plan.db
        let all = db.merging(plan.field) { _, b in b }
        var stages = Set<String>(), effects = Set<String>()
        for (key, value) in all {
            if key.wholeMatch(of: #/field\.\d+\.(ex_)?stage/#) != nil { stages.insert(value) }
            if key.wholeMatch(of: #/field\.\d+\.((ex_)?auth_3d(_list\.\d+)?|light)/#) != nil {
                effects.insert(value)
            }
        }
        if size > 220_000_000 { return result.refuse(song, "素材有 \(size / 1_000_000) MB，超过 220 MB") }
        if stages.count > 37 { return result.refuse(song, "用了 \(stages.count) 个舞台，超过 37 个") }
        if effects.count > 256 { return result.refuse(song, "用了 \(effects.count) 个特效，超过 256 个") }
        if db["edit"] != nil { db["use_osage_play_data"] = "false" }
        let old = String(format: "%03d", song.original), slot = String(format: "%03d", song.slot)
        var wanted = song.charts.map { chart in
            (chart.source, String(chart.name.trimmingPrefix("rom/").dropLast(4)) + "_3d.dsc")
        }
        wanted.append(("add_param/pv_\(old).adp", "add_param/pv_\(slot).adp"))
        for name in ["bloom", "cc", "chara_light", "dof", "stage_light"] {
            wanted.append(("pv_param/pv\(old)/\(name).txt", "pv_param/pv\(slot)/\(name).txt"))
        }
        for (key, value) in db {
            if key.wholeMatch(of: #/stage_param\.\d+\.collision_file/#) != nil {
                wanted.append(("stage_param/" + value, "stage_param/" + value))
            }
            if key.wholeMatch(of: #/stage_param\.\d+\.wind_file/#) != nil {
                let path = String(value.trimmingPrefix("rom/")) + ".txt"
                wanted.append((path, path))
            }
        }
        var paths = Set<String>()
        for (source, target) in wanted where pack.files[source] != nil {
            try output.put(target, pack.read(source))
            paths.insert(target)
        }
        result.songs[song.id] = [
            "assets": .strings(plan.roots.map(label).sorted(by: byteOrder)),
            "files": .strings(paths.sorted(by: byteOrder)),
            "may": .strings(plan.may.sorted(by: byteOrder)), "must": .strings(plan.must.sorted(by: byteOrder)),
            "notes": .strings(song.notes(pack)), "refused": .null,
        ]
        result.rows[song.id] = ["db": .fields(db), "field": .fields(plan.field)]
    }
}
