import Foundation
import Testing
@testable import PJDModKit

private let song = """
pv_111.difficulty.easy.0.edition=0
pv_111.difficulty.easy.0.level=PV_LV_01_0
pv_111.difficulty.easy.0.script_file_name=rom/script/pv_111_easy.dsc
pv_111.difficulty.easy.0.script_format=0x14050921
pv_111.difficulty.easy.0.version=1
pv_111.difficulty.easy.length=1
pv_111.movie_file_name=rom/movie/pv_111.usm
pv_111.song_file_name=rom/sound/song/pv_111.ogg
pv_111.song_name=Demo pv_111=A
"""
private let base = song.replacingOccurrences(of: "pv_111", with: "pv_010")
    .replacingOccurrences(of: "01_0", with: "02_5")
    .replacingOccurrences(of: ".usm", with: ".mp4")
    .replacingOccurrences(of: "Demo pv_010=A", with: "Test\n")

private func bytes(_ s: String) -> Data { Data(s.utf8) }
private let original = bytes("# comment\r\npv_005.new_key=A\npv_005.new_key=B")
private let rows = bytes("# synthetic\npv_list.0.id=8\npv_list.0.unknown=A\npv_list.0.unknown=B\n")

private final class Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var rom: URL { root.appendingPathComponent("romfs") }
    var dlc: URL { root.appendingPathComponent("dlc") }
    let one: Data
    let two: Data
    let refs: [String: String]

    init(large: Bool = false) throws {
        (one, refs) = try extractSong(bytes(song), 111, 10)
        two = try extractSong(bytes(song), 111, 11).0
        try FileManager.default.createDirectory(at: dlc, withIntermediateDirectories: true)
        let list = large ? bytes("pv_list.0.id=10\n") : rows
        for (name, data) in [
            (databasePath, large ? bytes(base) : original),
            (fieldPath, bytes(large ? "pv_010.field.length=0\n" : "pv_006.unknown=1")),
            (listPath, try packList(list + bytes("pv_list.data_list.length=1\n"))),
        ] {
            let path = rom.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: path)
        }
        if !large {
            try bytes("pv_007.bpm=130\n").write(to: dlc.appendingPathComponent("sample_pv_db.txt"))
            let stream: [Int32] = [0x14050921, 1,0,25,67,1,68,1,58,1200,6,1,120000,86000,-360,220000,500,-2,1,100000,32,0]
            try stream.withUnsafeBytes { try Data($0).write(to: rom.appendingPathComponent("pv_009_easy.dsc")) }
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func merge(_ db: [Data], _ fields: [Data] = [], list: Bool = false) throws -> [String: Data] {
        try mergeCatalog(rom, [dlc], display: dlc.path, db: db, fields: fields, includeList: list)
    }
}

struct CatalogTests {
    @Test func skipsBadPVRowsAndUsesLastValue() throws {
        let data = bytes("pv_005.song_name=A\npv_005.bpm\npv_5.bpm=120\npv_009.song_name=")
            + Data([255]) + bytes("\npv_bad.key=B\npv_005.song_name=B")
        var issues = [PVIssue]()
        let parsed = try parsePV(data, "sample") { issues.append($0) }
        #expect(issues.map(\.line) == [2, 3, 4, 5, 6])
        #expect(issues.map(\.number) == [5, 5, 9, nil, 5])
        #expect(issues.map(\.key) == [nil, nil, nil, nil, "song_name"])
        #expect(parsed.songs == [5: ["song_name": "B"]])
        let error = #expect(throws: ModKitError.self) { try parsePV(data, "sample") }
        #expect(error?.message == "sample:2: malformed PV record")
    }

