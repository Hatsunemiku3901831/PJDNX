import Foundation

func convertCostumes(_ pack: DevicePackFiles, facts: DeviceFacts, glyphs: Glyphs, out: URL, ledger: JSON,
                     live: Set<String>, taken: JSON, others: JSON,
                     step: DeviceStep = { _, _, _, _ in }) throws -> (answer: JSON, part: JSON?) {
    let owners = try Dictionary(others.pairs.map { (Data($0.utf8), try $1.text) }, uniquingKeysWith: { a, _ in a })
    let book = try CostumeLedger(ledger, live: live.union([pack.id]))
    var job = CostumeConversion(pack: pack, facts: facts, others: owners, ledger: book, output: DeviceOutput(root: out))
    var units = try job.read()
    try job.check(&units, step: step)
    let part = try job.write(&units, glyphs: glyphs, taken: taken, step: step)
    return (["costumes": .array(units.filter { $0.kind == 1 }.map(\.line)),
             "items": .array(units.filter { $0.kind == 2 }.map(\.line)), "ledger": job.ledger.doc], part)
}

package func convertCostumes(base: URL, folder: URL, out: URL, ledger: JSON, live: [String],
                             taken: JSON, others: JSON) throws -> JSON {
    let (config, roots) = try sources(folder)
    let pack = try DevicePackFiles(folder, config: config, roots: roots)
    let facts = try DeviceFacts(base.appendingPathComponent("files"))
    let glyphs = try DeviceBase(base).inputs.chineseFont().tables[18]!
    let result = try convertCostumes(pack, facts: facts, glyphs: glyphs, out: out, ledger: ledger,
                                     live: Set(live), taken: taken, others: others)
    try result.part?.save(out.appendingPathComponent("part.json").path)
    return result.answer
}

private struct CostumeLedger {
    var rows = [String: [String: Int]]()
    let live: Set<String>

    init(_ doc: JSON, live: Set<String>) throws {
        self.live = live
        for key in ["modules", "customs", "cos"] {
            let pairs = try doc.get(key)?.pairs ?? []
            rows[key] = try Dictionary(pairs.map { ($0, try $1.integer) }, uniquingKeysWith: { a, _ in a })
        }
    }

    mutating func take(_ part: String, _ key: String, _ free: [Int], _ reason: String) throws -> Int {
        if let id = rows[part]![key] { return id }
        let role = part == "cos" ? key.split(separator: "/")[1] : nil
        let taken = rows[part]!.filter { role == nil || $0.key.split(separator: "/")[1] == role }
        let used = Set(taken.values)
        let id: Int
        if let next = free.first(where: { !used.contains($0) }) {
            id = next
        } else {
            let gone = taken.filter { !live.contains(String($0.key.prefix { $0 != "/" })) }
            guard let old = gone.min(by: { $0.value < $1.value }) else { throw ModKitError(reason) }
            rows[part]!.removeValue(forKey: old.key)
            id = old.value
        }
        rows[part]![key] = id
        return id
    }

    var doc: JSON {
        .object([("format", .string("pjdios-device-costume-ledger/1"))] + rows.map { key, entries in
            (key, .object(entries.map { ($0.key, .int($0.value)) }))
        })
    }
}

private struct CostumeUnit {
    let kind: Int, source: Int, row: SongFields
    var names = [String](), notes = [String]()
    var reason: String?
    var id = 0, cos = 0, sourceCos = 0, bind = -1
    var role = "", numbers = [Int]()
    var items = [String: [Int: Int]](), groups = Set<Data>()

    var line: JSON {
        var fields: [(String, JSON)] = [("source", .int(source)), ("title", .string(names[0])),
                                        ("character", .string(row["chara"] ?? ""))]
        if kind == 2 { fields.append(("parts", .string(row["parts"] ?? ""))) }
        if let reason { return .object(fields + [("status", .string("rejected")), ("reason", .string(reason))]) }
        if kind == 1 { fields += [("cos", .int(cos)), ("sourceCos", .int(sourceCos))] }
        return .object(fields + [("status", .string("ok")), ("id", .int(id)), ("notes", .strings(notes))])
    }
}

private func field(_ row: SongFields, _ key: String, default missing: String? = nil) throws -> String {
    guard let value = row[key] ?? missing else { throw ModKitError("缺少字段 \(key)") }
    return value
}

private func number(_ row: SongFields, _ key: String, default missing: String? = nil) throws -> Int {
    let value = try field(row, key, default: missing)
    let digits = key == "cos" && value.hasPrefix("COS_") ? value.dropFirst(4) : value[...]
    guard let n = Int(digits) else { throw ModKitError("\(key) 不是数字：\(value)") }
    return n
}

