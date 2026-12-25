import Foundation
@testable import PJDModKit

final class DeviceFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let mods: URL, media: URL, library: DeviceLibrary
    private static let slots = Array(500..<644)

    init(ledger: [JSON] = []) throws {
        mods = root.appendingPathComponent("Mods")
        media = root.appendingPathComponent("media")
        for dir in [mods, media] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let folder = root.appendingPathComponent("Base"), source = folder.appendingPathComponent("files")
        let mod = folder.appendingPathComponent("MOD"), (raw, sprites) = try Self.art(source)
        let font = try Self.font(source)
        try Self.tables(source)
        let roles = deviceRoles.map { role -> (String, JSON) in
            let numbers = ["mikitm": [0, 2], "lukitm": [0]][role.table] ?? []
            return (role.table, ["cos": .array(numbers.map(JSON.int)),
                                 "items": .array(numbers.isEmpty ? [] : [.int(1)])])
        }
        let assets: JSON = [
            "format": .string("pjdios-device-assets/1"), "modules": .array([.int(1)]), "customs": .array([]),
            "roles": .object(roles), "sets": [:], "textures": .array([]), "categories": .array([]),
            "files": .strings(["light_param/B.txt", "light_param/a.txt"]), "chinese": .array([]), "archives": [:],
        ]
        try assets.save(source.appendingPathComponent("assets.json").path)
        let manifest = try overlay(mod, sprites: raw)
        try DeviceBase.write(folder, files: [], occupied: Set(Self.slots), ledger: ledger,
                             mounts: ["romfs"], manifest: manifest,
                             costumes: ["MIK": .array([.int(1)]), "LUK": .array([.int(1)])])
        let base = try DeviceBase(folder), inputs = base.inputs
        let product = try Product(parent: nil, rom: inputs.rom, assets: [:],
                                  doc: JSON.read(mod.appendingPathComponent("manifest.json").path),
                                  rules: packRules["RULES"].merging(["offlineTestOnly": .bool(true)]), songs: [])
        let romfs = try inventory(inputs.rom.path)
        let catalog = DeviceCatalog(inputs: inputs, mod: mod, manifest: manifest, product: product,
                                    romfs: Set(romfs.map { Data($0.utf8) }), font: font, sprites: sprites)
        library = DeviceLibrary(root: mods, base: base, catalog: catalog)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func pack(_ name: String, charts: [Int], badAudio: Int? = nil, fields: [String] = []) throws -> URL {
        let folder = root.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try Data("id = \"\(name)\"\nname = \"\(name)\"\n".utf8).writeFile(folder.appendingPathComponent("config.toml"))
        let rom = folder.appendingPathComponent("rom"), ids = charts.indices.map { 101 + $0 }
        var db = ""
        for (id, variant) in zip(ids, charts) {
            db += """
            pv_\(id).difficulty.easy.0.edition=0
            pv_\(id).difficulty.easy.0.level=PV_LV_01_0
            pv_\(id).difficulty.easy.0.script_file_name=rom/script/pv_\(id)_easy.dsc
            pv_\(id).difficulty.easy.0.script_format=0x14050921
            pv_\(id).difficulty.easy.0.version=1
            pv_\(id).difficulty.easy.length=1
            pv_\(id).movie_file_name=rom/movie/pv_\(id).usm
            pv_\(id).song_file_name=rom/sound/song/pv_\(id).ogg
            pv_\(id).song_name=甲

            """
            for field in fields { db += "pv_\(id).\(field)\n" }
            let chart = Data.words([0x14050921,1,0,25,67,1,68,1,58,1200,6,1,120000+variant,86000,0,220000,500,0,1,100000,32,0])
            try chart.writeFile(rom.appendingPathComponent("script/pv_\(id)_easy.dsc"))
            try (id == badAudio ? Data("bad".utf8) : sine).writeFile(rom.appendingPathComponent("sound/song/pv_\(id).ogg"))
            try Self.cover(id).writeFile(rom.appendingPathComponent("2d/spr_sel_pv\(id).farc"))
        }
        try Data(db.utf8).writeFile(rom.appendingPathComponent("mod_pv_db.txt"))
        try Self.thumbnails(ids).writeFile(rom.appendingPathComponent("2d/spr_sel_pvtmb.farc"))
        return folder
    }

    func folder(_ name: String) throws -> URL {
        let folder = root.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try Data("id = \"\(name)\"\n".utf8).writeFile(folder.appendingPathComponent("config.toml"))
        return folder
    }

    func addCostumes(_ suits: [(source: Int, cos: Int)], to folder: URL, item: Int = 1, chara: String = "MIKU") throws {
        let rom = folder.appendingPathComponent("rom")
        let modules = suits.map { ["id": String($0.source), "chara": chara, "cos": "COS_\($0.cos)"] }
        let cos = suits.map { ["id": String($0.cos - 1), "item.length": "1", "item.0": String(item)] }
        let menu = propertyTable([("module", "data_list.length", modules)])
        let roles = propertyTable([("cos", "length", cos), ("item", "length", [])])
        try writeArchive([("gm_module_id.bin", [menu])], to: rom.appendingPathComponent("mod_gm_module_tbl.farc"),
                         compressed: true)
        let table = chara.prefix(3).lowercased() + "itm_tbl.txt"
        try writeArchive([(table, [roles])], to: rom.appendingPathComponent("mod_chritm_prop.farc"), compressed: true)
    }

    func addFiles(_ paths: [String], to folder: URL) throws {
        for path in paths { try Data(path.utf8).writeFile(folder.appendingPathComponent("rom/" + path)) }
    }

    private static func tables(_ source: URL) throws {
        let rom = source.appendingPathComponent("rom")
        let miku = Data("cos.0.id=0\ncos.1.id=2\n".utf8), luka = Data("cos.0.id=0\n".utf8)
        for path in [switchRoot + "chritm_prop.farc", "rom_ps4_patch/rom/chritm_prop.farc",
                     "rom_ps4_dlc/rom/mdata_chritm_prop.farc"] {
            try writeArchive([("mikitm_tbl.txt", [miku]), ("lukitm_tbl.txt", [luka])],
                             to: rom.appendingPathComponent(path), compressed: true)
        }
        try Data("pv_500.song_name=乙\n".utf8).writeFile(rom.appendingPathComponent(databasePath))
        try packList(Data("pv_list.0.id=500\npv_list.data_list.length=1\n".utf8))
            .writeFile(rom.appendingPathComponent(listPath))
    }

    private static func font(_ source: URL) throws -> ChineseFont {
        var raw = Data(count: 1024)
        raw.put(0, [0x33484d46,0,20,32])
        for i in 0..<20 {
            let header = 128 + 32*i, offset = 768 + 8*i
            raw.put(32 + 4*i, [header])
            raw.put(header, [i,0,0,0,0,1,offset])
            raw.put(offset, [0x10041,18 << 24])
        }
        raw.put(128 + 32*18 + 20, [2,960])
        for (i, char) in "甲乙".unicodeScalars.enumerated() {
            raw.put(960 + 8*i, [Int(char.value), i | (1 << 16) | (34 << 24)])
        }
        try farcPack("fontmap.bin", raw).writeFile(source.appendingPathComponent("rom/" + String(fontPath.dropFirst(6))))
        return try ChineseFont(raw)
    }

    private static func cover(_ id: Int) throws -> Data {
        let tex = texture(4,4,2,Data.words(Array(repeating: 0xff0000ff, count: 16)))
        let rect = rectangle(0,0,0,4,4,4,4)
        let raw = spriteData([("MERGE_D5COMP_0",tex), ("MERGE_D5COMP_1",tex)],
                             ["BG","JK","LOGO"].map { ("SONG_\($0)\(id)",rect) })
        return try farcPack("spr_sel_pv\(id).bin", raw)
    }

    private static func thumbnails(_ ids: [Int]) throws -> Data {
        let rect = rectangle(0,2,2,128,64,132,68)
        let raw = spriteData([("TEX",texture(132,68,9,Data(count: 132*68)))], ids.map { (String($0),rect) })
        return try farcPack("spr_sel_pvtmb.bin", raw)
    }

    private static func art(_ source: URL) throws -> (Data, SharedSprites) {
        var groups = (0..<jpSets).map { SpriteGroup($0,"G\($0)","g\($0).bin",$0) }
        groups[3915] = SpriteGroup(3915,"SPR_SEL_PVTMB","spr_sel_pvtmb.bin",3915)
        let raw = try SpriteDB(groups, (0..<16).map { SpriteRow($0,"S\($0)",$0) }).serialized()
        let rect = rectangle(0,0,0,4,4,4,4)
        let pages = (0..<jpShape[0]).map { ("MERGE_D5COMP_\($0)",texture(4,4,9,Data(count: 16))) }
        let atlas = spriteData(pages, (0..<jpShape[1]).map { (String(format: "%03d", $0),rect) })
        let archive = try farcPack("spr_sel_pvtmb.bin", atlas)
        try atlas.writeFile(source.appendingPathComponent("jp/spr_sel_pvtmb.bin"))
        for folder in ["rom_switch", "rom_switch_cn"] {
            let dir = source.appendingPathComponent("rom/\(folder)/rom/2d")
            try raw.writeFile(dir.appendingPathComponent("spr_db.bin"))
            try archive.writeFile(dir.appendingPathComponent("spr_sel_pvtmb.farc"))
        }
        try raw.writeFile(source.appendingPathComponent("rom/" + spriteSource))
        return (raw, SharedSprites(databaseHash: sha256(raw), archiveHash: sha256(archive), atlasHash: sha256(atlas)))
    }
}
