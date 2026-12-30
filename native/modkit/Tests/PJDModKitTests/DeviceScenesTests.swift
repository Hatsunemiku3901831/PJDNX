import Foundation
import Testing
@testable import PJDModKit

extension DeviceFixture {
    func addSceneFacts(empty: JSON = [:], stages: [String] = []) throws {
        let scenes: JSON = [
            "format": .string("pjdios-device-scenes/1"), "bones": .array([]), "empty": empty,
            "stages": .strings(stages), "motions": .array([]), "auth3d": .array([]), "aets": .array([]),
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

    @Test func recordsAllExternalStages() throws {
        try f.addSceneFacts(stages: ["STGB"])
        let rom = folder.appendingPathComponent("rom")
        let fields = "pv_101.field.0.stage=STGA\npv_101.field.1.stage=STGB\npv_101.field.2.stage=STGC\n"
        try Data(fields.utf8).write(to: rom.appendingPathComponent("mod_pv_field.txt"))
        let set = ObjectSet(id: 1, name: "A", object: "obj", texture: "tex", archive: "a.farc")
        try ObjectDB([set], []).serialized().writeFile(rom.appendingPathComponent("objset/mod_obj_db.bin"))
        try writeArchive([("obj", [modelData([], textures: [])]), ("tex", [textureSet([])])],
                         to: rom.appendingPathComponent("objset/a.farc"), compressed: true)
        var raw = [Int32](repeating: 0, count: 28)
        raw[2] = 1
        let stage = StageRow(name: "STGA", auth: "A", collision: nil, raw: raw, effects: Data(count: 96),
                             reflect: Data(), refract: Data(), uids: [])
        try stageTable([stage]).writeFile(rom.appendingPathComponent("mod_stage_data.bin"))
        let answer = try f.library.importSource(folder, available: .max, media: f.media, imported: imported)
        let pack = try #require(answer["packs"].items.first), song = try #require(pack["songs"].items.first)
        let part = try f.mods.appendingPathComponent("ready/scenes/\(pack["id"].text)/part.json")
        #expect(try JSON.read(part.path)["songs"][song["id"].text]["must"].strings == ["stage:STGB", "stage:STGC"])
    }

    @Test func exhaustedSceneCodesKeepSong() throws {
        let first = try f.library.importSource(folder, available: .max, media: f.media, imported: imported)
        let scenes = f.mods.appendingPathComponent("ready/scenes")
        let old = try scenes.appendingPathComponent(first["packs"].items[0]["id"].text + "/part.json")
        let part = try JSON.read(old.path)
        let numbers = try part["numbers"].merging(["codes": .array([.int(0), .int(1296)])])
        try part.merging(["numbers": numbers]).save(old.path)

        let other = try f.pack("other", charts: [2])
        for path in ["rom/mod_pv_field.txt", "rom/rob"] {
            try FileManager.default.copyItem(at: folder.appendingPathComponent(path),
                                             to: other.appendingPathComponent(path))
        }
        let result = try f.library.importSource(other, available: .max, media: f.media, imported: imported)
        let pack = try result["packs"].items[0], song = try pack["songs"].items[0]
        try #require(try pack["result"].text == "imported")
        try #require(try song["status"].text == "ok")
        let pv = try f.library.list()["pv"][song["id"].text]
        #expect(try pv["shown"].text == "cover")
        #expect(try pv["notes"].strings.first == "带 3D 的歌太多，场景用的短码不够了。删掉一些带 3D 的包再导入")
        let file = try scenes.appendingPathComponent(pack["id"].text + "/part.json")
        let saved = try JSON.read(file.path)
        #expect(try saved["files"].pairs.isEmpty)
        #expect(try saved["numbers"]["codes"].items.map { try $0.integer } == [0, 0])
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

    @Test func readsSceneTableWithoutPrefix() throws {
        let rom = folder.appendingPathComponent("rom")
        try Data("pv_101.motion.0=PV101_WAVE\n".utf8).write(to: rom.appendingPathComponent("pv_field.txt"))
        #expect(try sceneRows() == ["motion.0": "PVQ00_WAVE"])
        try FileManager.default.removeItem(at: rom.appendingPathComponent("mod_pv_field.txt"))
        #expect(try sceneRows() == ["motion.0": "PVQ00_WAVE"])
    }

    @Test func keepsSceneTableInOtherEncoding() throws {
        let file = folder.appendingPathComponent("rom/mod_pv_field.txt")
        let comment = Data([35, 0xd7, 0xf7, 0xd5, 0xdf, 10])
        try (comment + Data(contentsOf: file)).write(to: file)
        #expect(try sceneRows() == ["motion.0": "PVQ00_TURN", "motion.1": "PVQ00_WAVE"])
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

    @Test func importsBareEffect() throws {
        try f.addSceneFacts(empty: ["AET_GAM_EFF004": .array([])])
        let pack = try importBareEffect()
        try #require(pack["result"].text == "imported")
        #expect(try pack["scenes"].matches(["aet": .int(1)]))
        let doc = try #require(f.library.packages().first)
        #expect(try doc["parts"].pairs.map(\.0) == ["scenes"])
    }

    @Test func rejectsUnusedBareEffect() throws {
        let pack = try importBareEffect()
        #expect(try pack["result"].text == "rejected")
        #expect(try pack["reason"].text == "没有可以使用的文件")
        let skipped = try pack["skipped"].items.flatMap { try $0["paths"].strings }
        #expect(skipped == ["2d/aet_gam_eff004.bin", "2d/spr_gam_eff004.farc"])
    }

    @Test func motionPackMayAdjustOfficialSong() throws {
        let folder = try f.folder("motions"), rom = folder.appendingPathComponent("rom")
        try Data("pv_605.use_osage_play_data=false\n".utf8).writeFile(rom.appendingPathComponent("mod_pv_db.txt"))
        let db = MotionDB(groups: [MotionGroup(id: 1, name: "EDT", motions: [MotionRow(id: 10, name: "TURN")])], bones: [])
        try writeArchive([("mot_db.bin", [db.serialized()])], to: rom.appendingPathComponent("rob/mod_mot_db.farc"),
                         compressed: true)
        let motion = Data.words([32, 36, 40, 44, 0, 0, 0, 0]) + Data(count: 16)
        try writeArchive([("mot_EDT.bin", [motion])], to: rom.appendingPathComponent("rob/mot_EDT.farc"), compressed: true)
        let answer = try f.library.importSource(folder, available: .max, media: f.media, imported: imported)
        let pack = try #require(answer["packs"].items.first)
        try #require(pack["result"].text == "imported")
        #expect(try pack["scenes"].matches(["motion": .int(1)]))
        #expect(try pack["songs"].items.isEmpty)
        #expect(try pack["notes"].strings == ["歌曲表里没有谱面，里面的改动没有用上"])
    }

    @Test func changedTableNeedsApply() throws {
        let field = "pv_101.motion.0=PV101_TURN\npv_101.hand_item.0=CUP\n"
        try Data(field.utf8).write(to: folder.appendingPathComponent("rom/mod_pv_field.txt"))
        _ = try sceneRows()
        func importCup(_ scale: Int) throws {
            let cup = try f.folder("cup")
            let rows = "data.0.hand_scale=\(scale)\ndata.0.item_str=CUP\ndata.length=1\n"
            try Data(rows.utf8).writeFile(cup.appendingPathComponent("rom/mod_hand_item_data.txt"))
            _ = try f.library.importSource(cup, available: .max, media: f.media, imported: imported)
        }
        try importCup(1)
        try f.library.apply(mounted: [])
        try importCup(1)
        #expect(try !f.library.list()["pending"].boolean)
        try importCup(2)
        #expect(try f.library.list()["pending"].boolean)
    }

    @Test func emptyItemTableKeepsResources() throws {
        let folder = try f.folder("light")
        try f.addFiles(["light_param/a.txt"], to: folder)
        try Data().writeFile(folder.appendingPathComponent("rom/mod_hand_item_data.txt"))
        let answer = try f.library.importSource(folder, available: .max, media: f.media, imported: imported)
        let pack = try #require(answer["packs"].items.first)
        try #require(pack["result"].text == "imported")
        let doc = try #require(f.library.packages().first)
        #expect(try doc["parts"].pairs.map(\.0) == ["resources"])
        #expect(doc.get("scenes") == nil)
        let skipped = try pack["skipped"].items.flatMap { try $0["paths"].strings }
        #expect(skipped == ["mod_hand_item_data.txt"])
    }

    private func sceneRows() throws -> SongFields {
        let answer = try f.library.importSource(folder, available: .max, media: f.media, imported: imported)
        let pack = try #require(answer["packs"].items.first), song = try #require(pack["songs"].items.first)
        let rows = try f.mods.appendingPathComponent("ready/scenes/\(pack["id"].text)/rows.json")
        return try JSON.read(rows.path)["songs"][song["id"].text]["field"].fields
    }

    private func importBareEffect() throws -> JSON {
        let folder = try f.folder("effect")
        try Data(count: 16).writeFile(folder.appendingPathComponent("rom/2d/aet_gam_eff004.bin"))
        try f.addFiles(["2d/spr_gam_eff004.farc"], to: folder)
        let answer = try f.library.importSource(folder, available: .max, media: f.media, imported: imported)
        return try #require(answer["packs"].items.first)
    }
}