private func ordered(_ table: SongFields, _ group: String) -> [SongFields] {
    propertyGroup(table, group).sorted { $0.key < $1.key }.map(\.value)
}

private func costumeRole(_ chara: String) throws -> String {
    guard let role = deviceRoles.first(where: { $0.chara.utf8.elementsEqual(chara.utf8) }) else {
        throw ModKitError("日版没有角色 \(chara)")
    }
    return role.table
}

private let defaultFace = #/^F_DIVA_[A-Z]{3}000_/#

private struct CostumeConversion {
    let pack: DevicePackFiles, facts: DeviceFacts, others: [Data: String]
    var ledger: CostumeLedger, output: DeviceOutput
    var cos = [String: [Int: SongFields]](), items = [String: [Int: SongFields]]()
    var sets = [Data: ObjectSet](), order = [Data](), meshes = [ObjectMesh](), labels = [TextureRow]()
    var categories = [Data: SongFields](), osage = [SongFields]()
    var heads = [Data: (ids: [Int], outlines: [TextureOutline])](), failures = [Data: String]()

    mutating func read() throws -> [CostumeUnit] {
        func table(_ path: String, _ parse: (Data) throws -> Void) throws {
            guard pack.files[path] != nil else { return }
            do { try autoreleasepool { try parse(pack.read(path)) } }
            catch { throw ModKitError("\(path)：\(importReason(error))") }
        }
        func keyed(_ fields: SongFields, _ group: String, _ key: String) throws -> [Int: SongFields] {
            let pairs = try ordered(fields, group).filter { $0[key] != nil }.map { (try number($0, key), $0) }
            return Dictionary(pairs, uniquingKeysWith: { a, _ in a })
        }

        var units = [CostumeUnit](), names: JSON = [:]
        for (kind, file, group) in [(1, "module", "module"), (2, "customize_item", "cstm_item")] {
            try table("mod_gm_\(file)_tbl.farc") { data in
                let archive = try DeviceArchive(data)
                let member = "gm_\(file)_id.bin".utf8
                guard let index = archive.names.lastIndex(where: { $0.utf8.elementsEqual(member) }) else { return }
                let rows = try ordered(looseProperties(archive.data(index)), group)
                units += try rows.filter { $0["id"] != nil }.map {
                    CostumeUnit(kind: kind, source: try number($0, "id"), row: $0)
                }.sorted { $0.source < $1.source }
            }
        }
        try table("mod_chritm_prop.farc") { data in
            let archive = try DeviceArchive(data)
            for (i, name) in archive.names.enumerated() {
                let role = name.hasSuffix("_tbl.txt") ? String(name.dropLast(8)) : name
                let fields = try looseProperties(archive.data(i))
                cos[role] = try keyed(fields, "cos", "id")
                items[role] = try keyed(fields, "item", "no")
            }
        }
        try table("objset/mod_obj_db.bin") { data in
            let db = try ObjectDB(data)
            meshes = db.meshes
            for set in db.sets {
                let key = Data(set.name.uppercased().utf8)
                if sets[key] != nil { continue }
                sets[key] = set
                order.append(key)
            }
        }
        try table("objset/mod_tex_db.bin") { labels = try textureRows($0) }
        try table("skin_param/mod_osage_setting.txt") { data in
            let fields = try looseProperties(data)
            for row in ordered(fields, "cat") { categories[Data(try field(row, "name").utf8)] = row }
            osage = ordered(fields, "obj")
            for row in osage {
                _ = try field(row, "name")
                _ = try field(row, "cat")
            }
        }
        try table("lang2/mod_str_array.toml") { names = try toml($0) }
        for i in units.indices {
            let sections = units[i].kind == 1 ? ["module"] : ["customize", "cstm_item"]
            let choices = packNames(names, sections, units[i].source, units[i].row["name"] ?? "")
            units[i].names = choices.isEmpty ? ["\(pack.title) \(units[i].source)"] : choices
        }
        return units
    }

    mutating func check(_ units: inout [CostumeUnit], step: DeviceStep) throws {
        var seen = [Int: Set<Int>](), passed = [Int: Int]()
        for i in units.indices {
            let kind = units[i].kind, source = units[i].source
            do {
                guard seen[kind, default: []].insert(source).inserted else {
                    throw ModKitError("\(kind == 1 ? "衣装" : "配饰")号 \(source) 重复")
                }
                if kind == 1 {
                    passed[source] = 0
                    try module(&units[i])
                    passed[source] = units[i].id
                } else {
                    try custom(&units[i], passed)
                }
            } catch { units[i].reason = importReason(error) }
            try step("检查", i + 1, units.count, 0)
        }
    }

