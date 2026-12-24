import Foundation
import Testing
@testable import PJDModKit

extension DeviceFixture {
    func addSceneFacts() throws {
        let scenes: JSON = [
            "format": .string("pjdios-device-scenes/1"), "bones": .array([]), "empty": [:],
            "stages": .array([]), "motions": .array([]), "auth3d": .array([]), "aets": .array([]),
            "items": .array([]), "backs": .array([]),
        ]
        try scenes.save(library.base.files.appendingPathComponent("scenes.json").path)
    }
}

@Suite(.serialized)
struct DeviceScenesTests {
    let f: DeviceFixture
    let folder: URL
    let imported = "2026-12-24T00:00:00Z"

    init() throws {
        let fixture = try DeviceFixture()
        f = fixture
        try fixture.addSceneFacts()
        folder = try fixture.pack("scenes", charts: [1])
        let rom = folder.appendingPathComponent("rom")
        let fields = "pv_101.motion.0=PV101_TURN\npv_101.motion.1=PV101_WAVE\n"
        try Data(fields.utf8).writeFile(rom.appendingPathComponent("mod_pv_field.txt"))
        let db = MotionDB(groups: [
            MotionGroup(id: 1, name: "PV101_A", motions: [MotionRow(id: 10, name: "PV101_TURN")]),
            MotionGroup(id: 2, name: "PV101_B", motions: [MotionRow(id: 11, name: "PV101_WAVE")]),
        ], bones: [])
        try writeArchive([("mot_db.bin", [db.serialized()])], to: rom.appendingPathComponent("rob/mod_mot_db.farc"),
                         compressed: true)
        for name in ["PV101_A", "PV101_B"] {
            try writeArchive([("mot_\(name).bin", [Data([1])])],
                             to: rom.appendingPathComponent("rob/mot_\(name).farc"), compressed: true)
        }
    }

    @Test func brokenMotionKeepsSong() throws {
        try Data("bad".utf8).write(to: folder.appendingPathComponent("rom/rob/mot_PV101_B.farc"))
        let answer = try f.library.importSource(folder, available: .max, media: f.media, imported: imported)
        let pack = try #require(answer["packs"].items.first)
        try #require(pack["result"].text == "imported")
        let song = try #require(pack["songs"].items.first)
        #expect(try song["status"].text == "ok")
        let out = try f.mods.appendingPathComponent("ready/scenes/" + pack["id"].text)
        let part = try JSON.read(out.appendingPathComponent("part.json").path)
        #expect(try part["songs"][song["id"].text]["refused"].text == "场景素材转不了：不是 farc 归档")
        #expect(try part["files"].pairs.isEmpty)
        #expect(!exists(out.appendingPathComponent("files")))
    }

    @Test func cancelBetweenAssets() throws {
        var stop = false
        do {
            _ = try f.library.importSource(folder, available: .max, media: f.media, imported: imported,
                                           progress: { stage, done, total, _ in
                if stage == "场景" && done == 1 && total == 2 { stop = true }
            }, cancelled: { stop })
            Issue.record("取消后仍完成导入")
        } catch let error as ModKitError {
            #expect(error.message == "已取消")
        }
        let paths = try FileManager.default.subpathsOfDirectory(atPath: f.mods.path)
        #expect(paths.filter { $0 != "tmp" }.isEmpty)
    }

    @Test func deleteRemovesScenes() throws {
        let answer = try f.library.importSource(folder, available: .max, media: f.media, imported: imported)
        let pack = try #require(answer["packs"].items.first)
        let id = try pack["id"].text
        let out = f.mods.appendingPathComponent("ready/scenes/" + id)
        try #require(exists(out))
        try f.library.delete(id)
        #expect(!exists(out))
    }
}
