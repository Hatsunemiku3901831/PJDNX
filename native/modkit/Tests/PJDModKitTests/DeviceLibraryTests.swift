import Foundation
import Testing
@testable import PJDModKit

@Suite(.serialized)
struct DeviceLibraryTests {
    private let f: DeviceFixture
    private let fm = FileManager.default
    private let imported = "2026-12-20T00:00:00Z"

    init() throws {
        f = try DeviceFixture()
    }

    @Test func partialImport() throws {
        let pack = try importPack("partial", charts: [1, 2, 3], badAudio: 102)
        let songs = try pack["songs"].items
        try #require(songs.count == 3)
        #expect(try songs.map { try $0["status"].text } == ["ok", "rejected", "ok"])
        #expect(try !songs[1]["reason"].text.isEmpty)
        let id = try pack["id"].text
        let stored = try JSON.read(f.mods.appendingPathComponent("Packs/\(id)/pack.json").path)
        for key in ["id", "name", "author", "version", "songs"] {
            #expect(try stored[key].matches(pack[key]))
        }
        let base = try JSON.read(f.root.appendingPathComponent("DeviceBase/base.json").path)
        #expect(try stored["kit"].matches(base["kit"]))
    }

    @Test func rejectsDLL() throws {
        let folder = try f.pack("blocked", charts: [1])
        try Data().write(to: folder.appendingPathComponent("addon.dll"))
        let report = try receive(folder)
        #expect(try report["rejected"].matches(.null))
        let pack = try #require(report["packs"].items.first)
        #expect(try pack["result"].text == "rejected")
        #expect(try pack["reason"].text == "blocked 含 PC 插件 ['addon.dll']，没有已登记的原生替代，请移出 MODS")
        try expectEmptyLibrary()
    }

    @Test func mixedArchive() throws {
        let bad = try f.pack("bad", charts: [1], badAudio: 101)
        let good = try f.pack("good", charts: [2])
        let archive = f.root.appendingPathComponent("mixed.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = f.root
        zip.arguments = ["-qr", archive.lastPathComponent, bad.lastPathComponent, good.lastPathComponent]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)

        let packs = try receive(archive)["packs"].items
        #expect(try packs.map { try $0["name"].text } == ["bad", "good"])
        #expect(try packs.map { try $0["result"].text } == ["rejected", "imported"])
        let stored = try f.library.list()["packs"].items
        #expect(try stored.map { try $0["name"].text } == ["good"])
    }

    @Test func updateReplacesSong() throws {
        let first = try importSong("update", chart: 1)
        let folder = try f.mods.appendingPathComponent("ready/songs/\(first["id"].text)")
        let chart = folder.appendingPathComponent("charts/chart_1.dsc")
        let old = try digest(chart.path)
        let marker = folder.appendingPathComponent("old")
        try Data().write(to: marker)
        let updated = try importSong("update", chart: 2, result: "updated")
        #expect(try updated["slot"].integer == first["slot"].integer)
        #expect(try digest(chart.path) != old)
        #expect(!fm.fileExists(atPath: marker.path))
    }

    @Test func duplicateAcrossPacks() throws {
        let first = try importSong("first", chart: 1)
        let songs = try importPack("second", charts: [1, 2])["songs"].items
        try #require(songs.count == 2)
        #expect(try songs.map { try $0["status"].text } == ["rejected", "ok"])
        let reason = try "\(songs[0]["id"].text) 与 \(first["id"].text)/pv-101 的谱面完全重复"
        #expect(try songs[0]["reason"].text == reason)
    }

    @Test func insufficientSpace() throws {
        let folder = try f.pack("space", charts: [1])
        let unit = 1 << 20
        try Data(count: unit).write(to: folder.appendingPathComponent("padding"))
        let report = try receive(folder, available: 3 * unit + 1)
        #expect(try report["rejected"].text == "剩余空间不足：需要 4 MB，可用 3 MB")
        try expectEmptyLibrary()
    }

    @Test func cancelBetweenSongs() throws {
        let folder = try f.pack("cancel", charts: [1, 2])
        var stop = false
        do {
            _ = try f.library.importSource(folder, available: .max, media: f.media, imported: imported,
                                           progress: { stage, done, total, _ in
                if stage == "转制" && done == 1 && total == 2 { stop = true }
            }, cancelled: { stop })
            Issue.record("取消后仍完成导入")
        } catch let error as ModKitError {
            #expect(error.message == "已取消")
        }
        try expectEmptyLibrary()
    }

    @Test func deletedSlotsStayReserved() throws {
        let first = try importSong("first", chart: 1)
        try f.library.delete(identityPrefix("first"))
        let second = try importSong("second", chart: 2)
        let restored = try importSong("first", chart: 1)
        #expect(try second["slot"].integer != first["slot"].integer)
        #expect(try restored["slot"].integer == first["slot"].integer)
    }