    mutating func module(_ unit: inout CostumeUnit) throws {
        let chara = try field(unit.row, "chara"), role = try costumeRole(chara)
        unit.role = role
        unit.sourceCos = try number(unit.row, "cos")
        guard let data = cos[role]?[unit.sourceCos - 1] else {
            throw ModKitError("缺少衣装数据 COS_\(unit.sourceCos)")
        }
        for k in stride(from: 0, to: try number(data, "item.length"), by: 1) {
            let n = try number(data, "item.\(k)")
            try item(&unit, role, n)
            unit.numbers.append(n)
        }
        var trial = ledger
        let modules = (1...1023).filter { !facts.modules.contains($0) }
        let codes = (1...499).filter { !facts.cos[role]!.contains($0 - 1) }
        unit.id = try trial.take("modules", "\(pack.id)/\(unit.source)", modules, "衣装号已用完")
        unit.cos = try trial.take("cos", "\(pack.id)/\(chara)/\(unit.sourceCos)", codes,
                                  "\(chara) 的衣装数据号已用完")
        ledger = trial
    }

    mutating func custom(_ unit: inout CostumeUnit, _ passed: [Int: Int]) throws {
        let parts = try field(unit.row, "parts")
        let allowed = ["KAMI", "ZUJO", "FACE", "NECK", "BACK"]
        try require(allowed.contains { $0.utf8.elementsEqual(parts.utf8) }, "部位 \(parts) 不认识")
        let chara = try field(unit.row, "chara"), role = try costumeRole(chara == "ALL" ? "HAKU" : chara)
        unit.role = role
        let bind = try number(unit.row, "bind_module", default: "-1")
        if let target = passed[bind] {
            try require(target != 0, "所属的衣装没有通过")
            unit.bind = target
        } else if facts.modules.contains(bind) { unit.bind = bind }
        let n = try number(unit.row, "obj_id")
        unit.numbers = [n]
        if chara == "ALL" {
            let own = items.values.contains { $0[n] != nil }
            for (character, table) in deviceRoles {
                if own && items[table]?[n] == nil { throw ModKitError("缺少物品 \(n)（\(character)）") }
                try item(&unit, table, n)
            }
        } else { try item(&unit, role, n) }
        let free = (0...1535).filter { !facts.customs.contains($0) }
        unit.id = try ledger.take("customs", "\(pack.id)/\(unit.source)", free, "配饰号已用完")
    }

    mutating func item(_ unit: inout CostumeUnit, _ role: String, _ n: Int) throws {
        guard let row = items[role]?[n] else {
            try require(facts.items[role]!.contains(n), "缺少物品 \(n)")
            return
        }
        if unit.items[role]?[n] != nil { return }
        for k in stride(from: 0, to: try number(row, "objset.length", default: "0"), by: 1) {
            let name = try field(row, "objset.\(k)"), upper = name.uppercased(), key = Data(upper.utf8)
            if let set = sets[key] {
                try head(key, set)
                unit.groups.insert(key)
            } else if facts.groups[upper] == nil { throw ModKitError("缺少模型 \(name)") }
        }
        let origin = try number(row, "org_itm", default: "0")
        unit.items[role, default: [:]][n] = origin
        if origin != 0 { try item(&unit, role, origin) }
    }

    mutating func head(_ key: Data, _ set: ObjectSet) throws {
        if heads[key] != nil { return }
        if let reason = failures[key] { throw ModKitError(reason) }
        do {
            let path = "objset/" + set.archive.lowercased()
            if facts.groups[set.name.uppercased()] != nil || facts.paths[path] != nil {
                throw ModKitError("模型 \(set.name) 与日版同名")
            }
            if let owner = others[key] ?? others[Data(path.utf8)] {
                throw ModKitError("模型 \(set.name) 与《\(owner)》重名")
            }
            try require(pack.files[path] != nil, "缺少文件 objset/\(set.archive)")
            do {
                heads[key] = try autoreleasepool {
                    let (obj, tex) = try members(set)
                    let ids = try DeviceModel(obj).textures
                    return try (ids, DeviceTextures(tex).outlines)
                }
            } catch { throw ModKitError("模型 \(set.name)：\(importReason(error))") }
        } catch {
            failures[key] = importReason(error)
            throw error
        }
    }

