import Foundation
import Testing
@testable import PJDModKit

@Suite(.serialized)
struct DeviceSongFieldsTests {
    private let fixture: DeviceFixture

    init() throws {
        fixture = try DeviceFixture()
    }

    @Test func importsSceneSongAsCover() throws {
        try fixture.addSceneFacts()
        let folder = try fixture.pack("scene", charts: [1], fields: [
            "field.0.stage=STAGE_1", "motion.0=DANCE", "bpm=128", "songinfo.music=乙",
        ])
        try Data([0x43, 0x52, 0x49, 0x44]).writeFile(folder.appendingPathComponent("rom/movie/pv_101.usm"))
        let (song, fields) = try imported(folder)
        #expect(try song["pv"]["base"].text == "cover")
        #expect(fields["field.0.stage"] == nil)
        #expect(fields["motion.0"] == nil)
        #expect(fields["song_name"] == "甲")
        #expect(fields["bpm"] == "128")
        #expect(fields["songinfo.music"] == "乙")
    }

    @Test func renumbersAfterUnknownButton() throws {
        let folder = try fixture.pack("buttons", charts: [1], fields: [
            "difficulty.easy.1.edition=1", "difficulty.easy.1.level=PV_LV_02_0", "difficulty.easy.1.version=1",
            "difficulty.easy.1.script_file_name=rom/script/pv_101_easy_ex.dsc",
        ])
        let db = folder.appendingPathComponent("rom/mod_pv_db.txt")
        let rows = try String(contentsOf: db, encoding: .utf8)
        try rows.replacing("easy.length=1", with: "easy.length=2").write(to: db, atomically: false, encoding: .utf8)
        let scripts = folder.appendingPathComponent("rom/script")
        let unknown = Data.words([0x14050921, 1, 0, 25, 58, 1200, 6, 999, 120000, 86000, 0, 220000, 500, 0,
                                  1, 100000, 32, 0])
        try FileManager.default.moveItem(at: scripts.appendingPathComponent("pv_101_easy.dsc"),
                                         to: scripts.appendingPathComponent("pv_101_easy_ex.dsc"))
        try unknown.write(to: scripts.appendingPathComponent("pv_101_easy.dsc"))
        let (song, fields) = try imported(folder)
        #expect(try song["pv"]["charts"].strings == ["easy：用了 New Classics 的新音符"])
        #expect(fields["difficulty.easy.length"] == "1")
        #expect(fields["difficulty.easy.0.script_file_name"] == "rom/script/pv_101_easy_ex.dsc")
        #expect(fields["difficulty.easy.0.edition"] == "1")
        #expect(fields["difficulty.easy.1.script_file_name"] == nil)
    }

    @Test func rejectsSongWithoutPlayableCharts() throws {
        let folder = try fixture.pack("empty", charts: [1])
        let chart = Data.words([0x14050921, 1, 0, 25, 1, 100000, 32, 0])
        try chart.write(to: folder.appendingPathComponent("rom/script/pv_101_easy.dsc"))
        let song = try receive(folder)
        #expect(try song["status"].text == "rejected")
        #expect(try song["reason"].text == "easy：谱面里没有音符")
    }

    @Test func keepsChartsWithOtherNames() throws {
        func row(_ level: String, _ path: String) -> [String] {
            let stem = "difficulty.\(level).0."
            return [stem + "edition=0", stem + "level=PV_LV_02_0", stem + "version=1",
                    stem + "script_format=0x14050921", stem + "script_file_name=rom/script/" + path]
        }
        let folder = try fixture.pack("names", charts: [1], fields:
            ["difficulty.normal.length=1"] + row("normal", "pv_101_easy.dsc")
            + ["difficulty.hard.length=1"] + row("hard", "pv_5100_btr_Hard.dsc")
            + ["difficulty.extreme.length=0"] + row("extreme", "pv_5100_btr_Hard.dsc"))
        let scripts = folder.appendingPathComponent("rom/script")
        let easy = try Data(contentsOf: scripts.appendingPathComponent("pv_101_easy.dsc"))
        var hard = easy
        hard.put(48, [120009])
        try hard.write(to: scripts.appendingPathComponent("pv_5100_btr_Hard.dsc"))
        let (song, fields) = try imported(folder)
        #expect(try song["pv"]["charts"].strings.isEmpty)
        let names = ["easy", "normal", "hard"].map { fields["difficulty.\($0).0.script_file_name"] }
        #expect(names == ["rom/script/pv_101_easy.dsc", "rom/script/pv_101_normal_row0.dsc",
                          "rom/script/pv_101_hard_row0.dsc"])
        let charts = try song["charts"]
        #expect(try charts["rom/script/pv_101_normal_row0.dsc"]["source"].text == sha256(easy))
        #expect(try charts["rom/script/pv_101_hard_row0.dsc"]["source"].text == sha256(hard))
    }

    @Test func trimsLyricEnding() throws {
        let folder = try fixture.pack("lyrics", charts: [1], fields: ["lyric.001= 甲 \t "])
        let (_, fields) = try imported(folder)
        #expect(fields["lyric.001"] == " 甲")
    }

    private func receive(_ folder: URL) throws -> JSON {
        let report = try fixture.library.importSource(folder, available: .max, media: fixture.media,
                                                      imported: "2026-12-24T00:00:00Z")
        let pack = try #require(report["packs"].items.first)
        return try #require(pack["songs"].items.first)
    }

    private func imported(_ folder: URL) throws -> (JSON, SongFields) {
        let song = try receive(folder)
        try #require(song["status"].text == "ok", "\(song.pythonString)")
        let db = try fixture.mods.appendingPathComponent("ready/songs/\(song["id"].text)/database/song.txt")
        let fields = try parsePV(Data(contentsOf: db), db.path).songs
        return try (song, #require(fields[101]))
    }
}