    @Test func mergeAndLosslessPrefix() throws {
        let f = try Fixture()
        #expect(try reservedIDs(f.rom, [f.dlc], display: f.dlc.path) == Set(5..<10))
        #expect(f.one.range(of: bytes("pv_010.song_name=Demo pv_111=A")) != nil)
        #expect(f.refs["rom/movie/pv_111.usm"] == "rom/movie/pv_010.mp4")
        let out = try f.merge([f.one, f.two], [bytes("pv_010.field.length=0")], list: true)
        #expect(out[databasePath] == original + bytes("\r\n") + f.one + bytes("\r\n") + f.two)
        #expect(out[fieldPath] == bytes("pv_006.unknown=1\npv_010.field.length=0"))
        let raw = try unpackList(out[listPath]!)
        #expect(raw.starts(with: rows))
        #expect(try listIDs(raw) == [8, 10, 11])
        #expect(raw.range(of: bytes("pv_list.2.easy.0.edition=0\n")) != nil)
        #expect(try Data(contentsOf: f.rom.appendingPathComponent(databasePath)) == original)
        #expect(try Set(f.merge([f.one]).keys) == [databasePath])
    }

    @Test func rejectReservedDuplicateAndFieldConflicts() throws {
        let f = try Fixture()
        for parts in [[try extractSong(bytes(song), 111, 7).0], [f.one, f.one], [bytes(song)]] {
            #expect(throws: ModKitError.self) { try f.merge(parts) }
        }
        for field in ["pv_010.field.01.stage=FOO", "pv_011.field.length=0"] {
            #expect(throws: ModKitError.self) { try f.merge([f.one], [bytes(field)]) }
        }
        #expect(try Data(contentsOf: f.rom.appendingPathComponent(databasePath)) == original)
    }

