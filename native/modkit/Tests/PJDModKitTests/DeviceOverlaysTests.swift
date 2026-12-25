import Foundation
import Testing
@testable import PJDModKit

struct DeviceOverlaysTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let rom = "romfs/rom_switch_dlc/dlc_patch/rom/"
    private var out: URL { root.appendingPathComponent("layer") }

    private func part(_ name: String, files: [String: UInt8] = [:], costume: String? = nil) throws -> URL {
        let folder = root.appendingPathComponent(name)
        let records = try files.map { path, byte in
            let data = Data([byte])
            try data.writeFile(folder.appendingPathComponent("files/" + path))
            return (path, data.fileRecord)
        }
        var doc: JSON = ["files": .object(records)]
        if let costume {
            let empty: JSON = [
                "modules": .array([]), "customs": .array([]), "cos": [:], "items": [:],
                "sets": .array([]), "meshes": .array([]), "textures": .array([]), "osage": .array([]),
                "categories": .array([]), "previews": .array([]), "names": .array([]),
            ]
            doc = try doc.merging(empty).merging(JSON.parse(Data(costume.utf8), name: "part.json"))
        }
        try doc.save(folder.appendingPathComponent("part.json").path)
        return folder
    }

    private func costumes() throws -> [URL] {
        let first = try part("z", files: ["objset/suit.farc": 1], costume: """
            {
              "modules":[{"id":"41","cos":"12","shop_price":"900"}],
              "customs":[{"id":"18","chara":"MIKU","parts":"KAMI","obj_id":"101","bind_module":"41",
                          "shop_price":"100"}],
              "cos":{"mikitm":[{"id":"12","item.0":"101"}]},
              "items":{"mikitm":[{"no":"101","name":"发型"}]},
              "sets":[[4000,"SUIT","suit_obj.bin","suit_tex.bin","suit.farc"]],
              "meshes":[[1,4000,"HAIR"]],"textures":[[5000,"BLUE"]],
              "osage":[{"cat":"A","name":"HAIR"}],"categories":[{"name":"A"}],
              "previews":[{"file":"spr_sel_md41cmn","textures":["A"],"sprites":["B","C"]},
                          {"file":"spr_sel_md41hair","textures":["D","E"],"sprites":["F"]}],
              "names":[[1,41,"蓝裙"],[2,18,"发型"]]
            }
            """)
        let second = try part("a", costume: """
            {
              "modules":[{"id":"36","cos":"14"}],"cos":{"mikitm":[{"id":"14"}]},
              "customs":[{"id":"9","chara":"ALL","obj_id":"102","bind_module":"-1"}],
              "items":{"hakitm":[{"no":"102"}],"kaiitm":[{"no":"102"}],"lenitm":[{"no":"102"}],
                       "lukitm":[{"no":"102"}],"meiitm":[{"no":"102"}],"mikitm":[{"no":"102"}],
                       "neritm":[{"no":"102"}],"rinitm":[{"no":"102"}],"sakitm":[{"no":"102"}],
                       "tetitm":[{"no":"102"}]},
              "names":[[1,36,"白裙"],[2,9,"帽子"]]
            }
            """)
        return [first, second]
    }

    private func read(_ path: String) throws -> Data {
        try Data(contentsOf: out.appendingPathComponent(rom + path))
    }

    @Test func costumeTables() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try costumeLayer(costumes(), out: out, base: "fixture")
        let modules = try DeviceArchive(read("end_gm_module_tbl.farc"))
        #expect(try looseProperties(modules.member("gm_module_id.bin")) == [
            "module.data_list.length": "2", "module.0.id": "41", "module.0.cos": "12",
            "module.1.id": "36", "module.1.cos": "14",
            "module.0.shop_price": "0", "module.1.shop_price": "0",
        ])
        #expect(try looseProperties(read("end_module_info.txt")) == [
            "module.length": "2", "module.1": "41", "module.2": "36",
        ])
        let customs = try DeviceArchive(read("end_gm_customize_item_tbl.farc"))
        #expect(try looseProperties(customs.member("gm_customize_item_id.bin")) == [
            "cstm_item.data_list.length": "2", "cstm_item.0.id": "18", "cstm_item.0.chara": "MIKU",
            "cstm_item.0.parts": "KAMI", "cstm_item.0.obj_id": "101", "cstm_item.0.bind_module": "41",
            "cstm_item.1.id": "9", "cstm_item.1.chara": "ALL", "cstm_item.1.obj_id": "102",
            "cstm_item.1.bind_module": "-1",
            "cstm_item.0.shop_price": "0", "cstm_item.1.shop_price": "0",
        ])
        #expect(try looseProperties(read("end_customize_item_info.txt")) == [
            "customize_item.length": "2", "customize_item.1": "18", "customize_item.2": "9",
        ])
        let roles = try DeviceArchive(read("end_chritm_prop.farc"))
        #expect(roles.names == [
            "hakitm_tbl.txt", "kaiitm_tbl.txt", "lenitm_tbl.txt", "lukitm_tbl.txt", "meiitm_tbl.txt",
            "mikitm_tbl.txt", "neritm_tbl.txt", "rinitm_tbl.txt", "sakitm_tbl.txt", "tetitm_tbl.txt",
        ])
        #expect(try looseProperties(roles.member("mikitm_tbl.txt")) == [
            "cos.length": "2", "cos.0.id": "12", "cos.0.item.0": "101", "cos.1.id": "14",
            "item.length": "2", "item.0.no": "101", "item.0.name": "发型", "item.1.no": "102",
        ])
        for name in roles.names where !name.utf8.elementsEqual("mikitm_tbl.txt".utf8) {
            #expect(try looseProperties(roles.member(name)) == ["item.length": "1", "item.0.no": "102"])
        }
        let objects = try ObjectDB(read("objset/end_obj_db.bin"))
        #expect(objects.sets == [
            ObjectSet(id: 4000, name: "SUIT", object: "suit_obj.bin", texture: "suit_tex.bin", archive: "suit.farc"),
        ])
        #expect(objects.meshes == [ObjectMesh(id: 1, set: 4000, name: "HAIR")])
        #expect(try textureRows(read("objset/end_tex_db.bin")) == [TextureRow(id: 5000, name: "BLUE")])
        #expect(try looseProperties(read("skin_param/end_osage_setting.txt")) == [
            "cat.length": "1", "cat.0.name": "A", "obj.length": "1", "obj.0.cat": "A", "obj.0.name": "HAIR",
        ])
        let sprites = try SpriteDB(read("2d/end_spr_db.bin"), wide: true)
        #expect(sprites.groups == [
            SpriteGroup(0x10000, "SPR_SEL_MD41CMN", "spr_sel_md41cmn.bin", 0),
            SpriteGroup(0x10001, "SPR_SEL_MD41HAIR", "spr_sel_md41hair.bin", 1),
        ])
        #expect(sprites.rows == [
            SpriteRow(0x20000, "SPRTEX_SEL_MD41CMN_A", 0x10000000),
            SpriteRow(0x20001, "SPR_SEL_MD41CMN_B", 0),
            SpriteRow(0x20002, "SPR_SEL_MD41CMN_C", 1),
            SpriteRow(0x20003, "SPRTEX_SEL_MD41HAIR_D", 0x10008000),
            SpriteRow(0x20004, "SPRTEX_SEL_MD41HAIR_E", 0x10008001),
            SpriteRow(0x20005, "SPR_SEL_MD41HAIR_F", 0x8000),
        ])
        let names = try Data(contentsOf: out.appendingPathComponent("tables/names.tsv"))
        #expect(names == Data("1\t41\t蓝裙\n2\t18\t发型\n1\t36\t白裙\n2\t9\t帽子\n".utf8))
    }

    @Test func omitsEmptyTables() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try part("hat", costume: """
            {"customs":[{"id":"9","chara":"MIK","obj_id":"12","bind_module":"-1"}],"names":[[2,9,"帽子"]]}
            """)
        _ = try costumeLayer([folder], out: out, base: "fixture")
        #expect(try inventory(out.path) == [
            "layer.json", rom + "end_customize_item_info.txt", rom + "end_gm_customize_item_tbl.farc",
            "tables/names.tsv",
        ])
    }

    @Test func resourcePriority() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try part("z", files: ["2d/a.bin": 1])
        let second = try part("a", files: ["2d/a.bin": 2, "2d/b.bin": 3])
        _ = try resourceLayer([first, second], out: out, base: "fixture")
        #expect(try read("2d/a.bin") == Data([1]))
        #expect(try read("2d/b.bin") == Data([3]))
        let files = try JSON.read(out.appendingPathComponent("layer.json").path)["files"]
        #expect(try files[rom + "2d/a.bin"]["sha256"].text ==
                "4bf5122f344554c53bde2ebb8cd2b7e3d1600ad631c385a5d7cce23c7785459a")
        #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("tables").path))
    }

    @Test func layerManifest() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try costumeLayer(costumes(), out: out, base: "fixture")
        let path = out.appendingPathComponent("layer.json").path
        let doc = try JSON.read(path)
        #expect(try doc["base"].text == "fixture")
        let disk = try inventory(out.path).filter { !$0.utf8.elementsEqual("layer.json".utf8) }
        let files = try doc["files"]
        #expect(try files.pairs.map(\.0) == disk)
        for name in disk {
            let data = try Data(contentsOf: out.appendingPathComponent(name))
            #expect(try files[name]["bytes"].integer == data.count)
            #expect(try files[name]["sha256"].text == sha256(data))
        }
        #expect(try digest(path) == result)
    }

    @Test func repeatedPhysicsFile() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "skin_param/ext_skp_HAIR.txt"
        let first = try part("z", files: [path: 1], costume: "{}")
        let second = try part("a", files: [path: 2], costume: "{}")
        _ = try costumeLayer([first, second], out: out, base: "fixture")
        #expect(try read(path) == Data([1]))
    }
}