    func members(_ set: ObjectSet) throws -> (Data, Data) {
        let archive = try DeviceArchive(pack.read("objset/" + set.archive.lowercased()))
        return try (archive.member(set.object), archive.member(set.texture))
    }

    mutating func write(_ units: inout [CostumeUnit], glyphs: Glyphs, taken: JSON, step: DeviceStep) throws -> JSON? {
        let good = units.indices.filter { units[$0].reason == nil }
        if good.isEmpty { return nil }
        var used = [String: [Int: Int]](), groups = Set<Data>()
        for i in good {
            for (role, ids) in units[i].items { used[role, default: [:]].merge(ids) { a, _ in a } }
            groups.formUnion(units[i].groups)
        }
        let numbers = Set(used.values.flatMap(\.keys)).sorted(), keys = order.filter(groups.contains)
        let own = Set(labels.map(\.id))
        var seen = Set<Int>()
        let old = keys.flatMap { heads[$0]!.ids }.filter {
            (own.contains($0) || !facts.textures.contains($0)) && seen.insert($0).inserted
        }
        func range(_ key: String, _ count: Int) throws -> Range<Int> {
            let ranges = try taken[key].items.map { try $0.items.map { try $0.integer } }
            let first = firstFit(ranges, from: firstNumbers[key]!, count: count)
            return first..<(first + count)
        }
        let itemIDs = try range("items", numbers.count), setIDs = try range("sets", keys.count)
        let textureIDs = try range("textures", old.count)
        let moved = Dictionary(zip(numbers, itemIDs), uniquingKeysWith: { a, _ in a })
        let ids = Dictionary(zip(old, textureIDs), uniquingKeysWith: { a, _ in a })
        var renamed = [Data: String]()
        for label in labels.reversed() {
            if let id = ids[label.id] { renamed[Data(label.name.uppercased().utf8)] = "PJD_\(id)" }
        }

        var previews = [JSON](), cuts = [Data: [Int]]()
        for i in good {
            if let entry = try autoreleasepool(invoking: { try preview(&units[i]) }) { previews.append(entry) }
        }
        for key in keys { cuts[key] = heads[key]!.outlines.map { _ in 0 } }
        func pick(_ unit: CostumeUnit) -> ([Data], [[TextureOutline]], [[Int]]) {
            let selected = keys.filter(unit.groups.contains)
            return (selected, selected.map { heads[$0]!.outlines }, selected.map { cuts[$0]! })
        }
        for i in good {
            let (selected, outlines, current) = pick(units[i])
            for (key, cut) in zip(selected, shrink(outlines, current)) { cuts[key] = cut }
        }
        for i in good {
            let (_, outlines, current) = pick(units[i])
            if let note = shrinkNote(outlines, current) { units[i].notes.append(note) }
        }

        var bytes = try output.files.reduce(0) { try $0 + $1.1["bytes"].integer }
        if keys.isEmpty { try step("衣装", units.count, units.count, bytes) }
        var setRows = [JSON](), meshRows = [JSON](), mine = Set<Data>()
        var archives = Set<Data>()
        for (i, key) in keys.enumerated() {
            let set = sets[key]!, id = setIDs.lowerBound + i
            // Each group needs its own output because its texture cuts can differ.
            let first = archives.insert(Data(set.archive.lowercased().utf8)).inserted
            let archive = first ? set.archive : "\(id)_\(set.archive)"
            try autoreleasepool {
                let (obj, tex) = try members(set)
                let model = try DeviceModel(obj).renumbered(ids)
                let textures = try DeviceTextures(tex).dropping(cuts[key]!)
                try output.put("objset/" + archive, [(set.object, [model]), (set.texture, textures.parts)])
            }
            bytes += try output.files.last!.1["bytes"].integer
            try step("衣装", (i + 1) * units.count / keys.count, units.count, bytes)
            setRows.append(.array([.int(id), .string(set.name), .string(set.object),
                                   .string(set.texture), .string(archive)]))
            for mesh in meshes where mesh.set == set.id {
                meshRows.append(.array([.int(mesh.id), .int(id), .string(mesh.name)]))
                mine.insert(Data(mesh.name.lowercased().utf8))
            }
        }
        let (physics, extra) = try physics(mine, setIDs.lowerBound)
        for key in keys {
            let prefix = "material_adjust_param/" + sets[key]!.name.lowercased() + "/"
            for path in pack.keys where path.utf8.starts(with: prefix.utf8) {
                let file = pack.files[path]!
                try output.copy(prefix + file.path.dropFirst(prefix.count), from: file.url)
            }
        }

        func movedItem(_ role: String, _ n: Int) -> String {
            String(items[role]?[n] == nil ? n : moved[n]!)
        }
        var modules = [JSON](), customs = [JSON](), names = [JSON](), codes = [String: [Int: JSON]]()
        for i in good {
            let unit = units[i], role = unit.role
            var row = unit.row
            row["id"] = String(unit.id)
            if unit.kind == 1 {
                row["cos"] = String(format: "COS_%03d", unit.cos)
                modules.append(.fields(row))
                var data = cos[role]![unit.sourceCos - 1]!
                data["id"] = String(unit.cos - 1)
                for (k, n) in unit.numbers.enumerated() { data["item.\(k)"] = movedItem(role, n) }
                codes[role, default: [:]][unit.cos] = .fields(data)
            } else {
                row["bind_module"] = String(unit.bind)
                row["obj_id"] = movedItem(role, unit.numbers[0])
                customs.append(.fields(row))
            }
            let title = shownName(unit.names, glyphs: glyphs, fallback: "\(pack.title) \(unit.source)")
            names.append(.array([.int(unit.kind), .int(unit.id), .string(title)]))
        }
        let itemRows = used.map { role, values in
            let rows = values.sorted { $0.key < $1.key }.map { n, origin -> JSON in
                var row = items[role]![n]!
                row["no"] = movedItem(role, n)
                if origin != 0 { row["org_itm"] = movedItem(role, origin) }
                for (k, value) in row where k.hasPrefix("data.tex.") {
                    let upper = value.uppercased()
                    if k.hasSuffix(".chg") || k.hasSuffix(".org") && upper.prefixMatch(of: defaultFace) == nil {
                        row[k] = renamed[Data(upper.utf8)] ?? value
                    }
                }
                return .fields(row)
            }
            return (role, JSON.array(rows))
        }
        func span(_ range: Range<Int>) -> JSON { .array([.int(range.lowerBound), .int(range.upperBound)]) }
        return [
            "format": .string("pjdios-device-costumes/1"),
            "numbers": ["items": span(itemIDs), "sets": span(setIDs), "textures": span(textureIDs)],
            "files": .object(output.files), "modules": .array(modules), "customs": .array(customs),
            "cos": .object(codes.map { ($0, .array($1.sorted { $0.key < $1.key }.map(\.value))) }),
            "items": .object(itemRows), "sets": .array(setRows), "meshes": .array(meshRows),
            "textures": .array(textureIDs.map { .array([.int($0), .string("PJD_\($0)")]) }),
            "osage": .array(physics), "categories": .array(extra), "previews": .array(previews), "names": .array(names),
        ]
    }

