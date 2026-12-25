import CommonCrypto
import Foundation
import Testing
@testable import PJDModKit

struct DeviceBaseTests {
    @Test func preservesEdenLedger() throws {
        let ledger = try ledgerRows(edenLedger)
        #expect(try ledger.items.count == 144)
        #expect(try sha256(ledger.canonical()) == "58af34e343466aafef4c8ffc87d34bee3ba6fe4770ee8c0e4b4206328f325ea7")
    }

    @Test func deviceBaseInventory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = root.appendingPathComponent("files")
        let sources = [("assets.json", Data("{}".utf8)), ("scenes.json", Data("{}".utf8))]
        for (name, data) in sources { try data.writeFile(files.appendingPathComponent(name)) }
        let records = sources.map { ($0.0, $0.1.fileRecord) }
        try DeviceBase.write(root, files: records, occupied: [], ledger: [], mounts: ["romfs"],
                             manifest: "fixture", costumes: [:])
        let base = try DeviceBase(root)
        #expect(try inventory(files.path) == sources.map(\.0))
        #expect(try base.doc["files"].matches(payloadFiles(files.path)))
        #expect(try base.doc["kit"].text == tablesDigest + "-2")
    }

    @Test func opensSealedArchive() throws {
        let plain = Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 * 7) })
        func words(_ values: [Int]) -> Data { Data.words(values.map { Int(UInt32($0).byteSwapped) }) }
        func seal(_ data: Data, iv: [UInt8]) -> Data {
            var out = [UInt8](repeating: 0, count: data.count + 16), count = 0
            CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                    sealedKey, 16, iv, [UInt8](data), data.count, &out, out.count, &count)
            return Data(iv + out.prefix(count))
        }
        let member = try seal(farcGzip(plain), iv: Array(16..<32))
        let table = words([16, 1, 1, 16]) + Data("spr_sel_pvtmb.bin\0".utf8)
            + words([96, member.count, plain.count, 6])
        let archive = Data("FARC".utf8) + words([88, 6, 0]) + seal(table, iv: Array(0..<16)) + member
        #expect(try openSealed(archive) == plain)
    }

    @Test func deviceSlotLedger() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old: JSON = ["id": .string("old"), "slot": .int(986)]
        let absent: JSON = ["id": .string("absent"), "slot": .int(984)]
        let occupied = Set(1...999).subtracting(983...986)
        try DeviceBase.write(root, files: [], occupied: occupied, ledger: [old, absent],
                             mounts: ["romfs"], manifest: "fixture", costumes: [:])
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
