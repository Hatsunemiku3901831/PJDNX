import Foundation
import Testing
@testable import PJDModKit

struct DevicePackFilesTests {
    @Test func unusedFiles() {
        #expect(!unused("rom/logs", movies: true))
        #expect(!unused("rom/photo_prints/a", movies: true))
        #expect(unused("rom/Osage_Play_Data/a", movies: true))
        #expect(unused("photo_print/a", movies: true))
        #expect(unused("rom/LOGS/a", movies: true))

        #expect(!unused("rom_steam_cn/rom/a", movies: true))
        #expect(!unused("A/Rom_Switch_EN/rom/a", movies: true))
        #expect(unused("rom_steam_fr/rom/a", movies: true))
        #expect(unused("A/ROM_SWITCH_JP/rom/a", movies: true))

        #expect(!unused("rom/movie/a.usm", movies: true))
        #expect(!unused("rom/movies/a.mp4", movies: false))
        #expect(!unused("rom/movie/a.txt", movies: false))
        #expect(unused("rom/MoViE/a.UsM", movies: false))
        #expect(unused("movie/sub/a.MP4", movies: false))
    }

    @Test func fileOrder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let paths = ["a/rom/2d/x.farc", "a/ROM_STEAM_CN/rom/2d/X.farc", "a/rom_steam_en/rom/2d/x.farc",
                     "a/rom_steam_en/rom/2d/y.farc", "b/rom_steam_cn/rom/2d/x.farc", "a/rom/.DS_Store",
                     "a/rom/__MACOSX/a.txt", "a/rom_steam_fr/rom/a.txt", "a/readme.txt"]
        for path in paths { try Data(path.utf8).writeFile(folder.appendingPathComponent(path)) }
        let (config, roots) = try sources(folder, config: ["include": .strings(["a", "b"])])
        let pack = try DevicePackFiles(folder, config: config, roots: roots)
        #expect(pack.keys == ["2d/x.farc", "2d/y.farc"])
        #expect(pack.files["2d/x.farc"]?.path == "2d/X.farc")
        #expect(try pack.read("2d/x.farc") == Data("a/ROM_STEAM_CN/rom/2d/X.farc".utf8))
        #expect(try pack.read("2d/y.farc") == Data("a/rom_steam_en/rom/2d/y.farc".utf8))
    }

    @Test func packTitle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("カ\u{3099}")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let named = try DevicePackFiles(folder, config: ["name": .string("甲")], roots: [folder])
        let unnamed = try DevicePackFiles(folder, config: [:], roots: [folder])
        #expect(named.title == "甲")
        #expect(unnamed.title.utf8.elementsEqual("ガ".utf8))
    }

    @Test func candidateNames() {
        let table: JSON = [
            "cn": ["customize": ["5": .string("中")]], "cstm_item": ["5": .string("通")],
            "en": ["customize": ["5": .string("EN")]],
        ]
        let sections = ["customize", "cstm_item"]
        #expect(packNames(table, sections, 5, "甲") == ["中", "通", "甲", "EN"])
        #expect(packNames(table, sections, 5, " ") == ["中", "通", "EN"])
    }

    @Test func shownNames() {
        let glyphs = Glyphs("甲乙 ".unicodeScalars), fallback = "乙 丙5"
        #expect(shownName(["甲丙 ", "乙"], glyphs: glyphs, fallback: fallback) == "乙")
        #expect(shownName(["甲\u{200b}乙"], glyphs: glyphs, fallback: fallback) == "甲乙")
        #expect(shownName(["丙"], glyphs: glyphs, fallback: fallback) == "乙")
    }

    @Test func firstFitGaps() {
        let ranges = [[20000, 20001], [20002, 20010]]
        #expect(firstFit(ranges, from: 20000, count: 1) == 20001)
        #expect(firstFit(ranges, from: 20000, count: 2) == 20010)
        #expect(firstFit([], from: 4000, count: 3) == 4000)
        #expect(firstFit([[4001, 4005]], from: 4000, count: 1) == 4000)
        #expect(firstFit([[5, 9]], from: 4000, count: 2) == 4000)
    }

    @Test func recordsOutput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        try Data([4, 5]).writeFile(source)
        var output = DeviceOutput(root: root)
        try output.put("z/data", Data([1]))
        try output.put("a/file.farc", [("member", [Data([2]), Data([3])])])
        try output.copy("b/copy", from: source)
        let files = root.appendingPathComponent("files")
        #expect(try Data(contentsOf: files.appendingPathComponent("z/data")) == Data([1]))
        let archive = try DeviceArchive(Data(contentsOf: files.appendingPathComponent("a/file.farc")))
        #expect(try archive.member("member") == Data([2, 3]))
        #expect(try Data(contentsOf: files.appendingPathComponent("b/copy")) == Data([4, 5]))
        #expect(output.files.map(\.0) == ["z/data", "a/file.farc", "b/copy"])
        for (path, entry) in output.files {
            #expect(try entry.matches(record(files.appendingPathComponent(path).path)))
        }
    }
}
