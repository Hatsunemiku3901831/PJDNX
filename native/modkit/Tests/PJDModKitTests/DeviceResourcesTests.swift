import Foundation
import Testing
@testable import PJDModKit

struct DeviceResourcesTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var out: URL { root.appendingPathComponent("out") }
    private var pack: DevicePackFiles {
        get throws { try DevicePackFiles(root, config: [:], roots: [root]) }
    }

    private func facts(_ paths: [String], chinese: Set<String> = [], archives: [String: [String]] = [:],
                       sprites: [String: [String]] = [:]) -> DeviceFacts {
        let group = DeviceModelGroup(archive: "A.farc", object: "A_OBJ.bin", texture: "A_TEX.bin",
                                     meshes: [(7, "MESH")])
        let names = Dictionary(paths.map { ($0.lowercased(), $0) }, uniquingKeysWith: { _, b in b })
        return DeviceFacts(modules: [], customs: [], cos: [:], items: [:], groups: ["A": group], textures: [12],
                           categories: [], paths: names, chinese: chinese, archives: archives, sprites: sprites)
    }

    private func archive(_ path: String, _ members: [(String, Data)], compressed: Bool = true) throws {
        try writeArchive(members.map { ($0.0, [$0.1]) }, to: root.appendingPathComponent("rom/" + path),
                         compressed: compressed)
    }

    private func read(_ path: String) throws -> Data {
        try Data(contentsOf: out.appendingPathComponent("files/" + path))
    }

    private var atlas: Data {
        let textures = [2, 3, 1].map { ("T\($0)", texture(4, 4, 9, Data(repeating: $0, count: 16))) }
        return spriteData(textures, [("B", rectangle(0, 0, 0, 4, 4, 4, 4)), ("C", rectangle(1, 0, 0, 4, 4, 4, 4)),
                                     ("A", rectangle(2, 0, 0, 4, 4, 4, 4))])
    }

    @Test func skipReasons() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let simple = ["2d/a/spr_x.farc", "dlc2A_pv_db.txt", "Light_Param/B.txt", "Script/a.dsc", "sound/song/x.ogg"]
        for path in simple + ["a.bin", "Z.bin"] { try Data([3]).writeFile(root.appendingPathComponent("rom/" + path)) }
        try archive("2d/spr_a.farc", [("other.bin", Data([1]))])
        try archive("2d/spr_b.farc", [("spr_b.bin", atlas)])
        try archive("auth_3d/a.farc", [("x", Data([1]))])
        try archive("objset/a.farc", [("a_obj.bin", modelData([("Other", 7, [])], textures: [])),
                                      ("a_tex.bin", textureSet([]))])
        try archive("sound/a.farc", [("b", Data([1]))])
        try Data("OggS".utf8).writeFile(root.appendingPathComponent("rom/sound/bgm/B.ogg"))
        try archive("sound/c.farc", [("x", Data([1]))])
        let file = root.appendingPathComponent("rom/sound/c.farc")
        var broken = try Data(contentsOf: file)
        broken.put(26, [0])
        try broken.write(to: file)
        try farcData("FARC", [], gzip: false, flags: 4).writeFile(root.appendingPathComponent("rom/sound/d.farc"))
        let paths = simple + ["2d/spr_a.farc", "2d/spr_b.farc", "auth_3d/a.farc", "objset/a.farc", "sound/a.farc",
                              "sound/bgm/b.ogg", "sound/c.farc", "sound/d.farc"]
        let archives = ["auth_3d/a.farc": ["X"], "sound/a.farc": ["B"], "sound/c.farc": ["x"], "sound/d.farc": []]
        let base = facts(paths, archives: archives,
                         sprites: ["spr_a.bin": ["A"], "spr_b.bin": ["D", "B", "E"]])
        var steps = [[Int]]()
        let result = try convertResources(pack, facts: base, out: out, taken: .array([]), costumes: false,
                                          complete: true) {
            _, done, total, _ in steps.append([done, total])
        }
        let expected: [(String, [String])] = [
            ("暂时不支持替换这类文件", ["2d/a/spr_x.farc"]),
            ("归档里没有 spr_a.bin", ["2d/spr_a.farc"]),
            ("缺 2 张图：D、E", ["2d/spr_b.farc"]),
            ("日版没有这些文件", ["a.bin", "Z.bin"]),
            ("缺少成员：X", ["auth_3d/a.farc"]),
            ("由歌曲和衣装合并生成，不能替换", ["dlc2A_pv_db.txt"]),
            ("网格对不上：MESH", ["objset/a.farc"]),
            ("谱面改动不收", ["Script/a.dsc"]),
            ("缺少音效：B", ["sound/a.farc"]),
            ("不是 Ogg Vorbis", ["sound/bgm/B.ogg"]),
            ("归档不完整", ["sound/c.farc"]),
            ("归档是加密的", ["sound/d.farc"]),
            ("原曲音频不收", ["sound/song/x.ogg"]),
        ]
        let skipped = JSON.array(expected.map { ["reason": .string($0.0), "paths": .strings($0.1)] })
        #expect(try result.answer["skipped"].matches(skipped))
        #expect(try result.answer["resources"].items.map { try $0["path"].text } == ["Light_Param/B.txt"])
        #expect(steps.count == 15)
        #expect(steps.last == [15, 15])
    }

    @Test func missingFileWithIncompleteDLC() throws {
        let f = try DeviceFixture()
        let folder = try f.folder("light")
        try f.addFiles(["light_param/c.txt"], to: folder)
        let answer = try convertResources(base: f.root.appendingPathComponent("Base"), folder: folder,
                                          out: f.root.appendingPathComponent("out"), taken: .array([]), costumes: false)
        let skipped = try #require(answer["skipped"].items.first)
        #expect(try skipped["reason"].text == "日版没有这些文件，或者带它们的 DLC 还没装。装了以后重新导入这个包")
    }

    @Test func writesJPSpelling() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([1, 2]).writeFile(root.appendingPathComponent("rom/Light_Param/B.TXT"))
        let base = facts(["light_param/b.txt"])
        let result = try convertResources(pack, facts: base, out: out, taken: .array([]), costumes: false,
                                          complete: true)
        #expect(try inventory(out.path) == ["files/light_param/b.txt"])
        #expect(try result.answer["resources"].items.map { try $0["path"].text } == ["light_param/b.txt"])
        #expect(try read("light_param/b.txt") == Data([1, 2]))
    }

    @Test func reordersAtlas() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try archive("2d/spr_a.farc", [("SPR_A.BIN", atlas)])
        let base = facts(["2d/spr_a.farc"], sprites: ["spr_a.bin": ["A", "B"]])
        _ = try convertResources(pack, facts: base, out: out, taken: .array([]), costumes: false, complete: true)
        let sprites = try DeviceSprites(DeviceArchive(read("2d/spr_a.farc")).member("spr_a.bin"))
        #expect(sprites.names == ["A", "B"])
        #expect(sprites.textures == ["T2", "T1"])
        #expect(try sprites.rows.map { try $0.word(0) } == [1, 0])
        #expect(sprites.images.items.map { $0.mips[0].pixels } == [2, 1].map { Data(repeating: $0, count: 16) })
    }

    @Test func keepsMatchingAtlas() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try archive("2d/spr_a.farc", [("spr_a.bin", atlas)], compressed: false)
        let base = facts(["2d/spr_a.farc"], sprites: ["spr_a.bin": ["B", "C", "A"]])
        _ = try convertResources(pack, facts: base, out: out, taken: .array([]), costumes: false, complete: true)
        #expect(try read("2d/spr_a.farc") == pack.read("2d/spr_a.farc"))
    }

    @Test func renumbersModelTextures() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let object = modelData([("mesh", 7, [[12, 1234567]])], textures: [12, 1234567])
        let textures = textureSet([threeLevelTexture, threeLevelTexture])
        try archive("objset/a.farc", [("a_tex.bin", textures), ("a_obj.bin", object)])
        let taken = JSON.array([.array([.int(90000), .int(90002)])])
        let base = facts(["objset/A.farc"])
        let result = try convertResources(pack, facts: base, out: out, taken: taken, costumes: false, complete: true)
        let model = try DeviceModel(DeviceArchive(read("objset/A.farc")).member("A_OBJ.bin"))
        #expect(model.textures == [12, 90002])
        let part = try #require(result.part)
        #expect(try part["numbers"]["textures"].matches(.array([.int(90002), .int(90003)])))
    }

    @Test func plainArchives() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let members = [("B", Data([2])), ("A", Data([1]))]
        try archive("sound/a.farc", members)
        try archive("sound/b.farc", members, compressed: false)
        try archive("sound/c.farc", members)
        let archives = ["sound/a.farc": ["A", "B"], "sound/b.farc": ["A"], "sound/c.farc": ["C", "D", "E", "F", "G"]]
        let base = facts(["sound/a.farc", "sound/b.farc", "sound/c.farc"], archives: archives)
        let result = try convertResources(pack, facts: base, out: out, taken: .array([]), costumes: false,
                                          complete: true)
        let plain = try DeviceArchive(read("sound/a.farc"))
        #expect(plain.kind == "FArc")
        #expect(plain.names == ["B", "A"])
        #expect(try plain.data(0) == Data([2]))
        #expect(try plain.data(1) == Data([1]))
        #expect(try read("sound/b.farc") == pack.read("sound/b.farc"))
        #expect(try result.answer["skipped"].items.map { try $0["reason"].text } == ["缺少音效：C、D、E、F"])
    }

    @Test func chineseNote() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let base = facts(["light_param/a.txt", "light_param/b.txt"], chinese: ["light_param/a.txt"])
        for (name, notes) in [("a", ["界面里的中文图片会换成包里的图片"]), ("b", [])] {
            let folder = root.appendingPathComponent(name)
            try Data([1]).writeFile(folder.appendingPathComponent("rom/light_param/\(name).txt"))
            let input = try DevicePackFiles(folder, config: [:], roots: [folder])
            let result = try convertResources(input, facts: base, out: folder.appendingPathComponent("out"),
                                              taken: .array([]), costumes: false, complete: true)
            #expect(try result.answer["notes"].strings == notes)
        }
    }

    @Test func costumePackHidesMissing() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([1]).writeFile(root.appendingPathComponent("rom/unknown.bin"))
        try Data([2]).writeFile(root.appendingPathComponent("rom/2d/spr_sel_md001cmn.farc"))
        let base = facts(["2d/spr_sel_md001cmn.farc"])
        let result = try convertResources(pack, facts: base, out: out, taken: .array([]), costumes: true,
                                          complete: true)
        #expect(try result.answer["resources"].items.isEmpty)
        #expect(try result.answer["skipped"].items.isEmpty)
        #expect(result.part == nil)
    }
}
