import Foundation
import Testing
@testable import PJDModKit

final class DeviceIntakeTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    deinit { try? FileManager.default.removeItem(at: root) }

    private func folder(_ name: String, _ files: [String]) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for file in files {
            try Data([1]).writeFile(url.appendingPathComponent(file))
        }
        return url
    }

    @Test func pickedFiles() throws {
        let names = ["A.ZIP", "b.7z", "c.rar", "prod.KEYS", "game.xci", "x.nsp", "没有扩展名"]
        let dir = try folder("文件", names)
        let intake = try DeviceIntake(names.map { dir.appendingPathComponent($0) })
        #expect(intake.mods.map(\.lastPathComponent) == ["A.ZIP", "b.7z", "c.rar"])
        #expect(intake.keys.map(\.lastPathComponent) == ["prod.KEYS"])
        #expect(intake.game.map(\.lastPathComponent) == ["game.xci", "x.nsp", "没有扩展名"])
    }

    @Test func modFolder() throws {
        let pack = try folder("包", ["Config.toml", "rom/a.zip"])
        let intake = try DeviceIntake([pack])
        #expect(intake.mods == [pack])
        #expect(intake.keys.isEmpty)
        #expect(intake.game.isEmpty)
    }

    @Test func mixedFolder() throws {
        let disk = try folder("盘", ["game.xci", "prod.keys", "Eden/one/config.toml", "Eden/two/pack.json",
                                    "Eden/three.7z", ".DS_Store"])
        let intake = try DeviceIntake([disk])
        #expect(intake.game == [disk])
        #expect(intake.keys.map { $0.pathComponents.suffix(2).joined(separator: "/") } == ["盘/prod.keys"])
        #expect(intake.mods.map { $0.pathComponents.suffix(3).joined(separator: "/") } == [
            "盘/Eden/one", "盘/Eden/three.7z", "盘/Eden/two",
        ])
    }

    @Test func modsOnly() throws {
        let dir = try folder("合集", ["one/config.toml", "two/pack.json"])
        let intake = try DeviceIntake([dir])
        #expect(intake.game.isEmpty)
    }

    @Test func emptyFolder() throws {
        let dir = try folder("空", [])
        let intake = try DeviceIntake([dir])
        #expect(intake.mods.isEmpty)
        #expect(intake.keys.isEmpty)
        #expect(intake.game.isEmpty)
    }
}
