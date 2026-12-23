import Foundation

let moduleMapping = Dictionary(uniqueKeysWithValues: try! tables["MAPPING"].pairs.map {
    ($0.0, try $0.1.items.map { try $0.integer })
})

func decimalCostume(_ text: String) -> Int? {
    var digits = ""
    for scalar in text.unicodeScalars {
        guard scalar.properties.numericType == .decimal else { return nil }
        digits += String(Int(scalar.properties.numericValue!))
    }
    return Int(digits)
}

package func costumeBindings(_ entries: Properties, source: String,
                             imported: (_ role: String, _ costume: Int, _ location: String) throws -> JSON? = {
                                 _, _, _ in nil
                             }) throws -> JSON {
    let song = Dictionary(uniqueKeysWithValues: entries)
    var refs = [(String,JSON)]()
    for (key, value) in entries where key.hasSuffix(".costume") || key.hasSuffix(".pv_costume") {
        let actor = String(key[..<key.lastIndex(of: ".")!])
        let role = song[actor + ".chara"] ?? "None"
        let location = "\(source) \(key) (\(role) COS \(value))"
        let forced = key.hasSuffix(".costume")
        if forced {
            try require(song[actor + ".pv_costume"] == value, "\(location) 与 pv_costume 不一致")
        }
        if let ids = moduleMapping[role], value == String(ids[0]) || value == String(ids[1]) {
            refs.append((key, ["character": .string(role), "source": .int(Int(value)!),
                               "costume": .int(ids[1]), "originalModule": .int(ids[2]), "module": .int(ids[3])]))
        } else {
            let number = decimalCostume(value)
            if let number, let binding = try imported(role, number, location) {
                refs.append((key, binding))
            } else {
                try require(!forced && (number ?? 500) <= 499, "\(location) 没有可用的衣装映射")
            }
        }
    }
    return .object(refs)
}

extension JSON {
    package var costumes: [String:Int] {
        get throws {
            try Dictionary(uniqueKeysWithValues: pairs.map { ($0.0, try $0.1["costume"].integer) })
        }
    }
}

private func combineSprites(_ current: Data, _ pilot: Data) throws -> Data {
    var merged = try SpriteDB(current)
    let chosen = try SpriteDB(pilot)
    let count = previewGroups.count
    try require(merged.groups.starts(with: chosen.groups.dropLast(count))
                && merged.rows.map(\.info).starts(with: chosen.rows.dropLast(2 * count).map(\.info)),
                "different base sprite databases")
    let setID = merged.groups.map(\.id).max()! + 1
    guard let lastRow = merged.rows.map(\.id).max() else { throw ModKitError("empty sprite rows") }
    var rowID = lastRow + 1
    let tail = Array(chosen.rows.suffix(2 * count))
    for (i, group) in chosen.groups.suffix(count).enumerated() {
        let dst = merged.groups.count
        try require(dst < 4096, "out of 12-bit sprite set slots")
        merged.groups.append(SpriteGroup(setID+i, group.name, group.file, dst))
        for row in tail.dropFirst(i*2).prefix(2) {
            try require((row.info >> 16) & 4095 == group.index, "preview set mismatch")
            merged.rows.append(SpriteRow(rowID, row.name, (row.info & 0xf000ffff) | (dst << 16)))
            rowID += 1
        }
    }
    let output = try merged.serialized()
    try require(SpriteDB(output) == merged, "merged sprite records changed")
    return output
}

package func moduleAssets(_ ready: URL, current: Data, expected: String) throws -> [String:Data] {
    let spec = try JSON.read(ready.appendingPathComponent("pack.json").path)
    let names = moduleFiles.union([spritePath])
    try require(fingerprint(spec) == expected && spec["purpose"].text == moduleFeature
                && spec["format"].text == "a1-asset-pack/1" && Set(spec["files"].pairs.map(\.0)) == names
                && Set(inventory(ready.path)) == names.union(["pack.json"]), "wrong Module asset selection")
    var out = [String:Data]()
    for (name, sha) in try spec["files"].pairs {
        let bytes = try Data(contentsOf: ready.appendingPathComponent(name))
        try require(sha256(bytes) == sha.text, "changed Module asset \(name)")
        out[name] = bytes
    }
    out[spritePath] = try combineSprites(current, out[spritePath]!)
    try verifyModuleTables(out)
    return out
}

