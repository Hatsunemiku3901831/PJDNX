import Foundation

private let scenePrefixes = [
    "", "mdata_", "end_", "patch_", "patch2_", "dlc_patch_", "dlc1_", "dlc2A_", "dlc2B_",
    "dlc3A_", "dlc3B_", "dlc4_", "privilege_",
] + (7...19).map { "dlc\($0)_" }

extension MergeInputs {
    func deviceScenes() throws -> JSON {
        let (files, _) = try gameFiles([rom] + dlc.values)
        func versions(_ path: String, _ visit: (Data) throws -> Void) throws {
            let name = path.split(separator: "/").last!
            let folder = String(path.dropLast(name.count))
            for prefix in scenePrefixes {
                if let file = files[(folder + prefix + name).lowercased()] {
                    try autoreleasepool { try visit(Data(contentsOf: file.url, options: .alwaysMapped)) }
                }
            }
        }

        var sets = [Int: ObjectSet]()
        try versions("objset/obj_db.bin") { bytes in
            for set in try ObjectDB(bytes).sets { sets[set.id] = set }
        }
        let live = Set(sets.values.filter { files["objset/" + $0.archive.lowercased()] != nil }.map(\.id))
        var stages = Set<String>()
        try versions("stage_data.bin") { bytes in
            for stage in try stageRows(bytes) where live.contains(Int(stage.raw[2])) {
                stages.insert(stage.name)
            }
        }

        var bones = [String](), motions = Set<String>()
        try versions("rob/mot_db.farc") { bytes in
            let db = try MotionDB(DeviceArchive(bytes).member("mot_db.bin"))
            bones = db.bones
            for group in db.groups where files["rob/mot_\(group.name).farc".lowercased()] != nil {
                motions.formUnion(group.motions.map(\.name))
            }
        }
        var auth = Set<String>()
        try versions("auth_3d/auth_3d_db.bin") { bytes in
            for (name, uid) in try sceneUIDs(bytes) where files["auth_3d/\(uid.category).farc".lowercased()] != nil {
                auth.insert(name)
            }
        }

        var sprites = [Int: (file: String, images: [Int])](), backs = Set<String>()
        try versions("2d/spr_db.bin") { bytes in
            let db = try spriteTable(bytes)
            var images = [Int: [Int]]()
            for row in db.rows { images[row.info >> 16 & 0xfff, default: []].append(row.id) }
            for group in db.groups {
                sprites[group.id] = (group.file, images[group.index, default: []])
                if group.name.hasPrefix("SPR_EDIT_"), files[sheetArchive(group.file)] != nil {
                    backs.insert(group.name)
                }
            }
        }
        var aets = Set<String>(), empty = [String: JSON]()
        try versions("2d/aet_db.bin") { bytes in
            for group in try AetDB(bytes).groups {
                let (file, images) = sprites[group.sprites] ?? ("", [])
                if files["2d/" + group.file.lowercased()] != nil, files[sheetArchive(file)] != nil {
                    aets.insert(group.name)
                } else if group.name.wholeMatch(of: #/AET_GAM_EFF\d{3}/#) != nil {
                    empty[group.name] = .array(images.sorted().map(JSON.int))
                }
            }
        }
        var items = Set<String>()
        try versions("hand_item_data.txt") { bytes in
            for (i, row) in try propertyGroup(looseProperties(bytes), "data") {
                guard let name = row["item_str"] else { throw ModKitError("hand_item_data.txt: data.\(i).item_str") }
                items.insert(name)
            }
        }
        func sortedNames(_ set: Set<String>) -> JSON {
            .strings(set.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
        }
        return [
            "format": .string("pjdios-device-scenes/1"), "bones": .strings(bones),
            "empty": .object(empty.map { ($0.key, $0.value) }), "stages": sortedNames(stages),
            "motions": sortedNames(motions), "auth3d": sortedNames(auth), "aets": sortedNames(aets),
            "items": sortedNames(items), "backs": sortedNames(backs),
        ]
    }
}

private func sheetArchive(_ name: String) -> String {
    let file = name.lowercased()
    return "2d/" + (file.hasSuffix(".bin") ? String(file.dropLast(4)) : file) + ".farc"
}

enum SceneKind: String {
    case stage, motion, auth3d, aet, item, back, object
}

struct SceneFacts {
    let bones: [String]
    let empty: [String: Set<Int>]
    let names: [SceneKind: Set<String>]
    let items: [String: Set<Int>]

    init(_ files: URL, _ facts: DeviceFacts) throws {
        let doc = try JSON.read(files.appendingPathComponent("scenes.json").path)
        bones = try doc["bones"].strings
        let entries = try Dictionary(doc["empty"].pairs, uniquingKeysWith: { _, b in b })
        empty = try entries.mapValues { try Set($0.items.map { try $0.integer }) }
        var objects = Set<String>()
        for group in facts.groups.values where facts.paths["objset/" + group.archive.lowercased()] != nil {
            objects.formUnion(group.meshes.map(\.name))
        }
        names = try [
            .stage: Set(doc["stages"].strings), .motion: Set(doc["motions"].strings),
            .auth3d: Set(doc["auth3d"].strings), .aet: Set(doc["aets"].strings),
            .item: Set(doc["items"].strings), .back: Set(doc["backs"].strings), .object: objects,
        ]
        items = facts.items
    }
}
