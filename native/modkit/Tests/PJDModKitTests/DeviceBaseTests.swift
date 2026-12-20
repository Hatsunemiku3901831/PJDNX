import Foundation
import Testing
@testable import PJDModKit

struct DeviceBaseTests {
    @Test func deviceBaseInventory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = root.appendingPathComponent("input/game.tsv"), rules = root.appendingPathComponent("input/active.json")
        try Data("fixture".utf8).writeFile(profile)
        try JSON.object([]).save(rules.path)
        let sources = [("game.tsv", profile), ("preset/rules/active.json", rules)]
        let kit = String(repeating: "a", count: 64)
        try DeviceBase.write(root, sources: sources, occupied: [], romfs: [], ledger: [], kit: kit)
        let base = try DeviceBase(root)
        let files = root.appendingPathComponent("files")
        #expect(try inventory(files.path) == sources.map(\.0))
        #expect(try base.doc["files"].matches(payloadFiles(files.path)))
        #expect(try base.doc["kit"].text == kit)
    }

    @Test func deviceSlotLedger() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old: JSON = ["id": .string("old"), "slot": .int(986)]
        let absent: JSON = ["id": .string("absent"), "slot": .int(984)]
        let occupied = Set(1...999).subtracting(983...986)
        try DeviceBase.write(root, sources: [], occupied: occupied, romfs: [], ledger: [old, absent], kit: "fixture")
        let base = try DeviceBase(root), ledger = try base.doc["ledger"].items
        let songs: [JSON] = [["id": .string("old"), "original": .int(1)], ["id": .string("b"), "original": .int(2)],
                             ["id": .string("a"), "original": .int(3)]]
        let result = try base.allocate(ledger: ledger, songs: songs)
        let a: JSON = ["id": .string("a"), "slot": .int(983)]
        let b: JSON = ["id": .string("b"), "slot": .int(985)]
        #expect(try result["songs"].matches(.array([a.merging(songs[2]), b.merging(songs[1]), old.merging(songs[0])])))
        #expect(try result["ledger"].matches(.array([a, absent, b, old])))
        do {
            _ = try base.allocate(ledger: ledger, songs: songs + [["id": .string("c"), "original": .int(4)]])
            Issue.record("accepted excess songs")
        } catch let error as ModKitError {
            #expect(error.message == "本批有 4 首，仅余 3 个可分配的位置，已停止整批导入")
        }
    }
}
