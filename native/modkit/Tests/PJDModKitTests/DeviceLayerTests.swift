import Foundation
import Testing
@testable import PJDModKit

struct DeviceLayerTests {
    @Test func deviceLayerDifferences() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let same = Data("same".utf8), old = Data("old".utf8), new = Data("new".utf8)
        let base: JSON = ["romfs/same": same.fileRecord, "romfs/change": old.fileRecord]
        let layer = try DeviceLayer(root, base: "fixture", files: base)
        try layer.write(["same": same, "change": new, "add": new], media: [:], romfs: [])
        _ = try layer.finish(songs: [])
        let files = try JSON.read(root.appendingPathComponent("layer.json").path)["files"]
        #expect(try inventory(root.path) == ["layer.json", "romfs/add", "romfs/change"])
        #expect(try files.matches(["romfs/change": new.fileRecord, "romfs/add": new.fileRecord]))
    }

    @Test func layerRecords() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("audio"), audio = Data("audio".utf8)
        try audio.writeFile(source)
        let out = root.appendingPathComponent("layer")
        let layer = try DeviceLayer(out, base: "fixture", files: [:])
        try layer.write(["table": Data("table".utf8)], media: ["song": (source, sha256(audio))], romfs: [])
        try layer.tables([], rows: [], font: .empty)
        let reference = try payloadFiles(out.path)
        _ = try layer.finish(songs: [])
        let files = try JSON.read(out.appendingPathComponent("layer.json").path)["files"]
        #expect(try files.matches(reference))
    }

    @Test(arguments: ["extra", "short"])
    func layerFileMismatch(_ change: String) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layer = try DeviceLayer(root, base: "fixture", files: [:])
        try layer.write(["short": Data("table".utf8)], media: [:], romfs: [])
        try Data([0]).write(to: root.appendingPathComponent("romfs/" + change))
        let error = #expect(throws: ModKitError.self) { try layer.finish(songs: []) }
        #expect(error?.message == "文件回读不符 romfs/\(change)")
    }

    @Test func deviceRuntimeTables() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layer = try DeviceLayer(root, base: "fixture", files: [:])
        let rows: [JSON] = [
            ["slot": .int(983), "key": .string("a/pv-1"), "charts": [
                "a": ["difficulty": .string("extreme"), "edition": .int(0), "revision": .string("rev1")]]],
            ["slot": .int(984), "key": .string("b/pv-2"), "charts": [
                "b": ["difficulty": .string("extreme"), "edition": .int(1), "revision": .string("rev2")]]],
        ]
        let plan = FontPlan(files: [:], cells: [[4,8,16,20],[12,16,20,24]], extra: ["↗","█"], tables: [:])
        try layer.tables(rows.map(SongIdentity.init), rows: rows, font: plan)
        let roster = "983\ta/pv-1\t6a71566b4c394bd5f6db91648acda7ed77616352edfc543f8319c922eff1a97e\t1\n"
            + "984\tb/pv-2\t4382ca7db1b26cba565d7fd3f9ebfbdcf95975c71771b91170e606a2bab28089\t2\n"
        let font = "cell\t4\t8\t16\t20\ncell\t12\t16\t20\t24\nextra\t2197\nextra\t2588\n"
        let file = root.appendingPathComponent("tables/font.tsv")
        #expect(try Data(contentsOf: root.appendingPathComponent("tables/roster.tsv")) == Data(roster.utf8))
        #expect(try Data(contentsOf: file) == Data(font.utf8))
        try layer.tables([], rows: [], font: .empty)
        #expect(try Data(contentsOf: file).isEmpty)
    }
}
