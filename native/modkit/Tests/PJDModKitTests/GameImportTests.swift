import Foundation
import Testing
@testable import PJDModKit

struct GameImportTests {
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/game")
    private var keys: URL { fixtures.appendingPathComponent("keys.txt") }
    private var home: DeviceHome { DeviceHome(scratch) }
    private var package: URL { scratch.appendingPathComponent("all.xci") }
    private let names = ["romfs", "1", "23", "24", "26"]

    private func game(_ versions: [String: Int] = [:]) throws -> GameImport {
        let rows = try JSON.read(fixtures.appendingPathComponent("expected.json").path)["records"].items
        let records = try rows.map { row in
            let name = try row["name"].text
            return try GameRecord(name: name, title: row["title"].text, bytes: row["bytes"].integer, label: "",
                                  songs: [], version: versions[name] ?? row["version"].integer,
                                  sha256: row["sha256"].text, index: row["index"].text)
        }
        return GameImport(home, records, others: [])
    }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: fixtures.appendingPathComponent(name))
    }

    private typealias Member = (name: String, data: Data)

    private func members(_ package: String = "ticket.pkg") throws -> [Member] {
        try gameEntries(GamePackage(fixtures.appendingPathComponent(package))).map {
            try ($0.name, $0.bytes(0, $0.size))
        }
    }

    private func pfs(_ members: [Member]) -> Data {
        var names = Data(), table = Data(), data = Data()
        for (name, bytes) in members {
            table += Data.words([data.count, 0, bytes.count, 0, names.count, 0])
            names += Data(name.utf8) + [0]
            data += bytes
        }
        return Data("PFS0".utf8) + Data.words([members.count, names.count, 0]) + table + names + data
    }

    private func checkParts() throws {
        let files = try inventory(home.content.path)
        #expect(!files.contains { $0.hasSuffix(".part") })
    }

    @Test(arguments: ["standard.pkg", "ticket.pkg", "plain.pkg", "split", "loose", "folders"])
    func importSources(_ kind: String) throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), folder = scratch.appendingPathComponent("source")
        var source = package, file: URL? = keys
        switch kind {
        case "split":
            let data = try fixture("standard.pkg")
            for i in 0...2 {
                try data.dropFirst(i * 70_001).prefix(70_001).writeFile(package.appendingPathComponent("0\(i)"))
            }
        case "loose":
            source = folder
            for (name, data) in try members() { try data.writeFile(folder.appendingPathComponent(name)) }
            try game.storeKeys(keys)
            file = nil
        case "folders":
            source = folder
            file = nil
            let seed = DeviceHome(scratch.appendingPathComponent("seed"))
            try fixture("plain.pkg").writeFile(package)
            _ = try GameImport(seed, game.records, others: []).run([package], available: { .max })
            for name in names {
                let volume = try GameVolume(GameContent.url(seed, name))
                let root = folder.appendingPathComponent(name + "/romfs")
                for path in volume.paths { try volume.data(path).writeFile(root.appendingPathComponent(path)) }
            }
        default:
            try fixture(kind).writeFile(package)
            if kind == "plain.pkg" { file = nil }
        }
        let results = try game.run([source], keys: file, available: { .max })
        #expect(results.map(\.name) == names)
        #expect(results.allSatisfy { $0.ok })
        for record in game.records {
            #expect(try digest(GameContent.url(home, record.name).path) == record.sha256)
        }
        try checkParts()
    }

    @Test func versions() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let entries = try members(), game = try game()
        try pfs(Array(entries.prefix(2))).writeFile(package)
        #expect(try game.scan([package], keys: keys).rows[0].note == GameNote(GameText.noUpdate))
        try pfs(Array(entries[2..<7])).write(to: package)
        #expect(try game.scan([package], keys: keys).rows[0].note == GameNote(GameText.noBase))
        try pfs(entries).write(to: package)
        let other = try self.game(["romfs": 524288, "1": 0]).scan([package], keys: keys)
        #expect(other.rows[0].note == GameNote(GameText.otherVersion("更新", "1.0.9", "1.0.8")))
        #expect(other.rows[1].note == GameNote(GameText.otherVersion(" DLC ", "v131072", "v0")))
        #expect(other.rows.dropFirst(2).map(\.state) == [.found, .found, .found])
    }

    @Test func unavailableKeys() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), file = scratch.appendingPathComponent("partial.keys")
        try fixture("ticket.pkg").writeFile(package)
        let absent = try game.scan([package])
        #expect(absent.keys == .none)
        #expect(absent.refused.isEmpty)
        let lines = try String(decoding: fixture("keys.txt"), as: UTF8.self).split(separator: "\n")
        try Data(lines.filter { !$0.hasPrefix("titlekek_0a") }.joined(separator: "\n").utf8).write(to: file)
        let partial = try game.scan([package], keys: file)
        #expect(partial.keys == .missing)
        #expect(partial.missingKeys == ["titlekek_0a"])
        #expect(partial.refused.isEmpty)
        try Data(("header_key = " + String(repeating: "22", count: 32)).utf8).write(to: file)
        let wrong = try game.scan([package], keys: file)
        #expect(wrong.keys == .wrong)
        #expect(wrong.refused.isEmpty)
    }

    @Test func severalKeyFiles() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), titles = scratch.appendingPathComponent("title.keys")
        try Data("0100abcdef011001 = 00".utf8).writeFile(titles)
        let error = #expect(throws: ModKitError.self) { try game.storeKeys([titles]) }
        #expect(error?.message == GameText.noHeaderKey("title.keys"))
        #expect(!game.hasKeys)
        try game.storeKeys([keys, titles])
        try fixture("standard.pkg").writeFile(package)
        #expect(try game.scan([package]).keys == .fine)
        try game.storeKeys([])
    }

    @Test func leftoverParts() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game()
        try fixture("plain.pkg").writeFile(package)
        _ = try game.run([package], names: ["1"], available: { .max })
        for name in ["romfs", "1"] {
            try Data(count: 9).write(to: GameContent.url(home, name).appendingPathExtension("part"))
        }
        try game.clearParts()
        #expect(try inventory(home.content.path) == ["aoc/1.img"])
    }

    // The size is right and the tail is still empty, as after an interrupted copy to an exFAT disk.
    @Test func halfCopied() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), entries = try members()
        func scan(_ members: [Member], missing: Int) throws -> GameScan {
            var data = pfs(members)
            data.resetBytes(in: (data.count - missing)..<data.count)
            try data.writeFile(package)
            return try game.scan([package], keys: keys)
        }
        let whole = try scan(entries, missing: entries[3...].reduce(0) { $0 + $1.data.count })
        #expect(whole.rows[0].note == GameNote(GameText.noUpdate))
        #expect(whole.refused.map(\.source) == ["all.xci"])
        #expect(whole.refused.map(\.note) == [GameNote(GameText.damaged)])
        // Small files first, so the titles are known and only the content stops halfway.
        for (all, one) in try [(entries, 7..<10), (members("plain.pkg"), 5..<7)] {
            #expect(try scan(all[one].reversed(), missing: 2_560).rows[1].note == GameNote(GameText.damaged))
            let game = try scan(all[0..<2] + all[2..<one.lowerBound].reversed(), missing: 48_640)
            #expect(game.rows[0].note == GameNote(GameText.damaged))
            #expect(game.keys == .fine)
        }
    }

    @Test func unusableMembers() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), entries = try members()
        func note(_ entries: [Member]) throws -> GameNote? {
            try pfs(entries).writeFile(package)
            return try game.scan([package], keys: keys).rows[0].note
        }
        #expect(try note(entries.filter { !$0.name.hasSuffix(".tik") }) == GameNote(GameText.noTicket))
        var bound = entries
        for i in bound.indices where bound[i].name.hasSuffix(".tik") { bound[i].data[0x281] = 1 }
        #expect(try note(bound) == GameNote(GameText.boundTicket))
        #expect(try note(Array(entries.dropFirst())) == GameNote(GameText.lost("6f3ae7f4")))
        var packed = entries
        packed[0].name = packed[0].name.replacingOccurrences(of: ".nca", with: ".ncz")
        #expect(try note(packed) == GameNote(GameText.packed()))
    }

    @Test func mixedFolder() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), source = scratch.appendingPathComponent("a.xci")
        let mod = scratch.appendingPathComponent("mod")
        try fixture("standard.pkg").writeFile(source)
        try Data().writeFile(mod.appendingPathComponent("config.toml"))
        try Data().write(to: scratch.appendingPathComponent("readme.txt"))
        let scan = try game.scan([scratch], keys: keys)
        #expect(scan.rows.map(\.state) == [.found, .found, .found, .found, .found])
        #expect(scan.refused.isEmpty)
        try FileManager.default.removeItem(at: source)
        #expect(try game.scan([scratch]).refused.isEmpty)
        try FileManager.default.removeItem(at: mod)
        #expect(try game.scan([scratch]).refused.map(\.note) == [GameNote(GameText.nothing)])
    }

    @Test func originals() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), folder = home.inbox.appendingPathComponent("盘")
        let seed = DeviceHome(scratch.appendingPathComponent("seed"))
        try fixture("plain.pkg").writeFile(package)
        _ = try GameImport(seed, game.records, others: []).run([package], available: { .max })
        for name in names {
            let volume = try GameVolume(GameContent.url(seed, name))
            let root = folder.appendingPathComponent(name)
            for path in volume.paths { try volume.data(path).writeFile(root.appendingPathComponent(path)) }
        }
        let data = try fixture("ticket.pkg"), entries = try members()
        try fixture("standard.pkg").writeFile(folder.appendingPathComponent("a.xci"))
        try data.prefix(70_001).writeFile(folder.appendingPathComponent("b.nsp/00"))
        try data.dropFirst(70_001).writeFile(folder.appendingPathComponent("b.nsp/01"))
        try entries[0].data.writeFile(folder.appendingPathComponent("loose.nca"))
        let ticket = entries.first { $0.name.hasSuffix(".tik") }!
        try ticket.data.writeFile(folder.appendingPathComponent("loose.tik"))
        try fixture("keys.txt").writeFile(folder.appendingPathComponent("自制.keys"))
        for path in ["c.zip", "说明.txt", "M/config.toml", "外套/EdenMasochistEditPack/config.toml"] {
            try Data().writeFile(folder.appendingPathComponent(path))
        }
        try data.writeFile(folder.appendingPathComponent("M/x.nsp"))
        try data.dropLast().writeFile(folder.appendingPathComponent("坏.nsp"))
        let expected = ["a.xci", "b.nsp/00", "b.nsp/01", "loose.nca", "loose.tik", "romfs", "1", "26"]
            .map { folder.appendingPathComponent($0).standardizedFileURL }
        for file in [keys, nil] {
            let originals = try game.scan([folder], keys: file).originals.map(\.standardizedFileURL)
            #expect(originals.count == expected.count && Set(originals) == Set(expected))
        }
    }

    @Test func mismatch() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game()
        var entries = try members()
        entries[2].data[0x3000] ^= 1
        try pfs(entries).writeFile(package)
        let results = try game.run([package], keys: keys, available: { .max })
        #expect(results.map(\.name) == names)
        #expect(results.map(\.note) == [GameNote(GameText.mismatch), nil, nil, nil, nil])
        #expect(GameContent(home, game.records).installed == ["1", "23", "24", "26"])
        try checkParts()
    }

    @Test func availableSpace() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game()
        try fixture("standard.pkg").writeFile(package)
        let short = try game.run([package], keys: keys, available: { GameText.reserve + 36_123 })
        #expect(short.map(\.name) == ["romfs"])
        #expect(short.first?.note?.what.hasPrefix("放不下。") == true)
        #expect(try inventory(home.content.path).isEmpty)
        let exact = try game.run([package], keys: keys, available: { GameText.reserve + 36_124 })
        #expect(exact.map(\.name) == names)
        #expect(exact.allSatisfy { $0.ok })
    }

    @Test func interrupted() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), data = try fixture("standard.pkg")
        try data.writeFile(package)
        var asked = 0
        let results = try game.run([package], keys: keys, available: {
            asked += 1
            if asked == 2 { try FileHandle(forWritingTo: package).truncate(atOffset: 0) }
            return .max
        })
        #expect(results.map(\.name) == ["romfs", "1"])
        #expect(results.map(\.note) == [nil, GameNote(GameText.interrupted("all.xci"))])
        try checkParts()
        let scan = try game.scan([package], keys: keys)
        #expect(scan.rows[0].state == .installed)
        #expect(scan.refused.map(\.source) == ["all.xci"])
        try data.write(to: package)
        let rest = try game.run([package], keys: keys, available: { .max })
        #expect(rest.map(\.name) == ["1", "23", "24", "26"])
        #expect(rest.allSatisfy { $0.ok })
    }

    @Test func unavailableSource() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), missing = scratch.appendingPathComponent("gone.nsp")
        let ticket = scratch.appendingPathComponent("short.tik")
        try fixture("standard.pkg").writeFile(package)
        try Data(count: 100).write(to: ticket)
        let scan = try game.scan([missing, ticket, package], keys: keys)
        #expect(scan.rows.map(\.state) == [.found, .found, .found, .found, .found])
        #expect(scan.refused.map(\.source) == ["gone.nsp"])
        #expect(scan.refused.map(\.note) == [GameNote(GameText.gone)])
    }

    @Test func cancellation() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game()
        try fixture("standard.pkg").writeFile(package)
        var bytes = [Int]()
        let error = #expect(throws: ModKitError.self) {
            try game.run([package], keys: keys, available: { .max }, progress: { bytes.append($0.bytes) },
                         cancelled: { bytes.count == 2 })
        }
        #expect(error?.message == "已取消")
        #expect(bytes == [31_402, 34_992])
        try checkParts()
        let rest = try game.run([package], keys: keys, available: { .max })
        #expect(rest.map(\.name) == ["23", "24", "26"])
        #expect(rest.allSatisfy { $0.ok })
    }

    @Test func reofferVerifiedBad() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game()
        try fixture("plain.pkg").writeFile(package)
        let first = try game.run([package], available: { .max })
        #expect(first.filter(\.ok).map(\.name) == names)
        let file = GameContent.url(home, "romfs")
        var data = try Data(contentsOf: file)
        data[32] ^= 1
        try data.write(to: file)
        let bad = Set(try game.verify().filter { !$0.ok }.map(\.name))
        #expect(bad == ["romfs"])
        let rows = try game.scan([package]).rows
        #expect(rows.map(\.state) == [.installed, .installed, .installed, .installed, .installed])
        let offered = try game.scan([package], again: bad).rows
        #expect(offered.map(\.state) == [.found, .installed, .installed, .installed, .installed])
        #expect(try game.scan([], again: bad).rows[0].state == .missing)
        let repaired = try game.run([package], names: Array(bad), available: { .max })
        #expect(repaired.map(\.name) == ["romfs"])
        #expect(repaired.allSatisfy { $0.ok })
        #expect(try game.verify().filter(\.ok).map(\.name) == names)
    }

    @Test func reinstall() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game()
        try fixture("standard.pkg").writeFile(package)
        _ = try game.run([package], keys: keys, available: { .max })
        let again = try game.run([package], keys: keys, names: ["1"], available: { .max })
        #expect(again.map(\.name) == ["1"])
        #expect(again.allSatisfy { $0.ok })
    }

    @Test func consume() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), data = try fixture("standard.pkg")
        let source = home.inbox.appendingPathComponent("all.xci")
        try data.writeFile(source)
        var before = stat(), after = stat()
        #expect(stat(source.path, &before) == 0)
        let first = try game.run([source], keys: keys, names: ["1", "26"], consume: true, available: { .max })
        #expect(first.map(\.name) == ["1", "26"])
        #expect(first.allSatisfy { $0.ok })
        #expect(stat(source.path, &after) == 0)
        #expect(after.st_size == before.st_size)
        #expect(after.st_blocks < before.st_blocks)
        let scan = try game.scan([source], keys: keys)
        #expect(scan.rows.map(\.state) == [.found, .installed, .found, .found, .installed])
        let rest = try game.run([source], keys: keys, consume: true, available: { .max })
        #expect(rest.map(\.name) == ["romfs", "23", "24"])
        #expect(rest.allSatisfy { $0.ok })
        #expect(!exists(source))

        try data.write(to: package)
        try game.remove(names)
        _ = try game.run([package], keys: keys, names: ["1", "26"], consume: true, available: { .max })
        #expect(try Data(contentsOf: package) == data)
        _ = try game.run([package], keys: keys, consume: true, available: { .max })
        #expect(try Data(contentsOf: package) == data)
    }

    @Test func consumeMixedSources() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), source = home.inbox.appendingPathComponent("all.nsp")
        let one = try members()[7], loose = home.inbox.appendingPathComponent(one.name)
        try fixture("ticket.pkg").writeFile(source)
        try one.data.write(to: loose)
        let sources = [source, loose]
        let first = try game.run(sources, keys: keys, names: ["romfs", "23", "24", "26"],
                                 consume: true, available: { .max })
        #expect(first.map(\.name) == ["romfs", "23", "24", "26"])
        #expect(first.allSatisfy { $0.ok })
        #expect(exists(source))
        #expect(exists(loose))
        let before = try game.scan(sources, keys: keys)
        #expect(before.rows[1].state == .found)
        #expect(before.keys == .fine)
        try game.remove(["24"])
        let after = try game.scan(sources, keys: keys)
        #expect(after.rows[3].note == GameNote(GameText.lost("becdcec9")))
        #expect(after.rows[1].state == .found)
        #expect(after.keys == .fine)
        let rest = try game.run(sources, keys: keys, names: ["1"], consume: true, available: { .max })
        #expect(rest.map(\.name) == ["1"])
        #expect(rest.allSatisfy { $0.ok })
        #expect(!exists(source))
        #expect(!exists(loose))
    }

    @Test func consumeSeparatePackages() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), entries = try members()
        let base = home.inbox.appendingPathComponent("base.nsp")
        let update = home.inbox.appendingPathComponent("update.nsp")
        let dlc = home.inbox.appendingPathComponent("one.nsp")
        try pfs(Array(entries[0..<2])).writeFile(base)
        try pfs(Array(entries[2..<7])).write(to: update)
        try pfs(Array(entries[7..<10])).write(to: dlc)
        var original = stat(), patch = stat(), asked = 0
        #expect(stat(base.path, &original) == 0)
        #expect(stat(update.path, &patch) == 0)
        let result = try game.run([base, update, dlc], keys: keys, consume: true, available: {
            asked += 1
            if asked == 2 {
                #expect(!exists(base))
                #expect(!exists(update))
                var file = stat()
                let open = (0..<getdtablesize()).contains {
                    fstat($0, &file) == 0 && [original.st_ino, patch.st_ino].contains(file.st_ino)
                }
                #expect(!open)
            }
            return .max
        })
        #expect(result.map(\.name) == ["romfs", "1"])
        #expect(result.allSatisfy { $0.ok })
        #expect(asked == 2)
    }

    @Test func consumeKeepsTheRest() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let game = try game(), entries = try members(), source = home.inbox.appendingPathComponent("all.nsp")
        let update = home.inbox.appendingPathComponent("update.nsp"), file = scratch.appendingPathComponent("old.keys")
        // The update is missing.
        try pfs(Array(entries[0..<2] + entries[7...])).writeFile(source)
        let first = try game.run([source], keys: keys, consume: true, available: { .max })
        #expect(first.map(\.name) == ["1", "23", "24", "26"])
        #expect(first.allSatisfy { $0.ok })
        #expect(try game.scan([source], keys: keys).rows[0].note == GameNote(GameText.noUpdate))
        try pfs(Array(entries[2..<7])).write(to: update)
        let rest = try game.run([source, update], keys: keys, consume: true, available: { .max })
        #expect(rest.map(\.name) == ["romfs"])
        #expect(rest.allSatisfy { $0.ok })
        #expect(!exists(source) && !exists(update))

        // The keys are too old for one add-on, or it was not copied completely.
        let lines = try String(decoding: fixture("keys.txt"), as: UTF8.self).split(separator: "\n")
        try Data(lines.filter { !$0.hasPrefix("titlekek_0a") }.joined(separator: "\n").utf8).write(to: file)
        var torn = entries[9]
        torn.data.resetBytes(in: 0..<torn.data.count)
        for (meta, keys, state) in [(entries[9], file, GameScan.Keys.missing), (torn, keys, .fine)] {
            try game.remove(["1", "23", "24"].filter(GameContent(home, game.records).installed.contains))
            try pfs(members("standard.pkg")[9...] + entries[7...8] + [meta]).write(to: source)
            #expect(try game.scan([source], keys: keys).keys == state)
            let some = try game.run([source], keys: keys, consume: true, available: { .max })
            #expect(some.map(\.name) == ["23", "24"])
            #expect(some.allSatisfy { $0.ok })
            #expect(exists(source))
        }
        try pfs(Array(entries[7...9])).write(to: source)
        let last = try game.run([source], keys: keys, consume: true, available: { .max })
        #expect(last.map(\.name) == ["1"])
        #expect(!exists(source))
    }

    @Test func spaceNeeded() throws {
        let game = try game()
        #expect(game.need(["romfs", "1"], consume: false) == 34_992)
        #expect(game.need(["romfs", "1"], consume: true) == 31_402)
    }
}
