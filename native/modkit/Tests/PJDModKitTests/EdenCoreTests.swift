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
}
