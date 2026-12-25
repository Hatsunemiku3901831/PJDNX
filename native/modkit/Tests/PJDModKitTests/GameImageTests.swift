import Foundation
import Testing
@testable import PJDModKit

struct GameImageTests {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/game")
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func images(_ package: String) throws -> [(record: GameRecord, image: GameImage)] {
        let expected = try JSON.read(fixtures.appendingPathComponent("expected.json").path)
        let keys = try GameKeys(Data(contentsOf: fixtures.appendingPathComponent("keys.txt")))
        let entries = try gameEntries(GamePackage(fixtures.appendingPathComponent(package)))
        let tickets = try GameTickets(entries)
        let ncas = try entries.filter { $0.name.hasSuffix(".nca") }.compactMap { try NCA($0, keys) }
        let titles = try ncas.filter(\.isMeta).map { try GameTitle($0, keys, tickets) }
        func section(_ title: GameTitle) throws -> NCASection {
            let id = try #require(title.main)
            let nca = try #require(ncas.first { $0.entry.name == id + ".nca" })
            return try nca.section(NCA.rom, keys, tickets)
        }
        let original = try section(#require(titles.first { $0.type == GameTitle.application }))
        return try expected["records"].items.map { row in
            let record = try GameRecord(name: row["name"].text, title: row["title"].text, bytes: row["bytes"].integer,
                                        label: "", songs: [], version: row["version"].integer,
                                        sha256: row["sha256"].text, index: row["index"].text)
            let title = try #require(titles.first { $0.id == record.title })
            let rom = try section(title).rom(over: title.type == GameTitle.update ? original : nil)
            let root = try GameNode.tree(rom: #require(rom))
            return (record, GameImage(try #require(root)))
        }
    }

    private func render(_ image: GameImage) throws -> (data: Data, digest: String) {
        var data = Data()
        let digest = try image.stream { data.append(contentsOf: $0) }
        return (data, digest)
    }

    @Test(arguments: ["standard.pkg", "ticket.pkg"])
    func imageDigests(_ package: String) throws {
        for (record, image) in try images(package) {
            let (data, digest) = try render(image)
            #expect(image.size == record.bytes)
            #expect(digest == record.sha256)
            let index = try data.part(data.long(8), data.long(16))
            #expect(try sha256(data.part(0, 32) + index) == record.index)
        }
    }

    @Test func folderRoundTrip() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let (record, image) = try #require(try images("standard.pkg").first)
        let home = DeviceHome(scratch), folder = scratch.appendingPathComponent("folder")
        try render(image).data.writeFile(GameContent.url(home, record.name))
        let volume = try GameContent(home, [record]).volume(record.name)
        for path in volume.paths { try volume.data(path).writeFile(folder.appendingPathComponent(path)) }
        try Data().write(to: folder.appendingPathComponent(".DS_Store"))
        let rebuilt = try GameImage(GameNode.tree(folder: folder))
        #expect(try rebuilt.stream { _ in } == record.sha256)
    }

    @Test func byteOrder() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        func file(_ name: String) -> GameNode { GameNode(Array(name.utf8)) { GameMemory(data: Data()) } }
        let root = GameNode([]), folder = GameNode(Array("a".utf8))
        folder.children = [file("1")]
        root.children = [file("b"), file("A"), folder]
        try render(GameImage(root)).data.write(to: scratch)
        #expect(try GameVolume(scratch).paths == ["A", "a/1", "b"])
    }

    @Test func fileDigests() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let files = try JSON.read(fixtures.appendingPathComponent("expected.json").path)["files"]
        for (record, image) in try images("ticket.pkg") {
            try render(image).data.write(to: scratch)
            let volume = try GameVolume(scratch)
            for (path, hash) in try files[record.name].fields where path != "rom_switch/empty.bin" {
                #expect(volume.has(path))
                #expect(try sha256(volume.data(path)) == hash)
            }
            #expect(throws: ModKitError.self) { try volume.data("missing") }
        }
    }

    @Test func installation() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let home = DeviceHome(scratch), contents = try images("standard.pkg"), records = contents.map(\.record)
        try home.prepare()
        let empty = GameContent(home, records)
        #expect(empty.installed.isEmpty)
        #expect(empty.wrong.isEmpty)
        for (record, image) in contents.reversed() {
            try render(image).data.write(to: GameContent.url(home, record.name))
        }
        let ready = GameContent(home, records)
        #expect(ready.installed == ["romfs", "1", "23", "24", "26"])
        #expect(ready.wrong.isEmpty)

        let base = GameContent.url(home, "romfs"), dlc = GameContent.url(home, "1")
        try Data(contentsOf: base).dropLast().write(to: base)
        var data = try Data(contentsOf: dlc)
        data[data.endIndex - 1] ^= 1
        try data.write(to: dlc)
        try Data().write(to: home.aoc.appendingPathComponent("99.img"))
        try Data().write(to: home.aoc.appendingPathComponent("15.img.part"))
        let damaged = GameContent(home, records)
        #expect(damaged.installed == ["23", "24", "26"])
        #expect(damaged.wrong.map(\.name) == ["romfs", "1", "99"])
        #expect(damaged.wrong.map(\.reason) == [
            "坏了，或者不是这一版的", "坏了，或者不是这一版的", "不是这个应用要的 DLC",
        ])
    }

    @Test func registeredImages() throws {
        let current = gameRecords("v589824"), previous = gameRecords("v524288")
        #expect(current.count == 28)
        #expect(current.reduce(0) { $0 + $1.bytes } == 41_944_453_214)
        #expect(previous.count == 21)
        #expect(previous.reduce(0) { $0 + $1.bytes } == 20_564_959_221)
        for records in [current, previous] {
            #expect(records.first?.name == "romfs")
            #expect(records.first?.title == "0100F3100DA46800")
        }
        for old in previous.dropFirst() {
            let new = try #require(current.first { $0.name == old.name })
            #expect(new.title == old.title)
            #expect(new.version == old.version)
            #expect(new.bytes == old.bytes)
            #expect(new.sha256 == old.sha256)
            #expect(new.index == old.index)
            #expect(new.label == old.label)
            #expect(new.songs == old.songs)
        }
        #expect(current.first { $0.title == "0100F3100DA47004" }?.songs.count == 6)
        #expect(current.first { $0.title == "0100F3100DA47022" }?.songs.count == 11)
    }

    @Test func deviceHome() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let home = DeviceHome(scratch)
        #expect(home.content.path == scratch.path + "/Documents/游戏内容")
        #expect(home.aoc.path == scratch.path + "/Documents/游戏内容/aoc")
        #expect(home.inbox.path == scratch.path + "/Documents/导入")
        #expect(home.base.path == scratch.path + "/Library/Application Support/Base")
        #expect(home.mods.path == scratch.path + "/Library/Application Support/Mods")
        #expect(home.keys.path == scratch.path + "/Library/Application Support/Keys/prod.keys")
        #expect(home.records.path == scratch.path + "/Library/Application Support/JP108-user1-records.sqlite3")
        try home.prepare()
        for dir in [home.content, home.inbox] {
            #expect(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        }
    }
}
