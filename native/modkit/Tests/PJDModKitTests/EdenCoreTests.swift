import Foundation
import Testing
@testable import PJDModKit

struct EdenCoreTests {
    @Test func alignsWithExtreme() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let part = #"{"format":"pjdios-device-core/1","lyrics":{"12":[[250,"甲"],[900,""],[1100,"甲"]]}}"#
        try Data(part.utf8).writeFile(folder.appendingPathComponent("part.json"))
        let core = try EdenCore(folder, songs: ["test"])
        var additions = Additions()
        additions.identities = [try SongIdentity(["key": .string("test/pv-12"), "slot": .int(800), "charts": [:]])]
        additions.parts = [Data("pv_800.song_name=乙\r\n".utf8)]
        for (level, start) in [("extreme", 600), ("easy", 100)] {
            let file = folder.appendingPathComponent(level)
            try Data.words([0x14050921, 1, start, 25, 1, 3000, 32, 0]).writeFile(file)
            additions.media["rom_switch/\(level)"] = (file, "")
            additions.fields[800, default: [:]]["difficulty.\(level).0.script_file_name"] = level
        }
        let (charts, _) = try core.addLyrics(to: &additions)
        #expect(charts["rom_switch/extreme"] == Data.words([
            0x14050921, 1, 250, 24, 1, 0xffffffff, 1, 600, 25, 1, 900, 24, 0, 0xffffffff,
            1, 1100, 24, 1, 0xffffffff, 1, 3000, 32, 0,
        ]))
        #expect(charts["rom_switch/easy"] == Data.words([
            0x14050921, 1, 0, 24, 1, 0xffffffff, 1, 100, 25, 1, 400, 24, 0, 0xffffffff,
            1, 600, 24, 1, 0xffffffff, 1, 3000, 32, 0,
        ]))
    }

    private func receive(_ folder: URL, into f: DeviceFixture) throws -> JSON {
        let result = try f.library.importSource(folder, available: .max, media: f.media, imported: "")
        let pack = try #require(result["packs"].items.first)
        try #require(pack["result"].text == "imported", "\(pack.pythonString)")
        return pack
    }

    private func importCore(_ f: DeviceFixture) throws {
        let folder = try f.folder("core")
        let config = "name = \"Eden Project - Core\"\nauthor = \"甲\""
        try Data(config.utf8).write(to: folder.appendingPathComponent("config.toml"))
        let words = #"lyrics = [{time = 00:00:00.2, text = "乙"}]"#
        try Data(words.utf8).writeFile(folder.appendingPathComponent("lyrics_eden/101_cn.toml"))
        _ = try receive(folder, into: f)
    }

    private func importSong(_ f: DeviceFixture, _ variant: Int, author: String, both: Bool) throws -> Int {
        let folder = try f.pack("test\(variant)", charts: [variant], fields: [
            "difficulty.extreme.length=1", "difficulty.extreme.0.edition=0", "difficulty.extreme.0.version=1",
            "difficulty.extreme.0.level=PV_LV_01_0",
            "difficulty.extreme.0.script_file_name=rom/script/pv_101_extreme.dsc",
            "lyric.007=甲", "lyric_en.007=A",
        ])
        let config = "name = \"test\(variant)\"\nauthor = \"\(author)\""
        try Data(config.utf8).write(to: folder.appendingPathComponent("config.toml"))
        let easy = folder.appendingPathComponent("rom/script/pv_101_easy.dsc")
        var chart = try Data(contentsOf: easy)
        chart.insert(contentsOf: Data.words([24, 7, 0xffffffff]), at: chart.count - 16)
        try chart.write(to: folder.appendingPathComponent("rom/script/pv_101_extreme.dsc"))
        if both { try chart.write(to: easy) }
        return try receive(folder, into: f)["songs"].items[0]["slot"].integer
    }

    @Test func replacesWholeSongForSameAuthorOnly() throws {
        let f = try DeviceFixture()
        let partial = try importSong(f, 1, author: "甲", both: false)
        let complete = try importSong(f, 2, author: "甲", both: true)
        let other = try importSong(f, 3, author: "乙", both: false)
        try importCore(f)
        try f.library.apply(mounted: [])
        let rom = f.mods.appendingPathComponent("Layers/1/romfs")
        let db = try parsePV(Data(contentsOf: rom.appendingPathComponent(databasePath)), "db").songs
        #expect(db[partial]?["lyric.001"] == "乙")
        #expect(db[partial]?["lyric.007"] == nil)
        #expect(db[partial]?["lyric_en.007"] == nil)
        #expect(db[complete]?["lyric.007"] == "甲")
        #expect(db[other]?["lyric.007"] == "甲")
        func lyrics(_ slot: Int) throws -> [[Int]] {
            try ["easy", "extreme"].map { level in
                let path = rom.appendingPathComponent("rom_switch/rom/script/pv_\(slot)_\(level).dsc")
                return try inspectDSC(Data(contentsOf: path)).lyrics
            }
        }
        #expect(try lyrics(partial) == [[1], [1]])
        #expect(try lyrics(complete) == [[7], [7]])
        #expect(try lyrics(other) == [[], [7]])
    }

    @Test func coreAloneWaitsForSongs() throws {
        let f = try DeviceFixture()
        try importCore(f)
        #expect(try f.library.list()["pending"].boolean == false)
        try f.library.apply(mounted: [])
        #expect(try DeviceLibrary.layerRecords(f.mods)[0] == nil)
        let slot = try importSong(f, 1, author: "甲", both: false)
        try f.library.apply(mounted: [])
        let db = f.mods.appendingPathComponent("Layers/1/romfs/" + databasePath)
        #expect(try parsePV(Data(contentsOf: db), "db").songs[slot]?["lyric.001"] == "乙")
    }

    private let pins: [CorePin] = [
        (500, "pv_500_a.ogg", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        (500, "pv_500_b.ogg", "4bdd0bbfe3f4c52cc2c8ff02f1fef29663dd9938f230304915805af1fa71e968"),
    ]
    private let original = """
    # keep
    pv_500.performer.0.chara=MIK
    pv_500.song_name=甲
    pv_500.song_name_en=A
    """

    private func voicePart(_ f: DeviceFixture, first: String = "abc") throws -> (URL, JSON, [String]) {
        let folder = try f.folder("core"), out = f.mods.appendingPathComponent("ready/core/core")
        let db = """
        pv_500.another_song.1.name=丙
        pv_500.another_song.1.song_file_name=rom/sound/song/pv_500_b.ogg
        pv_500.another_song.2.song_file_name=rom/sound/song/pv_500_other.ogg
        pv_500.another_song.3.name=乙
        pv_500.another_song.3.song_file_name=ROM/SOUND/SONG/PV_500_A.OGG
        pv_500.another_song.3.vocal_chara_num=RIN
        pv_500.another_song.3.other=ignored
        """
        try Data(db.utf8).writeFile(folder.appendingPathComponent("rom/mod_pv_db.txt"))
        try Data(first.utf8).writeFile(folder.appendingPathComponent("rom/sound/song/pv_500_a.ogg"))
        try Data("abc2".utf8).writeFile(folder.appendingPathComponent("rom/sound/song/pv_500_b.ogg"))
        let (counts, notes) = try convertCore(folder, to: out, pins: pins)
        return (out, counts, notes)
    }

    @Test func voicesFollowPins() throws {
        let f = try DeviceFixture()
        let (out, counts, notes) = try voicePart(f)
        #expect(try counts["voices"].integer == 2)
        #expect(notes == ["另有 1 条原版歌的另唱没有核对过节奏，没有收"])
        let core = try EdenCore(out, songs: [])
        #expect(core.voices.map(\.file) == ["pv_500_a.ogg", "pv_500_b.ogg"])
        #expect(core.voices.map(\.fields) == [["name": "乙", "vocal_chara_num": "RIN"], ["name": "丙"]])
    }

    @Test func changedVoiceNotImported() throws {
        let f = try DeviceFixture()
        let (out, _, _) = try voicePart(f, first: "abd")
        let core = try EdenCore(out, songs: [])
        #expect(core.voices.map(\.file) == ["pv_500_b.ogg"])
        #expect(!exists(out.appendingPathComponent("pv_500_a.ogg")))
    }

    @Test func voicesOnlyAddRows() throws {
        let f = try DeviceFixture()
        let (out, _, _) = try voicePart(f)
        let core = try EdenCore(out, songs: [])
        let expected = """
        # keep
        pv_500.another_song.0.name=甲
        pv_500.another_song.0.name_en=A
        pv_500.another_song.0.vocal_chara_num=MIK
        pv_500.another_song.1.name=乙
        pv_500.another_song.1.song_file_name=rom/sound/song/pv_500_a.ogg
        pv_500.another_song.1.vocal_chara_num=RIN
        pv_500.another_song.2.name=丙
        pv_500.another_song.2.song_file_name=rom/sound/song/pv_500_b.ogg
        pv_500.another_song.length=3
        pv_500.performer.0.chara=MIK
        pv_500.song_name=甲
        pv_500.song_name_en=A
        """
        #expect(try core.addVoices(to: Data(original.utf8)) == Data(expected.utf8))
    }

    @Test func voicesWithoutSongPacks() throws {
        let f = try DeviceFixture()
        let (out, counts, _) = try voicePart(f)
        let hash = try digest(out.appendingPathComponent("part.json").path)
        let pack: JSON = ["id": .string("core"), "author": .string("甲"), "songs": .array([]),
                          "core": counts, "parts": ["core": .string(hash)]]
        try pack.save(f.mods.appendingPathComponent("Packs/core/pack.json").path)
        try Data(original.utf8).write(to: f.library.catalog.product.rom.appendingPathComponent(databasePath))
        try f.library.apply(mounted: [])
        let rom = f.mods.appendingPathComponent("Layers/1/romfs")
        let db = try parsePV(Data(contentsOf: rom.appendingPathComponent(databasePath)), "db")
        #expect(db.songs[500]?["another_song.length"] == "3")
        let audio = rom.appendingPathComponent("rom_switch/rom/sound/song")
        #expect(try Data(contentsOf: audio.appendingPathComponent("pv_500_a.ogg")) == Data("abc".utf8))
        #expect(try Data(contentsOf: audio.appendingPathComponent("pv_500_b.ogg")) == Data("abc2".utf8))
        try f.library.setEnabled("core", enabled: false)
        try f.library.apply(mounted: [])
        #expect(try DeviceLibrary.layerRecords(f.mods)[0] == nil)
        #expect(!exists(rom))
    }
}
