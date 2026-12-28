import Foundation
@testable import PJDManage
@testable import PJDModKit
import Testing

@MainActor final class ModModelTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let host: Host
    private let intake: Intake
    private var home: DeviceHome { host.home }

    init() throws {
        host = Host(root)
        intake = Intake(host: host)
        try intake.start()
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func resource(_ name: String) throws -> URL {
        let folder = root.appendingPathComponent(name)
        try Data("id = \"\(name)\"\n".utf8).writeFile(folder.appendingPathComponent("config.toml"))
        try Data(name.utf8).writeFile(folder.appendingPathComponent("rom/light_param/a.txt"))
        return folder
    }

    private func model() throws -> ModModel {
        let files = home.base.appendingPathComponent("files")
        let assets: JSON = [
            "modules": .array([]), "customs": .array([]), "roles": [:], "sets": [:], "textures": .array([]),
            "categories": .array([]), "files": .strings(["light_param/a.txt"]), "chinese": .array([]), "archives": [:],
        ]
        try assets.save(files.appendingPathComponent("assets.json").path)
        let sprites = try SpriteDB([SpriteGroup(0, "A", "a.bin", 0)], []).serialized()
        try sprites.writeFile(files.appendingPathComponent("rom/" + spriteSource))
        let mod = home.base.appendingPathComponent("MOD")
        let manifest = try overlay(mod, sprites: sprites)
        try DeviceBase.write(home.base, files: [], occupied: [], ledger: [], mounts: ["romfs"],
                             manifest: manifest, costumes: [:])
        let base = try DeviceBase(home.base)
        let product = try Product(rom: base.inputs.rom,
                                  doc: JSON.read(mod.appendingPathComponent("manifest.json").path),
                                  rules: [:], songs: [])
        let font = try ChineseFont(Data.words([0x33484d46, 0, 0, 16]))
        let catalog = DeviceCatalog(inputs: base.inputs, mod: mod, manifest: manifest, product: product,
                                    romfs: [], font: font, sprites: .jp)
        return ModModel(intake: intake, library: DeviceLibrary(root: home.mods, base: base, catalog: catalog))
    }

    private func drain(_ queue: DispatchQueue) async {
        await withCheckedContinuation { continuation in
            queue.async { DispatchQueue.main.async { continuation.resume() } }
        }
    }

    @Test func mixedPCFolder() async throws {
        let fm = FileManager.default
        let folder = root.appendingPathComponent("mods")
        try fm.createDirectory(at: folder.appendingPathComponent("合集"), withIntermediateDirectories: true)
        try fm.moveItem(at: resource("A"), to: folder.appendingPathComponent("A"))
        try fm.moveItem(at: resource("C"), to: folder.appendingPathComponent("合集/C"))
        _ = try resource("B")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.arguments = ["-qr", "mods/B.zip", "B"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        let picked = try DeviceIntake([folder])
        #expect(picked.mods.map(\.lastPathComponent) == ["A", "B.zip", "C"])
        for pack in picked.mods { try intake.inbox.receive(pack, intake: picked) }
        let mods = try model()
        #expect(mods.pending.map(\.name) == ["A", "B.zip", "C"])
        mods.importAll()
        await drain(host.modQueue)
        #expect(mods.page.resources.map(\.title) == ["A", "B", "C"])
    }

    @Test func changedPCPriority() async throws {
        let fm = FileManager.default
        let folder = home.inbox.appendingPathComponent("mods")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["A", "B"] { try fm.moveItem(at: resource(name), to: folder.appendingPathComponent(name)) }
        let config = home.inbox.appendingPathComponent("config.toml")
        try Data("mods = \"mods\"\npriority = [\"A\"]".utf8).write(to: config)
        let mods = try model()
        var inbox = intake.inbox
        let now = Date()
        _ = try inbox.scan(at: now)
        mods.pending = try inbox.scan(at: now.addingTimeInterval(3)).items
        #expect(mods.pending.map(\.name) == ["A", "B"])
        try Data("mods = \"mods\"\npriority = [\"B\"]".utf8).write(to: config)
        mods.importAll()
        await drain(host.modQueue)
        #expect(mods.page.resources.map(\.title) == ["B", "A"])
        #expect(mods.page.resources.map(\.enabled) == [true, false])
    }

    @Test func shareAndReopen() async throws {
        _ = try resource("alpha")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.arguments = ["-qr", "share.zip", "alpha"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        var notices = 0
        intake.onChange = { notices += 1 }
        intake.share(root.appendingPathComponent("share.zip"))
        await drain(host.receiveQueue)
        #expect(notices == 1)
        let reopened = Intake(host: host)
        try reopened.start()
        #expect(reopened.pending.map(\.name) == ["share.zip"])
    }

    @Test func mixed() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/game")
        let package = root.appendingPathComponent("game.xci")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("plain.pkg"), to: package)
        let game = GameModel(host: host, importer: GameImport(home), received: 0)
        let mods = try model()
        let keys = root.appendingPathComponent("test.keys")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("keys.txt"), to: keys)
        mods.take([try resource("alpha"), package, keys], game: game)
        await drain(host.receiveQueue)
        await drain(host.gameQueue)
        #expect(mods.showingGame && !mods.receiving)
        #expect(game.selected && game.scan.keys == .fine)
        #expect(intake.pending.map(\.name) == ["alpha"])
    }

    @Test func failureThenFolder() async throws {
        let bad = root.appendingPathComponent("bad.zip")
        try Data([1]).write(to: bad)
        try intake.inbox.receive(bad)
        try intake.inbox.receive(resource("alpha"))
        let mods = try model()
        mods.importAll()
        await drain(host.modQueue)
        #expect(mods.pending.isEmpty)
        #expect(mods.results.first?.title.hasPrefix("bad.zip：") == true)
        #expect(mods.results.last?.title == "alpha：导入 1 个文件")
        #expect(mods.page.resources.map(\.id) == ["mods-alpha-8ed3f6ad"])
    }

    @Test func orderAndApply() async throws {
        try intake.inbox.receive(resource("alpha"))
        try intake.inbox.receive(resource("beta"))
        let mods = try model()
        mods.importAll()
        await drain(host.modQueue)
        let beta = try #require(mods.page.resources.first)
        mods.toggle(beta, enabled: false)
        mods.move(IndexSet(integer: 0), to: 2)
        let saved = try JSON.read(home.mods.appendingPathComponent("mods.json").path)
        #expect(try saved["disabled"].strings == ["mods-beta-f44e64e7"])
        #expect(try saved["order"].strings == ["mods-alpha-8ed3f6ad", "mods-beta-f44e64e7"])
        #expect(mods.page.canApply)
        host.modQueue.suspend()
        mods.apply()
        mods.cancel()
        host.modQueue.resume()
        await drain(host.modQueue)
        #expect(mods.applyError == "已取消")
        #expect(mods.page.canApply)
        mods.apply()
        await drain(host.modQueue)
        #expect(mods.applied && !mods.page.canApply)
        #expect(mods.applyProgress?.line == "最后写文件、核对")
    }

    @Test func mounted() throws {
        let layers = home.mods.appendingPathComponent("Layers")
        for name in ["1", "2"] {
            try FileManager.default.createDirectory(at: layers.appendingPathComponent(name),
                                                    withIntermediateDirectories: false)
        }
        host.mounted = ["2"]
        try intake.start()
        #expect(try FileManager.default.contentsOfDirectory(atPath: layers.path) == ["2"])
    }
}

