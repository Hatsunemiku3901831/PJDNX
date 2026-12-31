import Foundation
import Testing
@testable import PJDModKit

private final class SpriteFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var rom: URL { root.appendingPathComponent("game/romfs") }
    var mod: URL { root.appendingPathComponent("MOD") }
    var original: URL { rom.appendingPathComponent("rom_switch_cn/rom/2d") }
    var localized: URL { mod.appendingPathComponent("romfs/rom_switch_cn/rom/2d") }
    var source: URL { mod.appendingPathComponent("romfs/rom_switch/rom/2d") }
    let sprites: SharedSprites

    init() throws {
        var groups = (0..<3916).map { SpriteGroup($0, "SPR_\($0)", "spr_\($0).bin", $0) }
        groups[3915] = SpriteGroup(3915, "SPR_SEL_PVTMB", "spr_sel_pvtmb.bin", 3915)
        let db = try SpriteDB(groups, []).serialized()
        let textures = (0..<5).map { ("MERGE_D5COMP_\($0)", texture(4,4,9,Data(count:16))) }
        let labels = (0..<258).map { (String(format: "%03d", $0), Data(count:40)) }
        let base = spriteData(Array(textures.prefix(4)), labels)
        let extra = spriteData(textures, labels + [("900",Data(count:40))])
        let archive = try farcPack("spr_sel_pvtmb.bin", base)
        sprites = SharedSprites(databaseHash: sha256(db), archiveHash: sha256(archive), atlasHash: sha256(base))
        try base.writeFile(root.appendingPathComponent("spr_sel_pvtmb.bin"))
        for folder in [original, rom.appendingPathComponent("rom_switch/rom/2d")] {
            try db.writeFile(folder.appendingPathComponent("spr_db.bin"))
            try archive.writeFile(folder.appendingPathComponent("spr_sel_pvtmb.farc"))
        }
        groups.append(SpriteGroup(3916,"SPR_SEL_PV900","spr_sel_pv900.bin",3916))
        var rows = [SpriteRow(0,"SPRTEX_SEL_PVTMB_MERGE_D5COMP_4",((3915 | 0x1000) << 16) | 4),
                    SpriteRow(1,"SPR_SEL_PVTMB_900",(3915 << 16) | 258)]
        for (i, kind) in ["BG","JK","LOGO"].enumerated() {
            rows.append(SpriteRow(i+2, "SPR_SEL_PV900_SONG_\(kind)900", (3916 << 16) | i))
        }
        try SpriteDB(groups, rows).wideSerialized().writeFile(source.appendingPathComponent("spr_db.bin"))
        try farcPack("spr_sel_pvtmb.bin", extra).writeFile(source.appendingPathComponent("spr_sel_pvtmb.farc"))
        try Data("cover".utf8).writeFile(source.appendingPathComponent("spr_sel_pv900.farc"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func apply() throws -> Set<String> {
        try Set(sprites.apply(mod, rom: rom, jp: root, sprites: rom.appendingPathComponent(spritePath)))
    }
}

func expectRejection(_ reason: String, _ body: () throws -> Void) throws {
    do {
        try body()
        Issue.record("accepted \(reason)")
    } catch let error as ModKitError { #expect(error.message.contains(reason)) }
}

struct ChineseArtTests {
    @Test func onlySharedResources() throws {
        let f = try SpriteFixture()
        let names: Set<String> = ["spr_db.bin", "spr_sel_pvtmb.farc"]
        let copies = try coverTables["SPRITES"]["copies"].strings.map { "romfs/" + $0 }
        #expect(try f.apply() == Set(names.map { "romfs/rom_switch_cn/rom/2d/" + $0 } + copies))
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: f.localized.path)) == names)
        for name in names {
            #expect(try Data(contentsOf: f.localized.appendingPathComponent(name)) == Data(contentsOf: f.source.appendingPathComponent(name)))
        }
        for copy in copies {
            #expect(try Data(contentsOf: f.mod.appendingPathComponent(copy))
                    == Data(contentsOf: f.source.appendingPathComponent("spr_db.bin")))
        }
        try expectRejection("existing CN") { _ = try f.apply() }
    }

    @Test func differentLocalizedOriginal() throws {
        let f = try SpriteFixture()
        try Data("localized".utf8).write(to: f.original.appendingPathComponent("spr_sel_pvtmb.farc"))
        try expectRejection("base differs") { _ = try f.apply() }
        #expect(!FileManager.default.fileExists(atPath: f.localized.path))
    }

    @Test func shadowedCover() throws {
        let f = try SpriteFixture()
        try Data().write(to: f.original.appendingPathComponent("spr_sel_pv900.farc"))
        try expectRejection("shadowed") { _ = try f.apply() }
    }

    @Test func wrongThumbnailIndex() throws {
        let f = try SpriteFixture()
        let file = f.source.appendingPathComponent("spr_db.bin")
        var db = try SpriteDB(Data(contentsOf: file), wide: true)
        db.rows[1] = SpriteRow(1,"SPR_SEL_PVTMB_900",3915 << 15)
        try db.serialized().write(to: file)
        try expectRejection("thumbnail reference") { _ = try f.apply() }
    }
}