    @Test func applyEnabledSongs() throws {
        let first = try importSong("first", chart: 1), second = try importSong("second", chart: 2)
        let choices: [JSON] = try [first, second].map { try ["id": $0["id"], "slot": $0["slot"], "lock": $0["lock"]] }
        let labels = try [first["id"].text: "first", second["id"].text: "second"]
        let reference = f.root.appendingPathComponent("reference")
        _ = try f.library.catalog.compose(f.mods, out: reference, choices: choices, bindings: [:], labels: labels)
        try f.library.apply(mounted: "")
        let current = f.mods.appendingPathComponent("current")
        let layer = try JSON.read(current.path)["layer"].text
        let actual = f.mods.appendingPathComponent("Layers/\(layer)")
        #expect(try payloadFiles(actual.path).matches(payloadFiles(reference.path)))
        for name in ["first", "second"] { try f.library.setEnabled(identityPrefix(name), enabled: false) }
        try f.library.apply(mounted: layer)
        #expect(!fm.fileExists(atPath: current.path))
    }

    @Test func failedComposeKeepsLayer() throws {
        let song = try importSong("broken", chart: 1)
        try f.library.apply(mounted: "")
        let current = f.mods.appendingPathComponent("current"), layers = f.mods.appendingPathComponent("Layers")
        let before = try Data(contentsOf: current), files = try payloadFiles(layers.path)
        let audio = try f.mods.appendingPathComponent("ready/songs/\(song["id"].text)/audio/song.ogg")
        try fm.removeItem(at: audio)
        #expect(throws: ModKitError.self) { try f.library.apply(mounted: "1") }
        #expect(try Data(contentsOf: current) == before)
        #expect(try payloadFiles(layers.path).matches(files))
    }

    @Test func keepsMountedAndLatestLayers() throws {
        _ = try importSong("first", chart: 1)
        try f.library.apply(mounted: "")
        let mounted = try JSON.read(f.mods.appendingPathComponent("current").path)["layer"].text
        _ = try importSong("second", chart: 2)
        try f.library.apply(mounted: mounted)
        try f.library.setEnabled(identityPrefix("first"), enabled: false)
        try f.library.apply(mounted: mounted)
        let layers = try fm.contentsOfDirectory(atPath: f.mods.appendingPathComponent("Layers").path)
        #expect(layers.sorted() == ["1", "3"])
    }

    @Test func startupKeepsMountedAndCurrentLayers() throws {
        let layers = try makeLayers()
        try JSON.object([("layer", .string("3"))]).save(f.mods.appendingPathComponent("current").path)
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: "1")
        #expect(try fm.contentsOfDirectory(atPath: layers.path).sorted() == ["1", "3"])
    }

    @Test func startupSkipsCleanupAfterBootError() throws {
        let layers = try makeLayers()
        try Data("bad".utf8).write(to: f.mods.appendingPathComponent("current"))
        try Data("error".utf8).write(to: f.mods.appendingPathComponent("boot-error.txt"))
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: "1")
        #expect(try fm.contentsOfDirectory(atPath: layers.path).sorted() == ["1", "2", "3"])
    }

    @Test func startupClearsUnusedLayers() throws {
        let layers = try makeLayers()
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: "")
        #expect(try fm.contentsOfDirectory(atPath: layers.path).isEmpty)
    }

    @Test func startupWithoutLayers() throws {
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: "")
    }

    private func makeLayers() throws -> URL {
        let layers = f.mods.appendingPathComponent("Layers")
        for name in ["1", "2", "3"] {
            try fm.createDirectory(at: layers.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        return layers
    }

    private func receive(_ source: URL, available: Int = .max) throws -> JSON {
        try f.library.importSource(source, available: available, media: f.media, imported: imported)
    }

    private func importPack(_ name: String, charts: [Int], badAudio: Int? = nil, result: String = "imported") throws -> JSON {
        let report = try receive(f.pack(name, charts: charts, badAudio: badAudio))
        let pack = try #require(report["packs"].items.first)
        let actual = try pack["result"].text
        try #require(actual == result, "\(pack.pythonString)")
        return pack
    }

    private func importSong(_ name: String, chart: Int, result: String = "imported") throws -> JSON {
        let pack = try importPack(name, charts: [chart], result: result)
        let song = try #require(pack["songs"].items.first)
        let status = try song["status"].text
        try #require(status == "ok", "\(song.pythonString)")
        return song
    }

    private func expectEmptyLibrary() throws {
        let paths = try fm.subpathsOfDirectory(atPath: f.mods.path)
        #expect(paths.filter { $0 != "tmp" }.isEmpty)
    }
}
