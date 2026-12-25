import Testing
@testable import PJDModKit

struct DeviceSceneLayerTests {
    @Test func stageUsesOfficialThenPublic() throws {
        let song: JSON = [
            "refused": .null, "notes": .array([]), "must": .strings(["stage:STGB"]), "may": .array([]),
            "assets": .array([]), "files": .array([]),
        ]
        let track: JSON = ["songs": ["song": song], "assets": [:]]
        let shared: JSON = ["songs": [:], "names": [:],
                            "assets": ["stage:STGB": ["needs": .array([]), "files": .array([])]]]
        let packs = [("public", "公共包", shared), ("music", "歌曲包", track)]
        let official = try scenePlan(packs, official: ["stage:STGB"])
        #expect(official.states["song"]?.shown == true)
        #expect(official.keys.isEmpty)
        let borrowed = try scenePlan(packs, official: [])
        #expect(borrowed.states["song"]?.shown == true)
        #expect(borrowed.keys.map(\.pack) == ["public"])
        #expect(borrowed.keys.map(\.key) == ["stage:STGB"])
        let missing = try scenePlan([("music", "歌曲包", track)], official: [])
        #expect(missing.states["song"]?.shown == false)
        #expect(missing.states["song"]?.notes == ["缺舞台 STGB，先用别的背景。装上带它的 DLC，或者导入带它的公共包，就会变成 3D"])
    }

    @Test func laterSongLosesConflictingPath() throws {
        let song: JSON = [
            "refused": .null, "notes": .array([]), "must": .array([]), "may": .array([]),
            "assets": .array([]), "files": .strings(["stage_param/wind.txt"]),
        ]
        let first: JSON = ["songs": ["first": song], "assets": [:]]
        let second: JSON = ["songs": ["second": song], "assets": [:]]
        let plan = try scenePlan([("a", "甲", first), ("b", "乙", second)], official: [])
        #expect(plan.songs.map(\.song) == ["first"])
        #expect(plan.states["second"]?.shown == false)
        #expect(plan.states["second"]?.notes == ["和《甲》里的 stage_param/wind.txt 撞名，先用别的背景"])
    }

    @Test func firstPackSuppliesSharedAsset() throws {
        let song: JSON = [
            "refused": .null, "notes": .array([]), "must": .array([]), "may": .array([]),
            "assets": .strings(["stage:STG_A"]), "files": .array([]),
        ]
        let assets: JSON = ["stage:STG_A": ["needs": .array([]), "files": .strings(["ibl/a.ibl"])]]
        let first: JSON = ["songs": ["first": song], "assets": assets]
        let second: JSON = ["songs": ["second": song], "assets": assets]
        let plan = try scenePlan([("a", "甲", first), ("b", "乙", second)], official: [])
        #expect(plan.songs.map(\.song) == ["first", "second"])
        #expect(plan.keys.map(\.pack) == ["a"])
        #expect(plan.keys.map(\.key) == ["stage:STG_A"])
    }
}