    mutating func physics(_ mine: Set<Data>, _ start: Int) throws -> ([JSON], [JSON]) {
        for name in mine.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let path = "skin_param/ext_skp_\(String(decoding: name, as: UTF8.self)).txt"
            if let file = pack.files[path] { try output.copy(path, from: file.url) }
        }
        var rows = [JSON](), extra = [JSON](), seen = Set<Data>()
        for var row in osage where mine.contains(Data(row["name"]!.lowercased().utf8)) {
            let category = row["cat"]!, key = Data(category.utf8)
            if !facts.categories.contains(category) {
                guard var definition = categories[key] else { continue }
                row["cat"] = "\(category)_\(start)"
                if seen.insert(key).inserted {
                    definition["name"] = row["cat"]
                    extra.append(.fields(definition))
                }
            }
            rows.append(.fields(row))
        }
        return (rows, extra)
    }

    mutating func preview(_ unit: inout CostumeUnit) throws -> JSON? {
        let pattern = unit.kind == 1 ? "spr_sel_md%03dcmn" : "spr_cmnitm_thmb%03d"
        let path = "2d/" + String(format: pattern, unit.source) + ".farc"
        guard pack.files[path] != nil else {
            unit.notes.append("没有预览图")
            return nil
        }
        let sprites: DeviceSprites
        do {
            let archive = try DeviceArchive(pack.read(path))
            try require(!archive.names.isEmpty, "归档不完整")
            sprites = try DeviceSprites(archive.data(0)).keepingTwoLevels()
        } catch {
            unit.notes.append("预览图不能用：\(importReason(error))")
            return nil
        }
        let name = String(format: pattern, unit.id)
        try output.put("2d/\(name).farc", [("\(name).bin", sprites.parts)])
        return ["file": .string(name), "sprites": .strings(sprites.names), "textures": .strings(sprites.textures)]
    }
}