extension ModModelTests {
    @Test func modListOrder() async throws {
        try intake.inbox.receive(resource("alpha"))
        try intake.inbox.receive(resource("beta"))
        try intake.inbox.receive(resource("gamma"))
        let mods = try model()
        mods.importAll()
        await drain(host.modQueue)
        var list = ModList()
        list.kind = .resources
        let a = "mods-alpha-8ed3f6ad", b = "mods-beta-f44e64e7", g = "mods-gamma-be9d587d"
        try mods.setEnabled([b], enabled: false)
        mods.page = try mods.management()
        list.status = .enabled
        func drag(_ ids: Set<String>, to target: Int) throws -> [String] {
            let visible = list.rows(mods.page.packs, search: "")
            if let move = list.move(ids, to: target, visible: visible, resources: mods.page.resources) {
                mods.move(move.offsets, to: move.destination)
            }
            return try JSON.read(home.mods.appendingPathComponent("mods.json").path)["order"].strings
        }
        #expect(try drag([a], to: 0) == [a, g, b])
        #expect(try drag([a], to: 2) == [g, a, b])
        list.status = .all
        #expect(try drag([g, a], to: 3) == [b, g, a])
        #expect(try drag(["unknown"], to: 0) == [b, g, a])
        var notes = Notes()
        notes["mods-alpha-8ed3f6ad"] = "备注"
        try notes.save(home: home)
        #expect(try Notes(home: home)["mods-alpha-8ed3f6ad"] == "备注")
        try mods.delete(["mods-alpha-8ed3f6ad"], notes: &notes)
        #expect(try Notes(home: home)["mods-alpha-8ed3f6ad"] == "")
    }
}
