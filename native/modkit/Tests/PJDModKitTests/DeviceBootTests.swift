import Foundation
import Testing
@testable import PJDModKit

struct DeviceBootTests {
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var current: URL { scratch.appendingPathComponent("current") }

    private func layer(_ name: String, format: String = "pjdios-device-layer/1", base: String = "base") throws -> JSON {
        let root = scratch.appendingPathComponent("Layers/" + name)
        try Data([1]).writeFile(root.appendingPathComponent("romfs/x"))
        let doc: JSON = ["format": .string(format), "base": .string(base), "files": ["romfs/x": ["bytes": .int(1)]]]
        let manifest = root.appendingPathComponent("layer.json")
        try doc.save(manifest.path)
        return try ["layer": .string(name), "manifest": .string(digest(manifest.path))]
    }

    @Test func layersInOrder() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        let record = try layer("4").merging(["scenes": layer("7"), "costumes": layer("5"), "resources": layer("6")])
        try record.save(current.path)
        let layers = try mountedLayers(scratch, base: "base")
        #expect(layers.map(\.kind) == ["layer", "scenes", "costumes", "resources"])
        #expect(layers.map { $0.root.lastPathComponent } == ["4", "7", "5", "6"])
        try FileManager.default.removeItem(at: current)
        #expect(try mountedLayers(scratch, base: "base").isEmpty)
    }

    @Test func rejectedLayers() throws {
        defer { try? FileManager.default.removeItem(at: scratch) }
        func reject(_ record: JSON, _ reason: String) throws {
            try record.save(current.path)
            #expect { try mountedLayers(scratch, base: "base") } throws: { ($0 as? ModKitError)?.message == reason }
        }
        try reject(.array([]), "current 无法读取")
        try reject(["scenes": layer("7").merging(["manifest": .string("wrong")])], "场景层：layer.json 与记录的摘要不符")
        try reject(["costumes": layer("5", format: "wrong")], "衣装层：设备层的格式不符")
        try reject(layer("4", base: "old"), "应用更新过，要再点一次“应用更改”")
        let songs = try layer("4")
        try Data([1, 2]).write(to: scratch.appendingPathComponent("Layers/4/romfs/x"))
        try reject(songs, "文件不符：romfs/x")
        let resources = try layer("6")
        try FileManager.default.removeItem(at: scratch.appendingPathComponent("Layers/6/romfs/x"))
        try reject(["resources": resources], "资源层：文件不符：romfs/x")
    }

    @Test func overlayOrder() {
        let layers = ["4", "7", "5", "6"].map { URL(fileURLWithPath: "/Layers/" + $0) }
        let base = URL(fileURLWithPath: "/Base")
        let path = overlayPath(layers, base: base, installed: ["romfs", "11"])
        #expect(path == "/Layers/6/romfs:/Layers/5/romfs:/Layers/7/romfs:/Layers/4/romfs:/Base/MOD/romfs")
        let without = overlayPath(layers, base: base, installed: ["romfs"])
        #expect(without == "/Layers/6/romfs:/Layers/5/romfs:/Layers/7/romfs:/Layers/4/romfs:"
            + "/Base/without-11/romfs:/Base/MOD/romfs")
    }

    @Test func stateWithoutGame() throws {
        let fm = FileManager.default, home = DeviceHome(scratch)
        defer { try? fm.removeItem(at: scratch) }
        func check(_ state: DeviceBoot.State) throws {
            let before = try fm.subpathsOfDirectory(atPath: scratch.path)
            let boot = DeviceBoot(home)
            #expect(boot.state == state)
            if state == .broken { #expect(boot.message?.hasPrefix("本体：") == true) }
            #expect(boot.environment.isEmpty)
            #expect(try fm.subpathsOfDirectory(atPath: scratch.path) == before)
        }
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        try check(.empty)
        let image = home.content.appendingPathComponent("romfs.img"), part = image.appendingPathExtension("part")
        try Data([1, 2, 3]).writeFile(part)
        try check(.empty)
        try fm.moveItem(at: part, to: image)
        try check(.broken)
    }
}