private func findID(_ table: Properties, _ prefix: String, _ number: Int) throws -> SongFields {
    let found = propertyRows(table, prefix, "id").filter { Int($0.1) == number }
    try require(found.count == 1, "\(prefix): number \(number) absent or ambiguous")
    return Dictionary(uniqueKeysWithValues: propertyRecord(table, prefix, found[0].0))
}

package func verifyModuleTables(_ files: [String:Data]) throws {
    func file(_ name: String) throws -> Data {
        guard let data = files[name] else { throw ModKitError("missing \(name)") }
        return data
    }
    func members(_ name: String) throws -> [String:Data] {
        try Dictionary(uniqueKeysWithValues: readFarc(file(switchRoot + name)).map { ($0.0, $0.1!) })
    }
    let parts = try members("chritm_prop.farc")
    guard let menu = try members("gm_module_tbl.farc")["gm_module_id.bin"],
          let item = try members("gm_customize_item_tbl.farc")["gm_customize_item_id.bin"] else {
        throw ModKitError("missing module menu or customization table")
    }
    let menus = try properties(menu), custom = try properties(item)
    var labels = [Int:String]()
    for (role, ids) in moduleMapping {
        let definition = try moduleTables["CHARACTERS"][role].strings
        let entry = try findID(menus, "module", ids[3])
        try require(entry["chara"] == definition[0] && entry["cos"] == String(format: "COS_%03d", ids[1]), "wrong role or COS")
        guard let name = entry["name"], let member = parts[definition[1]] else { throw ModKitError("missing \(role) name or items") }
        labels[220 + ids[3]] = name
        let costume = try costumeData(properties(member), ids[1] - 1)
        try require(costume.first?["items"].items.count == moduleTables["ITEMS"][role].integer, "missing costume items")
    }
    let number = try moduleTables["HAIR"].integer, hair = try findID(custom, "cstm_item", number)
    try require(hair["chara"] == "NERU" && hair["obj_id"] == "18500"
                && hair["bind_module"] == String(moduleMapping["NER"]![3]), "orphan customization")
    guard let hairName = hair["name"] else { throw ModKitError("missing customization name") }
    labels[881 + number] = hairName
    for path in try moduleTables["STRINGS"].strings {
        let blob = try file(path)
        for (index, name) in labels {
            let expected = index == 991 && !path.contains("/jp/") ? "Mikudayo" : name
            let start = try blob.word(index * 4)
            guard start < blob.count, let end = blob[start...].firstIndex(of: 0),
                  blob[start..<end].elementsEqual(expected.utf8) else { throw ModKitError("name binding changed") }
        }
    }
    let db = try SpriteDB(file(spritePath))
    let sprites = Dictionary(uniqueKeysWithValues: db.rows.map { ($0.name, $0.info) })
    for preview in previewGroups {
        let slug = preview[1], name = "SPR_" + slug.uppercased()
        let (member, _) = try farcUnpack(file(switchRoot + "2d/spr_" + slug + ".farc"))
        guard let group = db.groups.first(where: { $0.name == name }), group.file == member,
              sprites[name + "_" + preview[2]] == group.index << 16,
              sprites["SPRTEX_" + slug.uppercased() + "_MERGE_BC5COMP_0"] == (group.index | 4096) << 16 else {
            throw ModKitError("wrong preview binding")
        }
    }
}

extension MergeInputs {
    func costumes(_ rom: URL, assets: [String:Data]) throws -> [String:Set<Int>] {
        let path = switchRoot + "chritm_prop.farc"
        let sources = try [
            assets[path] ?? Data(contentsOf: rom.appendingPathComponent(path)),
            Data(contentsOf: self.rom.appendingPathComponent("rom_ps4_patch/rom/chritm_prop.farc")),
            Data(contentsOf: self.rom.appendingPathComponent("rom_ps4_dlc/rom/mdata_chritm_prop.farc")),
        ]
        var known = [String:Set<Int>]()
        for source in sources {
            for (name, blob) in try readFarc(source) where name.hasSuffix("itm_tbl.txt") {
                let role = String(name.prefix(3)).uppercased()
                for (_, value) in try propertyRows(properties(blob!), "cos", "id") {
                    guard let id = Int(value) else { throw ModKitError("\(name): invalid COS \(value)") }
                    known[role, default: []].insert(id+1)
                }
            }
        }
        return known
    }
}
