import Foundation
import Testing
@testable import PJDModKit

private final class AssetFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let rom: URL, dlc: URL

    init() throws {
        rom = root.appendingPathComponent("romfs")
        dlc = root.appendingPathComponent("dlc")
        let base = rom.appendingPathComponent("rom_switch/rom")
        let patch = rom.appendingPathComponent("rom_ps4_patch/rom")
        let extra = rom.appendingPathComponent("rom_ps4_dlc/rom")
        try farcPack("gm_module_id.bin", Data("module.0.id=1\nmodule.1.id=2\n".utf8))
            .writeFile(base.appendingPathComponent("gm_module_tbl.farc"))
        try farcPack("gm_customize_item_id.bin", Data("cstm_item.0.id=8\n".utf8))
            .writeFile(base.appendingPathComponent("gm_customize_item_tbl.farc"))
        for (folder, name, id) in [(base, "chritm_prop.farc", 0), (patch, "chritm_prop.farc", 1),
                                   (extra, "mdata_chritm_prop.farc", 2)] {
            let text = "cos.0.id=\(id)\nitem.0.no=\(id + 10)\n"
            try farcPack("mikitm_tbl.txt", Data(text.utf8)).writeFile(folder.appendingPathComponent(name))
        }
        let first = ObjectSet(id: 1, name: "a", object: "obj", texture: "tex", archive: "a.farc")
        let same = ObjectSet(id: 2, name: "A", object: "none", texture: "none", archive: "other.farc")
        let last = ObjectSet(id: 3, name: "b", object: "obj2", texture: "tex2", archive: "b.farc")
        try ObjectDB([first], [ObjectMesh(id: 4, set: 1, name: "head")]).serialized()
            .writeFile(base.appendingPathComponent("objset/obj_db.bin"))
        try ObjectDB([same, last], [ObjectMesh(id: 5, set: 3, name: "hair")]).serialized()
            .writeFile(extra.appendingPathComponent("objset/mdata_obj_db.bin"))
        try textureDB([TextureRow(id: 1, name: "x"), TextureRow(id: 4, name: "y")])
            .writeFile(base.appendingPathComponent("objset/tex_db.bin"))
        try textureDB([TextureRow(id: 2, name: "z"), TextureRow(id: 4, name: "a")])
            .writeFile(extra.appendingPathComponent("objset/mdata_tex_db.bin"))
        try Data("cat.0.name=z\ncat.1.name=A\n".utf8)
            .writeFile(base.appendingPathComponent("skin_param/osage_setting.txt"))
        let groups = [SpriteGroup(1, "SPR_SEL_MD004CMN", "a.bin", 0), SpriteGroup(2, "SPR_CMNITM_THMB009", "b.bin", 1)]
        try SpriteDB(groups, []).serialized().writeFile(rom.appendingPathComponent("rom_switch_cn/rom/2d/spr_db.bin"))
        try Data("module.0=3\ncustomize_item.1=10\n".utf8).writeFile(dlc.appendingPathComponent("x_module_info.txt"))
    }

    func game() throws -> MountedGame {
        try MountedGame(volumes: [rom, dlc].map { folder in
            let image = folder.appendingPathExtension("img")
            var bytes = Data()
            _ = try GameImage(GameNode.tree(folder: folder)).stream { bytes.append(contentsOf: $0) }
            try bytes.writeFile(image)
            return try GameVolume(image)
        })
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

struct DeviceFactsTests {
    @Test func costumesNeedEveryModel() throws {
        let fixture = try AssetFixture()
        let tables = [
            propertyTable([("cos", "length", [["id": "0", "item.length": "1", "item.0": "10"]]),
                           ("item", "length", [["no": "10", "objset.0": "A"]])]),
            propertyTable([("cos", "length", [["id": "1", "item.length": "1", "item.0": "11"]]),
                           ("item", "length", [["no": "11", "objset.0": "a"]])]),
            propertyTable([("cos", "length", [["id": "2", "item.length": "2", "item.0": "10", "item.1": "12"],
                                                ["id": "3", "item.length": "1", "item.0": "13"]]),
                           ("item", "length", [["no": "12", "objset.0": "a", "objset.1": "b"],
                                               ["no": "13", "objset.0": "a", "objset.1": "missing"]])]),
        ]
        for (path, table) in zip(costumeTables, tables) {
            try farcPack("mikitm_tbl.txt", table).writeFile(fixture.rom.appendingPathComponent(path))
        }
        try Data().writeFile(fixture.rom.appendingPathComponent("rom_switch/rom/objset/a.farc"))
        try Data().writeFile(fixture.dlc.appendingPathComponent("rom_switch_dlc/dlc1/rom/objset/b.farc"))
        let game = try fixture.game(), base = MountedGame(volumes: [game.rom])
        let all = try deviceCostumes(game.deviceAssets(), rom: fixture.rom)
        let none = try deviceCostumes(base.deviceAssets(), rom: fixture.rom)
        #expect(try all["MIK"].matches(.array([.int(1), .int(2), .int(3)])))
        #expect(try none["MIK"].matches(.array([.int(1), .int(2)])))
    }

    @Test func stagesNeedArchive() throws {
        let fixture = try AssetFixture()
        let base = fixture.rom.appendingPathComponent("rom_switch/rom")
        try Data().writeFile(base.appendingPathComponent("objset/a.farc"))
        let stages = [1, 3].map { id in
            var raw = [Int32](repeating: 0, count: 28)
            raw[2] = Int32(id)
            return StageRow(name: "STG\(id)", auth: "C", collision: nil, raw: raw, effects: Data(count: 96),
                            reflect: Data(), refract: Data(), uids: [])
        }
        try stageTable(stages).writeFile(base.appendingPathComponent("stage_data.bin"))
        let doc = try fixture.game().deviceScenes()
        #expect(try doc["stages"].strings == ["STG1"])
    }

    @Test func collectsAssets() throws {
        let fixture = try AssetFixture()
        let doc = try fixture.game().deviceAssets()
        let empty: JSON = ["cos": .array([]), "items": .array([])]
        let roles: JSON = [
            "hakitm": empty, "kaiitm": empty, "lenitm": empty, "lukitm": empty, "meiitm": empty,
            "mikitm": ["cos": .array([.int(0), .int(1), .int(2)]), "items": .array([.int(10), .int(12)])],
            "neritm": empty, "rinitm": empty, "sakitm": empty, "tetitm": empty,
        ]
        let groups: JSON = [
            "A": .array([.string("a.farc"), .string("obj"), .string("tex"),
                         .array([.array([.int(4), .string("HEAD")])])]),
            "B": .array([.string("b.farc"), .string("obj2"), .string("tex2"),
                         .array([.array([.int(5), .string("HAIR")])])]),
        ]
        let paths = ["2d/spr_db.bin", "chritm_prop.farc", "gm_customize_item_tbl.farc", "gm_module_tbl.farc",
                     "mdata_chritm_prop.farc", "objset/mdata_obj_db.bin", "objset/mdata_tex_db.bin",
                     "objset/obj_db.bin", "objset/tex_db.bin", "skin_param/osage_setting.txt"]
        #expect(try doc["format"].text == "pjdios-device-assets/1")
        #expect(try doc["modules"].matches(.array([.int(1), .int(2), .int(3), .int(4)])))
        #expect(try doc["customs"].matches(.array([.int(8), .int(9), .int(10)])))
        #expect(try doc["roles"].matches(roles))
        #expect(try doc["sets"].matches(groups))
        #expect(try doc["textures"].matches(.array([.array([.int(1), .int(2)]), .array([.int(4), .int(4)])])))
        #expect(try doc["categories"].strings == ["A", "z"])
        #expect(try doc["files"].strings == paths)
        #expect(try doc["chinese"].strings == ["2d/spr_db.bin"])
        #expect(try doc["archives"].matches([:]))
    }

    @Test func firstRootWins() throws {
        let fixture = try AssetFixture()
        let sources = [(fixture.rom, "rom", "generic"), (fixture.rom, "rom_switch/rom", "switch"),
                       (fixture.rom, "rom_switch_cn/rom", "chinese"), (fixture.dlc, "rom_switch_dlc/dlc1/rom", "dlc")]
        for (root, path, name) in sources {
            try farcPack(name, Data([1])).writeFile(root.appendingPathComponent(path + "/auth_3d/CAMPV001.farc"))
        }
        try Data().writeFile(fixture.rom.appendingPathComponent("rom_switch_tw/rom/auth_3d/a.farc"))
        try Data().writeFile(fixture.rom.appendingPathComponent("shader/b.farc"))
        let doc = try fixture.game().deviceAssets()
        #expect(try doc["archives"]["auth_3d/campv001.farc"].strings == ["dlc"])
        let paths = try doc["files"].strings.filter { $0.hasPrefix("auth_3d/") || $0.hasSuffix("b.farc") }
        #expect(paths == ["auth_3d/CAMPV001.farc"])
        #expect(try doc["chinese"].strings.contains("auth_3d/CAMPV001.farc"))
    }

    @Test func readsFacts() throws {
        let files = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: files) }
        let assets: JSON = [
            "format": .string("pjdios-device-assets/1"), "modules": .array([]), "customs": .array([]),
            "roles": [:], "sets": [:], "textures": .array([.array([.int(4), .int(6)])]), "categories": .array([]),
            "files": .array([]), "chinese": .array([]), "archives": [:],
        ]
        try assets.save(files.appendingPathComponent("assets.json").path)
        let groups = [SpriteGroup(1, "SPR_B", "spr_b.bin", 0), SpriteGroup(2, "SPR_A", "spr_a.bin", 1)]
        let rows = [SpriteRow(1, "SPR_A_B", 0x10001), SpriteRow(2, "SPR_A_TEX", 0x10010000),
                    SpriteRow(3, "SPR_A_A", 0x10000)]
        try SpriteDB(groups, rows).serialized()
            .writeFile(files.appendingPathComponent("rom/" + spriteSource))
        let facts = try DeviceFacts(files)
        #expect(facts.textures == [4, 5, 6])
        #expect(facts.sprites["spr_a.bin"] == ["A", "B"])
    }
}
