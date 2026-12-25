import Foundation
import Testing
@testable import PJDModKit

private func chart(_ words: [Int32]) -> Data {
    ([Int32(0x14050921)] + words).withUnsafeBytes { Data($0) }
}

struct DeviceChartsTests {
    @Test func dropsOnlyEmptyRewinds() throws {
        let empty = chart([1, 5000, 1, 4000, 1, 6000, 0])
        #expect(try withoutRewinds(empty) == chart([1, 5000, 1, 6000, 0]))
        let playing = chart([1, 5000, 1, 4000, 6, 0, 240000, 96000, 0, 300000, 500, 2, 0])
        #expect(try withoutRewinds(playing) == playing)
    }

    @Test func dropsSceneCommands() throws {
        let source = chart([1, 0, 2, 0, -5, 0, 0, 25, 1, 50, 26, 0, 1, 58, 1200,
                            6, 1, 120000, 86000, -360, 220000, 500, -2, 1, 100000, 32, 0])
        let cover = chart([1, 0, 14, 1, 4, 0, 0, 25, 67, 1, 68, 1, 1, 50, 26, 0, 1, 58, 1200,
                           6, 1, 120000, 86000, -360, 220000, 500, -2, 1, 100000, 32, 0])
        #expect(try backgroundChart(source, movie: false) == cover)
        #expect(try backgroundChart(source, movie: true) == cover)
    }

    @Test func keepsMovieStart() throws {
        let source = chart([1, 0, 14, 3, 4, 1, 0, 67, 0, 25, 1, 50, 67, 1, 68, 0, 58, 1200,
                            6, 1, 120000, 86000, -360, 220000, 500, -2, 1, 90, 67, 1, 1, 100000, 32, 0])
        let movie = chart([1, 0, 14, 1, 4, 0, 0, 25, 1, 50, 67, 1, 68, 1, 58, 1200,
                           6, 1, 120000, 86000, -360, 220000, 500, -2, 1, 90, 1, 100000, 32, 0])
        #expect(try backgroundChart(source, movie: true) == movie)
        let cover = chart([1, 0, 14, 1, 4, 0, 0, 25, 67, 1, 68, 1, 1, 50, 58, 1200,
                           6, 1, 120000, 86000, -360, 220000, 500, -2, 1, 90, 1, 100000, 32, 0])
        #expect(try backgroundChart(source, movie: false) == cover)
    }

    @Test func refusesBrokenStreams() {
        for words: [Int32] in [[1, 0, 111, 0], [1, 0, 6, 0], [1, 0, 32], [1, 0, 0, 0], [-1]] {
            #expect(throws: ModKitError.self) { try backgroundChart(chart(words), movie: false) }
        }
    }

    @Test func relaxedNoticesOnly() throws {
        let words: [Int32] = [1, 0, 14, 1, 4, 0, 0, 65, 1, 25, 67, 1, 68, 1, 26, 0, 1, 28, 0, 1, 73, 1, 83, 0, 1,
                              6, 1, 480000, 86000, 0, 220000, 500, 0, 58, 100, 1, 100000, 32, 0]
        let fields = [("difficulty.hard.length", "1"), ("difficulty.hard.0.script_file_name", "chart.dsc"),
                      ("difficulty.hard.0.script_format", "0x14050921"), ("difficulty.hard.0.edition", "0")]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try chart(words).write(to: file)
        let charts = try analyzeCharts(fields, files: ["chart.dsc": file], name: "mods-a", relaxed: true)
        #expect(try charts["chart.dsc"]["review"].boolean)
        #expect(throws: ModKitError.self) { try analyzeCharts(fields, files: ["chart.dsc": file], name: "mods-a") }
        try chart([4, 1, 0] + words).write(to: file)
        #expect(throws: ModKitError.self) {
            try analyzeCharts(fields, files: ["chart.dsc": file], name: "mods-a", relaxed: true)
        }
    }

    @Test func identityUsesSource() throws {
        func identity(_ extra: JSON) throws -> SongIdentity {
            let entry: JSON = ["difficulty": .string("hard"), "edition": .int(0)]
            let row: JSON = try ["slot": .int(983), "key": .string("mods-a/pv-1"),
                                 "charts": ["a.dsc": entry.merging(extra)]]
            return try SongIdentity(row)
        }
        let revised = try identity(["revision": .string("two"), "source": .string("one")])
        #expect(try revised == identity(["revision": .string("one")]))
        #expect(try revised != identity(["revision": .string("two")]))
    }

    @Test func loadsRelaxedPack() throws {
        let fixture = try DeviceFixture()
        let report = try fixture.library.importSource(fixture.pack("song", charts: [1]), available: .max,
                                                      media: fixture.media, imported: "2026-12-24T00:00:00Z")
        let song = try report["packs"].items[0]["songs"].items[0], id = try song["id"].text
        let folder = fixture.mods.appendingPathComponent("ready/songs/" + id)
        func load(_ requires: [String]) throws -> JSON {
            let packPath = folder.appendingPathComponent("pack.json").path
            let songsPath = folder.appendingPathComponent("songs.json").path
            let pack = try JSON.read(packPath).merging(["requires": .strings(capabilities + requires)])
            let row = try JSON.read(songsPath).items[0]
            let charts = try JSON.object(row["charts"].pairs.map {
                ($0.0, try $0.1.merging(["source": .string("original")]))
            })
            let songs = try JSON.array([row.merging(["charts": charts])])
            try pack.save(packPath)
            try songs.save(songsPath)
            let docs: JSON = try ["pack.json": pack, "songs.json": songs,
                                  "files.json": JSON.read(folder.appendingPathComponent("files.json").path)]
            let choice: JSON = try ["id": .string(id), "slot": song["slot"], "lock": .string(fingerprint(docs))]
            return try loadPack(fixture.mods, choice: choice, checkMedia: false).catalog
        }
        let row = try load(["relaxed-dsc", "source-movie"])
        #expect(try row["charts"].pairs[0].1["source"].text == "original")
        #expect(row.get("requires") == nil)
        #expect(throws: ModKitError.self) { try load(["source-movie", "relaxed-dsc"]) }
    }
}
