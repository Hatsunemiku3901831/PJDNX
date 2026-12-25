import Foundation
import Testing
@testable import PJDModKit

struct GamePackageTests {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/game")
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: fixtures.appendingPathComponent(name))
    }

    @Test func wholePackages() throws {
        for name in ["standard.pkg", "ticket.pkg", "plain.pkg"] {
            let keys = try GameKeys(name == "plain.pkg" ? Data() : fixture("keys.txt"))
            try check(GamePackage(fixtures.appendingPathComponent(name)), keys)
        }
    }

    @Test func paddedAndSplitPackages() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let bytes = try fixture("standard.pkg"), keys = try GameKeys(fixture("keys.txt"))
        let padded = scratch.appendingPathComponent("padded.pkg")
        try (Data(count: 0x1000) + bytes).writeFile(padded)
        try check(GamePackage(padded), keys)

        let parts = try (0...2).map { index in
            let url = scratch.appendingPathComponent("0\(index)")
            try bytes.dropFirst(70_001 * index).prefix(70_001).write(to: url)
            return url
        }
        try check(GamePackage(scratch, parts: parts), keys)
    }

    private struct Contents {
        let keys: GameKeys, tickets: GameTickets, ncas: [NCA], titles: [GameTitle]

        init(_ entries: [GameEntry], _ keys: GameKeys) throws {
            let tickets = try GameTickets(entries)
            let ncas = try entries.filter { $0.name.hasSuffix(".nca") }.compactMap { try NCA($0, keys) }
            (self.keys, self.tickets, self.ncas) = (keys, tickets, ncas)
            titles = try ncas.filter(\.isMeta).map { try GameTitle($0, keys, tickets) }
        }

        func section(_ title: GameTitle) throws -> NCASection {
            let id = try #require(title.main)
            let nca = try #require(ncas.first { $0.entry.name == id + ".nca" })
            return try nca.section(NCA.rom, keys, tickets)
        }
    }

    private func check(_ package: GamePackage, _ keys: GameKeys) throws {
        let contents = try Contents(gameEntries(package), keys), titles = contents.titles
        #expect(titles.count == 6)
        let base = try #require(titles.first { $0.type == GameTitle.application })
        #expect(base.version == 0)
        #expect(titles.first { $0.type == GameTitle.update }?.version == 589824)
        #expect(titles.first { $0.id == "0100ABCDEF011001" }?.version == 131072)

        let expected = try JSON.read(fixtures.appendingPathComponent("expected.json").path)
        let original = try contents.section(base)
        for record in try expected["records"].items {
            let id = try record["title"].text, name = try record["name"].text
            let title = try #require(titles.first { $0.id == id })
            let bytes = try contents.section(title).rom(over: title.type == GameTitle.update ? original : nil)
            let rom = try #require(bytes)
            let root = try #require(try GameNode.tree(rom: rom))
            let files = try expected["files"][name].pairs.map { try $0 + " " + $1.text }
            let actual = try paths(root, prefix: "")
            #expect(actual.sorted(by: byteOrder) == files.sorted(by: byteOrder))
        }
    }

    private func paths(_ node: GameNode, prefix: String) throws -> [String] {
        var result = [String]()
        for child in node.children {
            let path = prefix + String(decoding: child.name, as: UTF8.self)
            if let open = child.open {
                result.append(try path + " " + sha256(open().bytes(0, child.size)))
            } else {
                result += try paths(child, prefix: path + "/")
            }
        }
        return result
    }

    private func byteOrder(_ a: String, _ b: String) -> Bool { a.utf8.lexicographicallyPrecedes(b.utf8) }

    @Test func keyFile() {
        let text = "\u{FEFF} TITLEKEK_0A = ABCDEFABCDEFABCDEFABCDEFABCDEF01 \r\n"
            + "HEADER_KEY = 0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF\r\n"
            + "# titlekek_01 = 0123456789abcdef0123456789abcdef\r\n"
            + "master_key_00 = 0123456789abcdef0123456789abcdef\r\n"
            + "titlekek_02 = 0123456789abcdef0123456789abcde\r\n"
        let expected = "header_key = 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n"
            + "titlekek_0a = abcdefabcdefabcdefabcdefabcdef01\n"
        let matches = GameKeys(Data(text.utf8)).text == expected
        #expect(matches)
    }

    @Test func invalidPackages() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let random = Data((0..<5_000).map { _ in UInt8.random(in: 128...255) })
        let short = try fixture("standard.pkg").prefix(150_000)
        try short.write(to: scratch)
        let error = #expect(throws: ModKitError.self) { try gameEntries(GamePackage(scratch)) }
        #expect(error?.message.hasPrefix("没拷完") == true)
        for (data, message) in [(random, GameText.noPackage), (Data(), GameText.damaged)] {
            try data.write(to: scratch)
            let failure = #expect(throws: ModKitError.self) { try gameEntries(GamePackage(scratch)) }
            #expect(failure?.message == message)
        }
    }

    private func dlc(_ entries: [GameEntry], _ keys: GameKeys) throws -> NCASection {
        let contents = try Contents(entries, keys)
        let first = try #require(contents.titles.first { $0.id == "0100ABCDEF011001" })
        return try contents.section(first)
    }

    @Test func missingAndWrongKeys() throws {
        let entries = try gameEntries(GamePackage(fixtures.appendingPathComponent("ticket.pkg")))
        let text = try String(decoding: fixture("keys.txt"), as: UTF8.self)
        let lines = text.split(separator: "\n").filter { !$0.hasPrefix("titlekek_0a") }.joined(separator: "\n")
        let missing = GameKeys(Data(lines.utf8))
        let error = #expect(throws: ModKitError.self) { try dlc(entries, missing) }
        #expect(error?.message == "少了密钥 titlekek_0a。\n请从主机重新导出一份 prod.keys，再选进来。\n别的照常。")
        #expect(missing.missing == ["titlekek_0a"])

        let wrong = GameKeys(Data((lines + "\ntitlekek_0a = " + String(repeating: "22", count: 16)).utf8))
        let rom = try dlc(entries, wrong).rom(over: nil)
        let tree = try rom.flatMap { try GameNode.tree(rom: $0) }
        #expect(tree == nil)

        let header = GameKeys(Data(("header_key = " + String(repeating: "22", count: 32)).utf8))
        let first = try #require(entries.first { $0.name.hasSuffix(".nca") })
        #expect(throws: ModKitError.self) { try NCA(first, header) }
        #expect(header.wrong == ["header_key"])
    }

    @Test func unavailableTickets() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let entries = try gameEntries(GamePackage(fixtures.appendingPathComponent("ticket.pkg")))
        let keys = try GameKeys(fixture("keys.txt"))
        let unticketed = entries.filter { !$0.name.hasSuffix(".tik") }
        let missing = #expect(throws: ModKitError.self) { try dlc(unticketed, keys) }
        #expect(missing?.message == GameText.noTicket)

        var data = try fixture("ticket.pkg")
        for entry in entries where entry.name.hasSuffix(".tik") { data[entry.start + 0x281] = 1 }
        try data.write(to: scratch)
        let bound = #expect(throws: ModKitError.self) { try dlc(gameEntries(GamePackage(scratch)), keys) }
        #expect(bound?.message == GameText.boundTicket)
    }

    @Test func releasedHeader() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        var bytes = try fixture("standard.pkg")
        let entries = try gameEntries(GamePackage(fixtures.appendingPathComponent("standard.pkg")))
        let entry = try #require(entries.first { $0.name.hasSuffix(".nca") })
        bytes.resetBytes(in: entry.start..<(entry.start + 0xC00))
        try bytes.write(to: scratch)
        let cleared = try #require(try gameEntries(GamePackage(scratch)).first { $0.name == entry.name })
        #expect(try NCA(cleared, GameKeys(Data())) == nil)
    }

    @Test func punch() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        var bytes = Data(repeating: 0x51, count: 64 * 1024)
        try bytes.write(to: scratch)
        try GamePackage(scratch).punch(100..<40_000)
        bytes.resetBytes(in: 4096..<36_864)
        #expect(try Data(contentsOf: scratch) == bytes)
    }

    @Test func gameNote() {
        let note = GameNote(ModKitError(GameText.damaged))
        #expect(note.what == "文件坏了，或者没拷完。")
        #expect(note.fix == "请重新拷一份。")
        #expect(note.kept == "别的照常。")
        let error = CocoaError(.fileNoSuchFile)
        let system = GameNote(error)
        #expect(system.what == error.localizedDescription)
        #expect(system.fix == "")
        #expect(system.kept == "")
    }
}
