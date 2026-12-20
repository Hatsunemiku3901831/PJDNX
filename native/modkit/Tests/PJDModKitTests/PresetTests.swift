import Foundation
import Testing
@testable import PJDModKit

private let original = Data(("# keep\r\npv_010.bpm=120\r\npv_010.song_file_name=rom/sound/song/pv_010.ogg\r\n"
    + "pv_010.song_name=Ten\r\npv_010.song_name_en=Ten\r\npv_011.unknown=a=b\r\n").utf8)
private let alt: Properties = [
    ("another_song.length", "2"), ("another_song.0.name", "Ten"), ("another_song.0.name_en", "Ten"),
    ("another_song.1.name", "Ten reprise"), ("another_song.1.song_file_name", "rom/sound/song/pv_010_alt.ogg"),
]
private let entry = VoiceGroup(10, names: ["pv_010_alt.ogg"], fields: alt)

private final class FixedFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var dest: URL { root.appendingPathComponent("products/MOD") }
    let inputs: MergeInputs

    init() throws {
        let profile = root.appendingPathComponent("game.tsv"), path = JSON.string(root.path)
        try Data("test".utf8).writeFile(profile)
        inputs = try MergeInputs(["rom": path, "dlc": [:], "index": path, "jp": path,
                                  "profile": .string(profile.path), "modules": path, "preset": path])
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

struct PresetTests {
    @Test func roundtripOnlyAdditions() throws {
        let (result, added) = try addVoices(original, groups: [entry])
        #expect(added.count == alt.count)
        #expect(result.starts(with: "# keep\r\npv_010.another_song.0.name=".utf8))
        #expect(result.suffix(original.count - 8) == original.dropFirst(8))
        #expect(throws: ModKitError.self) { try addVoices(result, groups: [entry]) }
    }

    @Test func identityAndPath() throws {
        for (key, value) in [("another_song.0.name","Other"), ("another_song.length","3"),
                             ("another_song.1.song_file_name","rom/sound/song/pv_011_alt.ogg"), ("bpm","121"), ("motion.01","agent")] {
            let fields = alt.filter { $0.0 != key } + [(key, value)]
            let group = VoiceGroup(10, names: entry.names, fields: fields)
            #expect(throws: ModKitError.self) { try addVoices(original, groups: [group]) }
        }
    }

    @Test func droppedExtraAndModifiedData() throws {
        let (combined, rows) = try addVoices(original, groups: [entry])
        let text = String(decoding: combined, as: UTF8.self)
        for damaged in [text.replacingOccurrences(of: "bpm=120", with: "bpm=121"),
                        text.replacingOccurrences(of: "length=2", with: "length=3"), text + "pv_010.another_song.length=2\n"] {
            #expect(throws: ModKitError.self) { try checkVoiceRows(Data(damaged.utf8), before: original, added: rows) }
        }
    }

    @Test func offsetMeasurements() throws {
        // The historical NumPy probe remains outside the conversion library.
        let probe = Process(), pipe = Pipe()
        probe.currentDirectoryURL = repo
        probe.executableURL = repo.appendingPathComponent(".venv/bin/python")
        probe.arguments = ["-B","-c","""
        import json
        import numpy as np
        from pjdios.voice_probe import lags
        a = np.random.default_rng(5).random((5500, 4))
        silence = np.zeros_like(a)
        print(json.dumps([lags(a, np.roll(a, shift, axis=0)) for shift in (0, -1, 32, -20)] + [lags(silence, silence)]))
        """]
        probe.standardOutput = pipe
        try probe.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        probe.waitUntilExit()
        let groups = try JSON.parse(data, name: "lags").items
        for (i, shift) in [0, -1, 32, -20].enumerated() {
            let results = try groups[i].items
            #expect(try results.map { try $0["lagMs"].integer } == Array(repeating: 10 * shift, count: 5))
            #expect(try results.allSatisfy { try Double($0["correlation"].pythonString)! > 0.8 })
        }
        #expect(try groups[4].items.allSatisfy { try Double($0["correlation"].pythonString)! == 0 })
    }

    @Test func unapprovedWriteRejectedWithoutMutation() throws {
        let base = [("title","A"), ("mode","standard")]
        let overrides: JSON = ["title": .strings(["A","B"])]
        #expect(throws: ModKitError.self) { try mergeRecord(base, incoming: [("title","B")]) }
        #expect(throws: ModKitError.self) { try mergeRecord(base, incoming: [("new","v")]) }
        #expect(throws: ModKitError.self) { try mergeRecord(base, incoming: [("title","C")], overrides: overrides) }
        #expect(Dictionary(uniqueKeysWithValues: base) == ["title":"A","mode":"standard"])
        let out = try mergeRecord(base, incoming: [("title","B"),("new","v")], allowed: [Data("new".utf8)], overrides: overrides)
        #expect(Dictionary(uniqueKeysWithValues: out) == ["title":"B","mode":"standard","new":"v"])
    }

    @Test func optionalPresetHasNoPayload() throws {
        #expect(try Set(edenPacks.map { try $0["id"].text }).count == 144)
        #expect(try Set(edenPacks.map { try $0["slot"].integer }).count == 144)
        for row in edenPacks {
            #expect(try Set(row.pairs.map(\.0)) == ["slot","id","lock"])
            #expect(try row["lock"].text.wholeMatch(of: #/[a-f0-9]{64}/#) != nil)
        }
        let plan = try songPlan([], previous: [], preset: "eden144", occupied: [], artSpace: 500).plan
        #expect(try plan["parent"].text == edenManifest)
        try expectRejection("身份冲突") {
            _ = try songPlan([(edenPacks[0]["id"].text, .null)], previous: [], preset: "eden144", occupied: [], artSpace: 500)
        }
    }

    @Test func unchosenSourcesIrrelevantAndUnselectedFilesRejected() throws {
        let f = try FixedFixture()
        let a = try f.inputs.buildFixed(baselineSelection, root: f.root, out: f.dest)
        try JSON.object([("unused", .bool(true))]).save(f.root.appendingPathComponent("source/ignore.json").path)
        let b = try f.inputs.buildFixed(baselineSelection, root: f.root, out: f.dest)
        #expect(try a.matches(b))
        #expect(!FileManager.default.fileExists(atPath: f.dest.appendingPathComponent("romfs").path))
        try Data("unselected".utf8).write(to: f.dest.appendingPathComponent("other"))
        try expectRejection("payload changed") { _ = try validateOutput(f.dest, expected: nil, profile: f.inputs.profile) }
    }

    @Test func invalidSelectionsFailWithoutOverwriting() throws {
        let f = try FixedFixture()
        _ = try f.inputs.buildFixed(baselineSelection, root: f.root, out: f.dest)
        let stamp = try digest(f.dest.appendingPathComponent("manifest.json").path)
        let a: JSON = ["id": .string("a"), "slot": .int(5)]
        let batches: [[JSON]] = [[], [a, ["id": .string("a"), "slot": .int(6)]], [a, ["id": .string("b"), "slot": .int(5)]]]
        for choices in batches {
            let invalid = try baselineSelection.merging(["purpose": .string("static-cover-test"), "packs": .array(choices)])
            #expect(throws: ModKitError.self) { try f.inputs.buildFixed(invalid, root: f.root, out: f.dest) }
        }
        _ = try validateOutput(f.dest, expected: stamp, profile: f.inputs.profile)
        try expectRejection("manifest changed") {
            _ = try validateOutput(f.dest, expected: String(repeating: "0", count: 64), profile: f.inputs.profile)
        }
    }

    @Test func movieRoleMattersAndNoForcedCostume() throws {
        let song: JSON = try ["key": movieActors["865"].items[0], "slot": .int(865)]
        let base = "pv_865.performer.1.chara=LUK\r\npv_865.performer.1.pv_costume=10451\r\n"
        #expect(try bindMovieActor(Data(base.utf8), song: song) == Data(base.replacingOccurrences(of: "10451", with: "451").utf8))
        for changed in [base.replacingOccurrences(of: "LUK", with: "RIN"), base + "pv_865.performer.1.costume=10451\n"] {
            try expectRejection("unreviewed movie actor") { _ = try bindMovieActor(Data(changed.utf8), song: song) }
        }
    }
}