struct ChineseFontTests {
    @Test func missingOnlyForImportedPack() throws {
        let f = try DeviceFixture(), rom = f.root.appendingPathComponent("romfs")
        let chart = Data.words([0x14050921, 1, 0, 25, 24, 1, 0xffffffff, 1, 100000, 32, 0])
        try chart.writeFile(rom.appendingPathComponent("chart.dsc"))
        let text = """
        pv_900.song_name=旧
        pv_901.song_name=A甲丙
        pv_901.lyric.001=乙啰丁
        pv_901.lyric.002=未
        """
        try Data(text.utf8).writeFile(rom.appendingPathComponent(databasePath))
        let songs: [JSON] = [
            ["key": .string("old/pv-1"), "slot": .int(900), "charts": [:]],
            ["key": .string("new/pv-1"), "slot": .int(901),
             "charts": ["script": ["declared_format": .int(0x14050921)]],
             "resources": ["script": .string("chart.dsc")]],
        ]
        let font = f.library.catalog.font
        #expect(try font.missing(f.root, songs: songs, imported: ["old"]) == ["旧"])
        #expect(try font.missing(f.root, songs: songs, imported: ["new"]) == ["丁", "丙"])
    }

    @Test func unknownMagic() throws {
        try expectRejection("unknown font map") { _ = try fontTables(Data("test".utf8)) }
    }

    @Test func denseFontLayout() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var raw = Data(count: 1024)
        raw.put(0, [0x33484d46, 0, 20, 32])
        for i in 0..<20 {
            let header = 128 + 32*i, offset = 768 + i*8
            raw.put(32 + i*4, [header])
            raw.put(header, [i, 0, 0, 0, 0, 1, offset])
            raw.put(offset, [0x10041, 18 << 24])
        }
        raw.put(128 + 32*18 + 20, [9, 944])
        raw.put(944, [0x10041, 18 << 24])
        for i in 0..<8 {
            raw.put(952 + (7-i)*8, [0x4e00 + i, i%4 | ((i/4) << 8) | (1 << 16) | (34 << 24)])
        }
        let plan = try ChineseFont(raw).plan()
        #expect(plan.extra == ["↗", "█", "啰", "嚕", "嫲", "樑", "阇"])
        #expect(plan.cells == [
            [0, 4060, 0, 1476], [36, 4060, 36, 1476], [76, 4060, 76, 1476], [112, 4060, 112, 1476],
            [0, 4020, 0, 1436], [36, 4020, 36, 1436], [76, 4020, 76, 1436], [112, 4020, 112, 1436],
        ])
        var blocks = Set<Int>()
        for cell in plan.cells {
            let x = cell[2], y = cell[3], w = x % 76 == 0 ? 36 : 40, h = y % 76 == 32 ? 36 : 40
            #expect(cell.allSatisfy { $0 % 4 == 0 })
            #expect(x + w <= 4096 && y >= 0 && y + h <= 1512)
            for u in stride(from: x, to: x+w, by: 4) {
                for v in stride(from: y, to: y+h, by: 4) { #expect(blocks.insert(u + 4096*v).inserted) }
            }
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("romfs/" + switchRoot),
                                                withIntermediateDirectories: true)
        #expect(try applyFont(plan.files, to: root) == [fontPath])
        let (name, result) = try farcUnpack(Data(contentsOf: root.appendingPathComponent(fontPath)))
        #expect(name == "fontmap.bin")
        var expected = raw
        for index in [15, 17] {
            let header = 128 + index*32, offset = try result.word(header + 24)
            expected.put(header + 20, [17, offset])
            let first = 768 + index*8
            #expect(result[offset..<(offset+8)] == raw[first..<(first+8)])
            let rows = Data(result[(offset+8)..<(offset+136)])
            for i in 0..<8 {
                #expect(try rows.word(i*8) == 0x4e00 + i)
                #expect(Array(rows[(i*8+4)..<(i*8+8)]) == [UInt8(i%4), UInt8(68 + i/4), 1, 34])
            }
            #expect(try rows.word(120) == 0x1200b)
            #expect(Array(rows[124..<128]) == [14, 67, 0, 0])
        }
        let a = try result.word(128 + 15*32 + 24), b = try result.word(128 + 17*32 + 24)
        #expect(result[(a+8)..<(a+136)] == result[(b+8)..<(b+136)])
        #expect(result.prefix(raw.count) == expected)
    }
}
