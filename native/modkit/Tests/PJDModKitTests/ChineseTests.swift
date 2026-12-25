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
        try SpriteDB(groups, rows).serialized().writeFile(source.appendingPathComponent("spr_db.bin"))
        try farcPack("spr_sel_pvtmb.bin", extra).writeFile(source.appendingPathComponent("spr_sel_pvtmb.farc"))
        try Data("cover".utf8).writeFile(source.appendingPathComponent("spr_sel_pv900.farc"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func apply() throws -> Set<String> {
        try Set(sprites.apply(mod, rom: rom, jp: root, sprites: rom.appendingPathComponent(spritePath),
                              wide: false, fromJP: true))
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
        var db = try SpriteDB(Data(contentsOf: file))
        db.rows[1] = SpriteRow(1,"SPR_SEL_PVTMB_900",3915 << 16)
        try db.serialized().write(to: file)
        try expectRejection("thumbnail reference") { _ = try f.apply() }
    }
}

struct ChineseFontTests {
    @Test func coreLyricsYieldLastCellToTitle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = (0..<269).map { Unicode.Scalar(0x3400 + $0)! }
        let chars = first + "乙甲".unicodeScalars
        var raw = Data(count: 768 + 8 * chars.count)
        raw.put(0, [0x33484d46, 0, 20, 32])
        for i in 0..<20 {
            let header = 128 + 32 * i
            raw.put(32 + 4 * i, [header])
            raw.put(header, [i, 0, 0, 0, 0, i == 18 ? chars.count : 0, 768])
        }
        for (i, char) in chars.enumerated() { raw.put(768 + 8 * i, [Int(char.value), 0]) }
        let row: JSON = ["slot": .int(900), "key": .string("fixture/pv-1"),
                         "charts": ["script": ["declared_format": .int(0x14050921)]],
                         "resources": ["script": .string("chart.dsc")]]
        let chart = Data.words([0x14050921, 1, 0, 25, 24, 1, 0xffffffff, 1, 100000, 32, 0])
        try chart.writeFile(root.appendingPathComponent("romfs/chart.dsc"))
        let text = "pv_900.song_name=甲" + String(String.UnicodeScalarView(first)) + "\npv_900.lyric.001=乙"
        try Data(text.utf8).writeFile(root.appendingPathComponent("romfs/" + databasePath))
        let plan = try ChineseFont(raw).plan(root, catalog: [row], lenient: true, later: [900])
        let output = try #require(plan.raw)
        #expect(try fontTables(output)[15]?.subtracting(first) == ["甲"])
        #expect(plan.missing == ["乙"])
    }

    @Test func lenientFontKeepsFillingOtherGroups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = (0..<269).map { Unicode.Scalar(0x3400 + $0)! }
        let chars = first + "甲乙丙雪".unicodeScalars
        var raw = Data(count: 768 + 8 * chars.count)
        raw.put(0, [0x33484d46, 0, 20, 32])
        for i in 0..<20 {
            let header = 128 + 32 * i
            raw.put(32 + 4 * i, [header])
            raw.put(header, [i, 0, 0, 0, 0, i == 18 ? chars.count : 0, 768])
        }
        for (i, char) in chars.enumerated() {
            raw.put(768 + 8 * i, [Int(char.value), char == "雪" ? 1 : 0])
        }
        let font = try ChineseFont(raw)
        let catalog: [JSON] = [["slot": .int(900), "key": .string("fixture/pv-1"), "charts": [:]]]
        let db = root.appendingPathComponent("romfs/" + databasePath)
        let text = "pv_900.song_name=甲乙丙雪" + String(String.UnicodeScalarView(first))
        try Data(text.utf8).writeFile(db)
        let plan = try font.plan(root, catalog: catalog, lenient: true)
        let output = try #require(plan.raw)
        #expect(try fontTables(output)[15]?.subtracting(first) == ["丙", "雪"])
        #expect(plan.missing == ["乙", "甲"])
        try expectRejection("font space exhausted at U+4E59") { _ = try font.plan(root, catalog: catalog) }
        try Data((text + "未").utf8).write(to: db)
        #expect(try font.plan(root, catalog: catalog, lenient: true).missing == ["乙", "未", "甲"])
    }

    @Test func perTableCoveragePreservesDistinctCodepoints() throws {
        var data = Data(count:256)
        data.put(0, [0x33484d46,0,3,16,32,64,96])
        for (i, (index, char)) in [(15,"曖"),(17,"曖"),(18,"暧")].enumerated() {
            data.put(32+i*32, [index,0,0,0,0,1,128+i*8])
            data.put(128+i*8, [Int(char.unicodeScalars.first!.value)])
        }
        let result = try fontCoverage([900:["曖","暧"], 901:["曖","样"]], tables: fontTables(data))
        #expect(try result["18"]["affected"].items.map { try $0.integer } == [900,901])
        #expect(try result["15"]["missing"].text == "暧样")
        #expect(try result["15+18"].matches(["count": .int(1), "missing": .string("样"), "affected": .array([.int(901)])]))
        #expect(try result["all"].matches(result["15+18"]))
    }

    @Test func unknownMagic() throws {
        try expectRejection("unknown font map") { _ = try fontTables(Data("test".utf8)) }
    }

    @Test func appendOnlyAndBlockAlignment() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var raw = Data(count:1024)
        raw.put(0, [0x33484d46,0,20,32])
        for i in 0..<20 {
            let header = 128+32*i, offset = 768+i*8
            raw.put(32+i*4,[header])
            raw.put(header, [i,0,0,0,0,1,offset])
            raw.put(offset, [0x10041,18 << 24])
        }
        raw.put(128 + 32*18 + 20, [4,960])
        for (i, char) in "甲乙丙丁".unicodeScalars.enumerated() {
            raw.put(960 + i*8, [Int(char.value), i%2 | (i/2 << 8) | (1 << 16) | (34 << 24)])
        }
        let font = try ChineseFont(raw)
        let row: JSON = ["slot": .int(900), "key": .string("fixture/pv-1"),
                         "charts": ["script": ["declared_format": .int(0x14050921)]],
                         "resources": ["script": .string("chart.dsc")]]
        try JSON.array([row]).save(root.appendingPathComponent("catalog/songs.json").path)
        try Data.words([0x14050921,1,0,25,24,1,0xffffffff,1,100000,32,0]).writeFile(root.appendingPathComponent("romfs/chart.dsc"))
        let db = root.appendingPathComponent("romfs/" + databasePath)
        let text = "pv_900.song_name=A\npv_900.lyric.001=甲乙丙丁啰\u{200b}"
        try Data(text.utf8).writeFile(db)
        let plan = try font.plan(root), result = try #require(plan.raw)
        #expect(plan.extra == ["啰"])
        #expect(plan.cells.count == 4)
        #expect(try fontTables(result)[18] == fontTables(raw)[18])
        for index in [15,17] {
            #expect(try fontTables(result)[index] == Glyphs("A甲乙丙丁啰\u{200b}".unicodeScalars))
            let offset = try result.word(128 + 32*index + 24)
            #expect(result[offset..<(offset+8)] == raw[(768+8*index)..<(776+8*index)])
        }
        var occupied = Set<Int>()
        for cell in plan.cells {
            #expect(cell.allSatisfy { $0 % 4 == 0 })
            #expect(cell[3] + 40 <= 1512)
            for x in 0..<40 {
                for y in 0..<40 { occupied.insert(cell[2] + x + 4096 * (cell[3] + y)) }
            }
        }
        #expect(occupied.count == 4 * 40 * 40)
        #expect(try applyFont(plan.files(), to: root) == [fontPath])
        let packed = try farcUnpack(Data(contentsOf: root.appendingPathComponent(fontPath)))
        #expect(packed.0 == "fontmap.bin" && packed.1 == result)
        try Data((text + "未").utf8).write(to: db)
        try expectRejection("unreviewed") { _ = try font.plan(root).files() }
    }
}
