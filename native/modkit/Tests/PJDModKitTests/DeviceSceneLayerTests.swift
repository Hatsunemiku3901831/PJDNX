import Testing
@testable import PJDModKit

struct DeviceSceneLayerTests {
    @Test func laterSongLosesConflictingPath() throws {
        let song: JSON = [
            "refused": .null, "notes": .array([]), "must": .array([]), "may": .array([]),
            "assets": .array([]), "files": .strings(["stage_param/wind.txt"]),
        ]
        let first: JSON = ["songs": ["first": song], "assets": [:]]
        let second: JSON = ["songs": ["second": song], "assets": [:]]
        let plan = try scenePlan([("a", "甲", first), ("b", "乙", second)])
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
        let plan = try scenePlan([("a", "甲", first), ("b", "乙", second)])
        #expect(plan.songs.map(\.song) == ["first", "second"])
        #expect(plan.keys.map(\.pack) == ["a"])
        #expect(plan.keys.map(\.key) == ["stage:STG_A"])
    }
}
