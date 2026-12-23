import Foundation
import Testing
@testable import PJDModKit

struct DeviceCostumesTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var folder: URL { root.appendingPathComponent("source") }
    private var rom: URL { folder.appendingPathComponent("rom") }
    private var out: URL { root.appendingPathComponent("out") }
    private let hair = ["id": "41", "chara": "MIKU", "parts": "KAMI", "obj_id": "8", "bind_module": "31"]
    private let model = modelData([("Mesh", 7, [[500, 600, 500]])], textures: [500, 600, 500])
    private let tex = textureSet([texture(4, 4, 6, Data(count: 8))])

    private func module(_ id: Int, _ cos: Int = 12) -> SongFields {
        ["id": String(id), "chara": "MIKU", "cos": "COS_\(cos)"]
    }

    private func data(_ cos: Int, _ item: Int) -> SongFields {
        ["id": String(cos - 1), "item.length": "1", "item.0": String(item)]
    }

    private func tables(_ modules: [SongFields], _ cos: [SongFields], items: [SongFields] = [],
                        customs: [SongFields] = []) throws {
        let menu = propertyTable([("module", "data_list.length", modules)])
        try writeArchive([("gm_module_id.bin", [menu])], to: rom.appendingPathComponent("mod_gm_module_tbl.farc"),
                         compressed: true)
        if !customs.isEmpty {
            let path = rom.appendingPathComponent("mod_gm_customize_item_tbl.farc")
            let custom = propertyTable([("cstm_item", "data_list.length", customs)])
            try writeArchive([("gm_customize_item_id.bin", [custom])], to: path, compressed: true)
        }
        let roles = propertyTable([("cos", "length", cos), ("item", "length", items)])
        try writeArchive([("mikitm_tbl.txt", [roles])], to: rom.appendingPathComponent("mod_chritm_prop.farc"),
                         compressed: true)
    }

    private func groups(_ names: [String]) throws {
        let sets = names.enumerated().map { i, name in
            ObjectSet(id: i, name: name, object: "obj.bin", texture: "tex.bin", archive: "\(name).farc")
        }
        let meshes = sets.map { ObjectMesh(id: 7, set: $0.id, name: "Mesh") }
        try ObjectDB(sets, meshes).serialized().writeFile(rom.appendingPathComponent("objset/mod_obj_db.bin"))
    }

    private func archive(_ group: String, _ obj: Data, _ texture: Data) throws {
        let path = rom.appendingPathComponent("objset/\(group).farc")
        try writeArchive([("obj.bin", [obj]), ("tex.bin", [texture])], to: path, compressed: true)
    }

    private func convert(_ title: String = "甲", modules: Set<Int> = [1, 3], ledger: JSON = .null,
                         live: Set<String> = [], others: JSON = [:], step: DeviceStep = { _, _, _, _ in })
        throws -> (answer: JSON, part: JSON?) {
        let facts = DeviceFacts(modules: modules, customs: [0], cos: ["mikitm": [0, 1]], items: ["mikitm": [1]],
                                groups: [:], textures: [600], categories: [],
                                paths: ["objset/jp.farc": "objset/jp.farc"], chinese: [], archives: [:], sprites: [:])
        let pack = try DevicePackFiles(folder, config: ["name": .string(title)], roots: [folder])
        let taken: JSON = ["items": .array([]), "sets": .array([]), "textures": .array([])]
        return try convertCostumes(pack, facts: facts, glyphs: Glyphs("甲乙 0123456789".unicodeScalars), out: out,
                                   ledger: ledger, live: live, taken: taken, others: others, step: step)
    }

    @Test func convertsOwnCostume() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let item = ["no": "8", "objset.length": "1", "objset.0": "own",
                    "data.tex.0.org": "F_DIVA_MIK000_FACE", "data.tex.0.chg": "own_a"]
        try tables([module(31)], [data(12, 8)], items: [item], customs: [hair])
        try groups(["Own"])
        try archive("Own", model, tex)
        let labels = [TextureRow(id: 500, name: "OWN_A"), TextureRow(id: 500, name: "F_DIVA_MIK000_FACE")]
        try textureDB(labels).writeFile(rom.appendingPathComponent("objset/mod_tex_db.bin"))
        let preview = spriteData([("T", texture(4, 4, 6, Data(count: 8)))], [("A", rectangle(0, 0, 0, 4, 4, 4, 4))])
        let path = rom.appendingPathComponent("2d/spr_sel_md031cmn.farc")
        try writeArchive([("old.bin", [preview])], to: path, compressed: true)
        var progress = [String]()
        let result = try convert { stage, done, total, _ in progress.append("\(stage) \(done)/\(total)") }
        let part = try #require(result.part)
        let module = try part["modules"].items[0], custom = try part["customs"].items[0]
        let code = try part["cos"]["mikitm"].items[0], row = try part["items"]["mikitm"].items[0]
        #expect(try module["id"].text == "2")
        #expect(try module["cos"].text == "COS_003")
        #expect(try code["id"].text == "2")
        #expect(try custom["bind_module"].text == "2")
        #expect(try custom["obj_id"].text == "20000")
        #expect(try code["item.0"].text == "20000")
        #expect(try row["no"].text == "20000")
        #expect(try row["data.tex.0.chg"].text == "PJD_90000")
        #expect(try row["data.tex.0.org"].text == "F_DIVA_MIK000_FACE")
        let files = out.appendingPathComponent("files")
        let saved = try DeviceArchive(Data(contentsOf: files.appendingPathComponent("objset/Own.farc")))
        let obj = try saved.member("obj.bin"), parsed = try DeviceModel(obj)
        #expect(parsed.textures == [90000, 600, 90000])
        #expect(try parsed.spots.dropFirst(3).prefix(3).map { try obj.word($0) } == [90000, 600, 90000])
        #expect(try part["files"].matches(payloadFiles(files.path)))
        #expect(progress == ["检查 1/2", "检查 2/2", "衣装 2/2"])
    }

    @Test func jpItemsNeedNoModel() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try tables([module(31)], [data(12, 1)])
        var progress = [String]()
        let result = try convert { stage, done, total, _ in progress.append("\(stage) \(done)/\(total)") }
        let part = try #require(result.part)
        #expect(try result.answer["costumes"].items[0]["notes"].strings == ["没有预览图"])
        #expect(try part["sets"].items.isEmpty)
        #expect(try part["items"].pairs.isEmpty)
        let numbers: JSON = ["items": .array([.int(20000), .int(20000)]), "sets": .array([.int(4000), .int(4000)]),
                             "textures": .array([.int(90000), .int(90000)])]
        #expect(try part["numbers"].matches(numbers))
        #expect(progress.last == "衣装 1/1")
    }

    @Test func sharedCostumeData() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let item = ["no": "8", "objset.length": "2", "objset.0": "A", "objset.1": "B"]
        try tables([module(31), module(32)], [data(12, 8)], items: [item])
        try groups(["A", "B"])
        try archive("A", model, tex)
        try archive("B", model, tex)
        try Data([1]).writeFile(rom.appendingPathComponent("skin_param/ext_skp_mesh.txt"))
        let result = try convert()
        let file = out.appendingPathComponent("part.json").path
        try #require(result.part).save(file)
        let part = try JSON.read(file), rows = try part["modules"].items
        #expect(try rows.map { try $0["cos"].text } == ["COS_003", "COS_003"])
        #expect(try rows.map { try $0["id"].text } == ["2", "4"])
        #expect(try part["cos"]["mikitm"].items.count == 1)
        let paths = try part["files"].pairs.map(\.0).filter { $0.contains("ext_skp") }
        #expect(paths == ["skin_param/ext_skp_mesh.txt"])
    }

    @Test func sharedArchive() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let item = ["no": "8", "objset.length": "3", "objset.0": "A", "objset.1": "B", "objset.2": "C"]
        try tables([module(31)], [data(12, 8)], items: [item])
        let sets = [
            ObjectSet(id: 1, name: "A", object: "a_obj.bin", texture: "a_tex.bin", archive: "Shared.farc"),
            ObjectSet(id: 2, name: "B", object: "b_obj.bin", texture: "b_tex.bin", archive: "Shared.farc"),
            ObjectSet(id: 3, name: "C", object: "a_obj.bin", texture: "a_tex.bin", archive: "shared.farc"),
        ]
        try ObjectDB(sets, []).serialized().writeFile(rom.appendingPathComponent("objset/mod_obj_db.bin"))
        let members = [("a_obj.bin", [modelData([], textures: [500])]), ("a_tex.bin", [tex]),
                       ("b_obj.bin", [modelData([], textures: [700])]), ("b_tex.bin", [tex])]
        try writeArchive(members, to: rom.appendingPathComponent("objset/Shared.farc"), compressed: true)
        let file = out.appendingPathComponent("part.json").path
        try #require(convert().part).save(file)
        let part = try JSON.read(file), files = out.appendingPathComponent("files")
        let paths = try part["sets"].items.map { try $0.items[4].text }
        #expect(paths == ["Shared.farc", "4001_Shared.farc", "4002_shared.farc"])
        for (path, pair) in zip(paths, [("a", 90000), ("b", 90001), ("a", 90000)]) {
            let archive = try DeviceArchive(Data(contentsOf: files.appendingPathComponent("objset/" + path)))
            #expect(archive.names == [pair.0 + "_obj.bin", pair.0 + "_tex.bin"])
            #expect(try DeviceModel(archive.data(0)).textures == [pair.1])
        }
        #expect(try part["files"].matches(payloadFiles(files.path)))
    }

    @Test func rejectionReasons() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["NotFound", "JP", "Other", "Gone", "Broken", "Locked", "Short", "Huge", "Partial",
                     "BadModel", "BadTextures", "Unsupported"]
        try groups(Array(names.dropFirst()))
        let objset = rom.appendingPathComponent("objset")
        try Data("PK".utf8).writeFile(objset.appendingPathComponent("Broken.farc"))
        let member = [("b.bin", Data([0]))]
        let locked = try farcData("FARC", member, gzip: false, flags: 4)
        try locked.writeFile(objset.appendingPathComponent("Locked.farc"))
        var huge = try farcData("FArC", member, gzip: true)
        try huge.dropLast().writeFile(objset.appendingPathComponent("Short.farc"))
        huge.replaceSubrange(26..<30, with: [0x10, 0, 0, 1])
        try huge.writeFile(objset.appendingPathComponent("Huge.farc"))
        try writeArchive([("obj.bin", [model])], to: objset.appendingPathComponent("Partial.farc"), compressed: true)
        try archive("BadModel", Data(count: 36), tex)
        try archive("BadTextures", model, Data(count: 4))
        try archive("Unsupported", model, textureSet([texture(4, 4, 12, Data(count: 8))]))
        var modules = [module(31), module(31), ["id": "32", "chara": "UNKNOWN"], module(33, 7), module(34, 8),
                       ["id": "35"], module(36, 9)]
        var codes = [data(12, 1), data(8, 999), ["id": "8", "item.length": "X"]], items = [SongFields]()
        for (i, name) in names.enumerated() {
            modules.append(module(i + 40, i + 20))
            codes.append(data(i + 20, i + 8))
            items.append(["no": String(i + 8), "objset.length": "1", "objset.0": name.lowercased()])
        }
        let ok = ["id": "1", "chara": "MIKU", "parts": "KAMI", "obj_id": "1", "bind_module": "31"]
        let customs = [ok, ok, ["id": "2", "parts": "ARM"], ["id": "3", "parts": "FACE", "chara": "UNKNOWN"],
                       ["id": "4", "parts": "BACK", "chara": "MIKU", "bind_module": "32"],
                       ["id": "5", "parts": "NECK", "chara": "ALL", "obj_id": "8"]]
        try tables(modules, codes, items: items, customs: customs)
        let answer = try convert(others: ["OTHER": .string("乙")]).answer
        let costumes = try answer["costumes"].items, accessories = try answer["items"].items
        #expect(try costumes[0]["status"].text == "ok")
        #expect(try accessories[0]["status"].text == "ok")
        let reasons = try costumes.dropFirst().map { try $0["reason"].text }
        #expect(reasons == [
            "衣装号 31 重复", "日版没有角色 UNKNOWN", "缺少衣装数据 COS_7", "缺少物品 999", "缺少字段 chara",
            "item.length 不是数字：X", "缺少模型 notfound", "模型 JP 与日版同名", "模型 Other 与《乙》重名",
            "缺少文件 objset/Gone.farc", "模型 Broken：不是 farc 归档", "模型 Locked：归档是加密的",
            "模型 Short：归档不完整", "模型 Huge：归档成员 b.bin 有 256 MB，超过 256 MB",
            "模型 Partial：归档里没有 tex.bin", "模型 BadModel：模型格式不认识",
            "模型 BadTextures：贴图容器不认识", "模型 Unsupported：贴图格式 12 日版不支持",
        ])
        let rejected = try accessories.dropFirst().map { try $0["reason"].text }
        #expect(rejected == ["配饰号 1 重复", "部位 ARM 不认识", "日版没有角色 UNKNOWN", "所属的衣装没有通过",
                             "缺少物品 8（HAKU）"])
        try Data("PK".utf8).writeFile(rom.appendingPathComponent("mod_gm_module_tbl.farc"))
        let error = #expect(throws: ModKitError.self) { try convert("乙") }
        #expect(error?.message == "mod_gm_module_tbl.farc：不是 farc 归档")
    }

    @Test func ledgerKeepsNumbers() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try tables([module(31)], [data(12, 8)], items: [["no": "8"]], customs: [hair])
        let first = try convert().answer
        let second = try convert(ledger: first["ledger"]).answer
        let third = try convert("乙", ledger: second["ledger"]).answer
        for answer in [first, second] {
            #expect(try answer["costumes"].items[0]["id"].integer == 2)
            #expect(try answer["costumes"].items[0]["cos"].integer == 3)
            #expect(try answer["items"].items[0]["id"].integer == 1)
        }
        #expect(try third["costumes"].items[0]["id"].integer == 4)
        #expect(try third["costumes"].items[0]["cos"].integer == 4)
        #expect(try third["items"].items[0]["id"].integer == 2)
    }

    @Test func reclaimsDeletedNumbers() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try tables([module(31)], [data(12, 1)])
        let modules = Set(1...1023).subtracting([7, 13])
        let ledger: JSON = ["modules": ["gone/1": .int(13), "gone/2": .int(7)]]
        let reclaimed = try convert(modules: modules, ledger: ledger).answer
        #expect(try reclaimed["costumes"].items[0]["id"].integer == 7)
        #expect(try reclaimed["ledger"]["modules"].get("gone/2") == nil)
        let kept = try convert(modules: modules, ledger: ledger, live: ["gone"]).answer
        #expect(try kept["costumes"].items[0]["reason"].text == "衣装号已用完")
    }

    @Test func costumeDataExhausted() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try tables([module(31)], [data(12, 1)])
        let ledger: JSON = ["cos": .object((3...499).map { ("other/MIKU/\($0)", .int($0)) })]
        let answer = try convert(ledger: ledger, live: ["other"]).answer
        #expect(try answer["costumes"].items[0]["reason"].text == "MIKU 的衣装数据号已用完")
        #expect(try answer["ledger"]["modules"].pairs.isEmpty)
    }

    @Test func displayedNames() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        var second = module(32)
        second["name"] = "乙丙"
        try tables([module(31), second, module(33)], [data(12, 1)])
        try Data("cn.module.31 = '甲乙'".utf8).writeFile(rom.appendingPathComponent("lang2/mod_str_array.toml"))
        let part = try #require(convert().part)
        #expect(try part["names"].items.map { try $0.items[2].text } == ["甲乙", "乙", "甲 33"])
    }

    @Test func cancelStopsConversion() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try tables([module(31), module(32)], [data(12, 1)])
        var calls = 0
        let error = #expect(throws: ModKitError.self) {
            try convert { _, _, _, _ in
                calls += 1
                if calls == 2 { throw ModKitError("已取消") }
            }
        }
        #expect(error?.message == "已取消")
    }
}
