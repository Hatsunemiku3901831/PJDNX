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
        let entries = try parsePV(data, "sample").rows.map { ($0.key, $0.value) }
        let refs = try costumeBindings(entries, source: "sample")
        #expect(try refs["performer.0.costume"]["module"].integer == 769)
        #expect(try refs["performer.1.pv_costume"]["module"].integer == 770)
        let (part, paths) = try extractSong(data, 9999, 983, bindings: refs.costumes)
        let out = try parsePV(part, "sample").songs[983]!
        #expect(out["performer.0.costume"] == "451")
        #expect(out["performer.0.pv_costume"] == "451")
        #expect(out["performer.1.pv_costume"] == "461")
        #expect(out["performer.1.costume"] == nil)
        #expect(out["song_name"] == "Demo pv_9999=A")
        #expect(paths["rom/script/pv_9999_easy.dsc"] == "rom/script/pv_983_easy.dsc")
        for (name, value, message) in [("performer.1.chara","SAK","SAK"),("performer.0.costume","10461","不一致")] {
            let changed = entries.map { ($0.0, $0.0 == name ? value : $0.1) }
            try expectRejection(message) { _ = try costumeBindings(changed, source: "sample") }
        }
    }

    @Test func importedCostumeBindings() throws {
        let entries: Properties = [("performer.0.chara", "LUK"), ("performer.0.pv_costume", "10451"),
                                   ("performer.1.chara", "MIK"), ("performer.1.pv_costume", "1954")]
        let binding: JSON = ["character": .string("MIK"), "source": .int(1954), "costume": .int(154),
                             "module": .int(123), "package": .string("suit")]
        var calls = [String]()
        let refs = try costumeBindings(entries, source: "sample") { role, costume, location in
            calls.append("\(role) \(costume) \(location)")
            return binding
        }
        #expect(calls == ["MIK 1954 sample performer.1.pv_costume (MIK COS 1954)"])
        #expect(try refs["performer.1.pv_costume"].matches(binding))
        #expect(try refs["performer.0.pv_costume"].matches([
            "character": .string("LUK"), "source": .int(10451), "costume": .int(451),
            "originalModule": .int(2149), "module": .int(769),
        ]))
        let error = #expect(throws: ModKitError.self) {
            try costumeBindings(entries, source: "sample") { _, _, _ in nil }
        }
        #expect(error?.message == "sample performer.1.pv_costume (MIK COS 1954) 没有可用的衣装映射")
    }

    @Test func modulePreviewsCountOncePerProduct() throws {
        let actor: JSON = ["performer.0.chara": .string("MIK"), "performer.0.pv_costume": .string("9886")]
        let pending: [(String, JSON)] = (1000..<1167).map {
            ("song-\($0)", ["pv": .int($0), "label": .string("fixture"), "song": actor])
        }
        for (preset, last, previews) in [("jp",166,4), ("eden144",22,0)] {
            for (count, bits) in [(last,12), (last + 1,13)] {
                let plan = try songPlan(Array(pending.prefix(count)), previous: [], preset: preset, occupied: [], artSpace: 500).plan
                #expect(try plan["moduleBindings"].pairs.count == count)
                #expect(try plan["spriteSetBits"].integer == bits)
                #expect(wideSprites(count + previews, fromJP: preset == "jp") == (bits == 13))
            }
        }
    }

    @Test func jpPlanUsesOnlyExplicitSongs() throws {
        let pending: [(String,JSON)] = [("custom", ["label": .string("fixture"), "pv": .int(1234), "song": [:]])]
        let plan = try songPlan(pending, previous: [], preset: "jp", occupied: [983,984], artSpace: 20).plan
        #expect(try plan["parent"].text == baseHash)
        let prior = try plan["songs"]
        #expect(try prior.matches(.array([["id": .string("custom"), "source": .string("fixture"), "original": .int(1234), "slot": .int(985)]])))
        let again = try songPlan(pending, previous: prior.items, preset: "jp", occupied: [983,984], artSpace: 20).plan
        #expect(try again.matches(plan))
        let empty = try songPlan([], previous: prior.items, preset: "jp", occupied: [983,984], artSpace: 20).plan
        #expect(try empty["customSongs"].integer == 0)
        #expect(try empty["previousSongs"].matches(prior))
        // The host header is still built by Python.
        let process = Process(), pipe = Pipe()
        process.currentDirectoryURL = repo
        process.executableURL = repo.appendingPathComponent(".venv/bin/python")
        process.arguments = ["-B","-c","from pjdios import ios; print(ios.build_header('sha', {'purpose':'jp'}, 0, True))"]
        process.standardOutput = pipe
        try process.run()
        let header = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(String(decoding: header, as: UTF8.self).contains("PJD_HAS_MOD 1"))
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

    @Test func sessionBindsOneSongWithoutHistoricalReports() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let mod = root.appendingPathComponent("MOD")
        let song: JSON = ["slot": .int(983), "key": .string("fixture/pv-7"),
                          "charts": ["script": ["difficulty": .string("hard"), "edition": .int(0),
                                                "revision": .string(String(repeating: "a", count: 64))]]]
        let rules = try packRules["RULES"].merging(["offlineTestOnly": .bool(true)]).merging(featureHooks)
        let catalog = mod.appendingPathComponent("catalog/songs.json").path
        try JSON.array([song]).save(catalog)
        try rules.save(mod.appendingPathComponent("rules/active.json").path)
        let original = root.appendingPathComponent("game/romfs/" + listPath), menu = mod.appendingPathComponent("romfs/" + listPath)
        let rows = (0..<221).map { "pv_list.\($0).id=\($0+1)\n" }.sorted().joined()
        let base = try packList(Data((rows + "pv_list.data_list.length=221\n").utf8))
        try base.writeFile(original)
        try appendList(base, [983: ["song_name":"fixture"]]).writeFile(menu)
        let index = root.appendingPathComponent("index.json")
        let record: JSON = try ["path": .string("game/romfs/" + listPath), "sha256": .string(digest(original.path))]
        try JSON.object([("files", .array([record]))]).save(index.path)
        let manifest = mod.appendingPathComponent("manifest.json").path
        let doc: JSON = try ["files": payloadFiles(mod.path), "rules": .string(fingerprint(rules))]
        try doc.save(manifest)
        let stamp = try digest(manifest), hash = try digest(index.path)
        let result = try deploymentCatalog(mod, manifest: stamp, original: original, index: index, indexHash: hash)
        #expect(try result.0.matches(.array([song])))
        #expect(try result.1 == [SongIdentity(song)])
        #expect(try Set(checkMenu(base, Data(contentsOf: menu), additions: [983]).0.keys) == [983])
        try JSON.array([]).save(catalog)
        try expectRejection("changed catalog") {
            _ = try deploymentCatalog(mod, manifest: stamp, original: original, index: index, indexHash: hash)
        }
    }
}