    @Test func lowPVInsertAndUnorderedInput() throws {
        let f = try Fixture()
        let low = try extractSong(bytes(song), 111, 4).0
        let fragment = Data(low.lines().reversed().joined(separator: [10])) + Data([10])
        let result = try f.merge([f.two, fragment, f.one])[databasePath]!
        #expect(result.range(of: low + bytes("\npv_005.new_key=A\npv_005.new_key=B")) != nil)
        #expect(result.suffix(f.one.count + f.two.count + 2) == f.one + bytes("\r\n") + f.two)
        let invalid = try extractSong(bytes(song), 111, 1000).0
        do {
            _ = try f.merge([invalid])
            Issue.record("accepted PV1000")
        } catch let error as ModKitError { #expect(error.message.contains("enumeration")) }
    }

    @Test func strictExtraction() throws {
        for bad in [song.replacingOccurrences(of: "rom/movie", with: "../movie"),
                    song.replacingOccurrences(of: "length=1", with: "length=2"),
                    song + "\npv_111.song_name=Other", song + "\npv_111.mdata.flag=2",
                    song + "\npv_111.motion.01=PV111", song.replacingOccurrences(of: ".dsc", with: ".csv")] {
            #expect(throws: ModKitError.self) { try extractSong(bytes(bad), 111, 10) }
        }
        let multi = "pv_001.song_name=unrelated\n" + song.replacingOccurrences(of: "\n", with: "\r\n")
        let single = try extractSong(bytes(multi), 111, 10).0
        let one = try extractSong(bytes(song), 111, 10).0
        #expect(single == bytes(String(decoding: one, as: UTF8.self).replacingOccurrences(of: "\n", with: "\r\n")))
    }

    @Test func rejectCorruptLegacyMember() throws {
        let f = try Fixture()
        let good = try Data(contentsOf: f.rom.appendingPathComponent(listPath))
        for bad in [good.dropLast(), good + bytes("x"), bytes("FARC") + good.dropFirst(4), good.dropLast() + Data([255])] {
            #expect(throws: ModKitError.self) { try unpackList(bad) }
        }
        #expect(throws: ModKitError.self) { try listIDs(rows + bytes("pv_list.data_list.length=2\n")) }
    }

    @Test func inactiveMetadataRekeyedWithoutMaterializingGhostDsc() throws {
        let data = base + """
        pv_010.difficulty.hard.0.script_file_name=rom/script/pv_010_hard.dsc
        pv_010.difficulty.hard.0.script_format=0x15122517
        pv_010.difficulty.hard.length=0
        pv_010.mdata.flag=1

        """
        let (part, refs) = try extractSong(bytes(data), 10, 716)
        #expect(part.range(of: bytes("pv_716_hard.dsc")) != nil)
        #expect(part.range(of: bytes("pv_716.mdata.flag=1")) != nil)
        #expect(refs["rom/script/pv_010_hard.dsc"] == nil)
        do {
            _ = try extractSong(bytes(data.replacingOccurrences(of: "15122517", with: "17000000")), 10, 716)
            Issue.record("accepted script_format")
        } catch let error as ModKitError { #expect(error.message.contains("script_format")) }
    }

    @Test func alternatePaths() throws {
        let data = base + """
        pv_010.another_song.0.name=Original
        pv_010.another_song.1.name=Test version
        pv_010.another_song.1.song_file_name=rom/sound/song/pv_010_test.ogg
        pv_010.another_song.length=2

        """
        let (part, refs) = try extractSong(bytes(data), 10, 300)
        let target = "rom/sound/song/pv_300_test.ogg"
        #expect(refs["rom/sound/song/pv_010_test.ogg"] == target)
        #expect(try alternateFiles(parsePV(part, "test").songs[300]!) == [target])
        for (old, new) in [("010_test","001_test"),("length=2","length=3"),("1.song_file_name","1.name_en")] {
            #expect(throws: ModKitError.self) { try extractSong(bytes(data.replacingOccurrences(of: old, with: new)), 10, 300) }
        }
    }

    @Test func moreThan300ListRecords() throws {
        let f = try Fixture(large: true)
        let extra = 330..<680
        let db = try extra.map { try extractSong(bytes(base), 10, $0).0 }
        let out = try f.merge(db, list: true)
        #expect(try out == f.merge(db.reversed(), list: true))
        #expect(try listIDs(unpackList(out[listPath]!)) == Set(extra).union([10]))
        #expect(try parsePV(out[databasePath]!, "merged").songs.count == 351)
        #expect(try Data(contentsOf: f.rom.appendingPathComponent(databasePath)) == bytes(base))
    }

    @Test func edenArchiveHeadersMatchTheLockedPreset() throws {
        let raw = bytes("synthetic member")
        for archive in try [packList(raw), farcPack("sprite.bin", raw)] {
            let start = try #require(archive.range(of: Data([31,139,8]))).lowerBound
            #expect(archive[start..<start+10] == Data([31,139,8,0,0,0,0,0,2,10]))
            #expect(try farcUnpack(archive).1 == raw)
        }
    }

    @Test func forcedCostumeNeedsItsBinding() throws {
        let data = bytes(song + """

        pv_111.performer.0.chara=MIK
        pv_111.performer.0.costume=1954
        pv_111.performer.0.pv_costume=1954
        """)
        let bindings = ["performer.0.costume": 154, "performer.0.pv_costume": 154]
        let (part, _) = try extractSong(data, 111, 10, bindings: bindings)
        let fields = try parsePV(part, "sample").songs[10]!
        #expect(fields["performer.0.costume"] == "154")
        #expect(fields["performer.0.pv_costume"] == "154")
        let error = #expect(throws: ModKitError.self) { try extractSong(data, 111, 10) }
        #expect(error?.message == "<pv_db>:pv_111: unbound costume")
    }

    @Test func wrongRoleFails() throws {
        do {
            try validateSong(["performer.0.chara":"NER", "performer.0.costume":"451", "performer.0.pv_costume":"451"], "test")
            Issue.record("accepted costume")
        } catch let error as ModKitError { #expect(error.message.contains("unbound costume")) }
    }
}

extension CatalogTests {
    @Test func longSourceNumbers() throws {
        let f = try Fixture(large: true)
        let mods = f.root.appendingPathComponent("mods")
        let ids = [12345, 12345678]
        let tex = texture(4, 4, 2, Data.words(Array(repeating: 0xff0000ff, count: 16)))
        let rect = rectangle(0, 0, 0, 4, 4, 4, 4)
        let chart: [Int32] = [0x14050921,1,0,25,67,1,68,1,58,1200,6,1,120000,86000,-360,220000,500,-2,1,100000,32,0]
        for pv in ids {
            let dir = mods.appendingPathComponent("pack\(pv)")
            try bytes("name = \"Sample\(pv)\"\n").writeFile(dir.appendingPathComponent("config.toml"))
            let fields = song.replacingOccurrences(of: "pv_111", with: "pv_\(pv)")
            try bytes(fields).writeFile(dir.appendingPathComponent("rom/mod_pv_db.txt"))
            try chart.withUnsafeBytes { try Data($0).writeFile(dir.appendingPathComponent("rom/script/pv_\(pv)_easy.dsc")) }
            try sine.writeFile(dir.appendingPathComponent("rom/sound/song/pv_\(pv).ogg"))
            let cover = spriteData([("MERGE_D5COMP_0",tex), ("MERGE_D5COMP_1",tex)],
                                   ["BG","JK","LOGO"].map { ("SONG_\($0)\(pv)",rect) })
            try farcPack("spr_sel_pv\(pv).bin", cover).writeFile(dir.appendingPathComponent("rom/2d/spr_sel_pv\(pv).farc"))
            let thumbs = spriteData([("TEX",texture(132,68,9,Data(count:132*68)))],
                                    [(String(pv),rectangle(0,2,2,128,64,132,68))])
            try farcPack("spr_sel_pvtmb.bin", thumbs).writeFile(dir.appendingPathComponent("rom/2d/spr_sel_pvtmb.farc"))
        }
        let inbox = try discoverInbox(mods, scratch: f.root)
        #expect(try inbox.map { try $0["pv"].integer } == ids)
        var loaded = [LoadedPack]()
        for (i, entry) in inbox.enumerated() {
            let folder = try URL(fileURLWithPath: entry["folder"].text)
            let item = try #require(discoverSongs(folder).first)
            let job = try SongConversion(item, slot: .int(983+i), root: f.root, bindings: [:])
            let choice = try job.convert(media: f.root.appendingPathComponent("media"),
                                         movies: f.root.appendingPathComponent("movies"),
                                         out: f.root.appendingPathComponent("ready/songs/\(item.pid)"))
            loaded.append(try loadPack(f.root, choice: choice))
        }
        let catalog = try f.merge(loaded.map(\.part), list: true)
        let songs = try parsePV(catalog[databasePath]!, "merged").songs
        var groups = (0..<3916).map { SpriteGroup($0+1, "SPR_TEST_\($0)", "s\($0).bin", $0) }
        groups[3915] = SpriteGroup(3916, "SPR_SEL_PVTMB", "spr_sel_pvtmb.bin", 3915)
        let db = SpriteDB(groups, [SpriteRow(42, "SPR_TEST_1_A", 1 << 16)])
        let atlas = spriteData((0..<4).map { ("MERGE_D5COMP_\($0)",tex) }, (0..<258).map { ("old\($0)",rect) })
        let files = try Dictionary(uniqueKeysWithValues: appendArt(db, atlas, loaded.map(\.art), jpShape, wide: false))
        let sprites = try SpriteDB(files["rom_switch/rom/2d/spr_db.bin"]!)
        for (i, source) in ids.enumerated() {
            let slot = 983+i
            #expect(songs[slot]?["difficulty.easy.0.script_file_name"] == "rom/script/pv_\(slot)_easy.dsc")
            #expect(songs[slot]?["movie_file_name"] == "rom/movie/pv_\(slot).mp4")
            #expect(songs[slot]?["song_file_name"] == "rom/sound/song/pv_\(slot).ogg")
            let file = try #require(files["rom_switch/rom/2d/spr_sel_pv\(slot).farc"])
            #expect(try farcUnpack(file).0 == "spr_sel_pv\(slot).bin")
            #expect(try Artwork(file).sprites.map(\.name) == ["SONG_BG\(source)","SONG_JK\(source)","SONG_LOGO\(source)"])
            #expect(sprites.groups[3916+i].file == "spr_sel_pv\(slot).bin")
            for kind in ["BG", "JK", "LOGO"] {
                #expect(sprites.rows.contains { $0.name == "SPR_SEL_PV\(slot)_SONG_\(kind)\(slot)" })
            }
            #expect(sprites.rows.contains { $0.name == "SPR_SEL_PVTMB_\(slot)" })
        }
    }
}
