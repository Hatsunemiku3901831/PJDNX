import Foundation
import Testing
@testable import PJDModKit

let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

struct MergeTests {
    @Test func readyCopyIgnoresFinderMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("source")
        for name in ["pack.json", "charts/easy.dsc", "charts/hard.dsc", "audio/song.ogg"] {
            try Data(name.utf8).writeFile(folder.appendingPathComponent(name))
        }
        let expected = try inventory(folder.path)
        for name in ["charts/.DS_Store", "audio/._a", "._dir/ignored"] {
            try Data(name.utf8).writeFile(folder.appendingPathComponent(name))
        }
        _ = try convertReady(folder, pid: "sample", root: root, slot: 983, lock: "fixture")
        #expect(try inventory(root.appendingPathComponent("ready/songs/sample").path) == expected)
    }

    @Test func sourceIDsAndCharacterScopedCostumes() throws {
        let data = Data("""
        pv_9999.difficulty.easy.0.edition=0
        pv_9999.difficulty.easy.0.level=PV_LV_01_0
        pv_9999.difficulty.easy.0.script_file_name=rom/script/pv_9999_easy.dsc
        pv_9999.difficulty.easy.0.script_format=0x14050921
        pv_9999.difficulty.easy.0.version=1
        pv_9999.difficulty.easy.length=1
        pv_9999.movie_file_name=rom/movie/pv_9999.usm
        pv_9999.song_file_name=rom/sound/song/pv_9999.ogg
        pv_9999.song_name=Demo pv_9999=A
        pv_9999.performer.0.chara=LUK
        pv_9999.performer.0.costume=10451
        pv_9999.performer.0.pv_costume=10451
        pv_9999.performer.1.chara=NER
        pv_9999.performer.1.pv_costume=10461

        """.utf8)
        let bindings = ["performer.0.costume": 451, "performer.0.pv_costume": 451, "performer.1.pv_costume": 461]
        let (part, paths) = try extractSong(data, 9999, 983, bindings: bindings)
        let out = try parsePV(part, "sample").songs[983]!
        #expect(out["performer.0.costume"] == "451")
        #expect(out["performer.0.pv_costume"] == "451")
        #expect(out["performer.1.pv_costume"] == "461")
        #expect(out["performer.1.costume"] == nil)
        #expect(out["song_name"] == "Demo pv_9999=A")
        #expect(paths["rom/script/pv_9999_easy.dsc"] == "rom/script/pv_983_easy.dsc")
    }

    @Test func shortLyricsDoNotDisableHostFeatures() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rules = try packRules["RULES"].merging(["requires": .array([]), "offlineTestOnly": .bool(true)])
        let sample: JSON = ["bytes": .int(1), "sha256": .string("sample")]
        let source: JSON = ["extension": ["base": .string("jp")], "files": .object(localizedSprites.map { ($0.0, sample) })]
        let path = folder.appendingPathComponent("manifest.json").path
        try source.save(path)
        let (active, doc) = try localized("ensemble", source: source, active: rules, parent: digest(path), font: [:])
        #expect(try featureHooks.pairs.allSatisfy { try active[$0.0].matches($0.1) })
        #expect(try doc["files"].get(fontPath) == nil)
        #expect(try scorePolicy(rules) == scorePolicy(active, deployed: true))
        #expect(throws: ModKitError.self) { try scorePolicy(active.merging(["autoplay": .bool(true)]), deployed: true) }
        for name in try featureConfig["sources"].strings where name.hasPrefix("eden/") {
            #expect(try repo.appendingPathComponent("native/" + name).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
        }
        #expect(try doc["apple"]["parent"].text == digest(path))
    }
}
