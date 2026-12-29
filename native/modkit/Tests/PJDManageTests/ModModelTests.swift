import Foundation
import SwiftUI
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

    @Test func secondBatch() async throws {
        let mods = try model()
        for name in ["A", "B"] {
            try intake.inbox.receive(resource(name))
            mods.pending = intake.pending
            mods.importAll()
            #expect(mods.source.isEmpty && mods.step == nil)
            await drain(host.modQueue)
            #expect(mods.source == DeviceText.source(name, index: 1, count: 1) && mods.step != nil)
        }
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

    @Test func queuedDrops() async throws {
        let mods = try model(), game = GameModel(host: host, importer: GameImport(home), received: 0)
        let hold = DispatchSemaphore(value: 0)
        mods.take([try resource("alpha")], game: game)
        host.receiveQueue.async { hold.wait() }
        mods.take([try resource("beta")], game: game)
        while intake.pending.isEmpty { await Task.yield() }
        while mods.receiving { await Task.yield() }
        #expect(intake.waiting == 1)
        hold.signal()
        await drain(host.receiveQueue)
        #expect(intake.waiting == 0)
        #expect(intake.pending.map(\.name) == ["alpha", "beta"])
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
                var order = mods.page.resources.map(\.id)
                order.move(fromOffsets: move.offsets, toOffset: move.destination)
                try mods.setOrder(order)
                mods.page = try mods.management()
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

extension ModModelTests {
    @Test(arguments: [false, true]) func editHistory(existing: Bool) async throws {
        for name in ["alpha", "beta", "gamma"] { try intake.inbox.receive(resource(name)) }
        let mods = try model()
        mods.importAll()
        await drain(host.modQueue)
        let manager = UndoManager()
        manager.groupsByEvent = false
        let edits = Edits { try! $0.write() }
        edits.manager = manager
        var notes = Notes()
        if existing { try notes.save(home: home) }
        func files() throws -> [Data?] {
            let mods = home.mods.appendingPathComponent("mods.json")
            let file = home.mods.deletingLastPathComponent().appendingPathComponent("manager.json")
            return try [Data(contentsOf: mods), FileManager.default.fileExists(atPath: file.path)
                        ? Data(contentsOf: file) : nil]
        }
        func step(_ title: String, note: Bool = false, change: () throws -> Void) throws {
            let old = try Edits.Snapshot(home: home, note: note)
            try change()
            manager.beginUndoGrouping()
            try edits.record(title, before: old, after: Edits.Snapshot(home: home, note: note))
            manager.endUndoGrouping()
        }
        let before = try files()
        try step("停用 3 个 MOD") { try mods.setEnabled(mods.page.resources.map(\.id), enabled: false) }
        try step("调整次序") {
            var order = mods.page.resources.map(\.id)
            order.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
            try mods.setOrder(order)
        }
        try step("修改“alpha”的备注", note: true) {
            notes["mods-alpha-8ed3f6ad"] = "备注"
            try notes.save(home: home)
        }
        let after = try files()
        for _ in 0..<3 { manager.undo() }
        #expect(try files() == before)
        for _ in 0..<3 { manager.redo() }
        #expect(try files() == after)
    }

    @Test func mixedDrop() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/game")
        let package = root.appendingPathComponent("game.xci")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("plain.pkg"), to: package)
        let keys = root.appendingPathComponent("test.keys")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("keys.txt"), to: keys)
        let first = root.appendingPathComponent("first.zip"), second = root.appendingPathComponent("second.zip")
        for file in [first, second] { try Data([80]).write(to: file) }
        let game = GameModel(host: host, importer: GameImport(home), received: 0)
        intake.take([package, keys, first, second, try resource("folder")], game: game) { show, failures in
            #expect(show && failures.isEmpty)
        }
        await drain(host.receiveQueue)
        await drain(host.gameQueue)
        #expect(game.selected && game.scan.keys == .fine)
        #expect(intake.pending.map(\.name).sorted() == ["first.zip", "folder", "second.zip"])
    }
}

extension ModModelTests {
    @Test func profilePackages() async throws {
        for name in ["alpha", "beta"] { try intake.inbox.receive(resource(name)) }
        let mods = try model()
        mods.importAll()
        await drain(host.modQueue)
        let a = "mods-alpha-8ed3f6ad", b = "mods-beta-f44e64e7"
        try mods.setEnabled([a], enabled: false)
        try mods.changeProfile(.create("乙"))
        try mods.setOrder([a, b])
        try mods.setEnabled([b], enabled: false)
        try mods.changeProfile(.select("默认"))
        try intake.inbox.receive(resource("gamma"))
        let pc = root.appendingPathComponent("pc"), fm = FileManager.default
        for name in ["A", "B"] {
            let item = try resource(name)
            if name == "B" {
                try Data("id = \"B\"\nenabled = false\n".utf8).write(to: item.appendingPathComponent("config.toml"))
            }
            try fm.createDirectory(at: pc.appendingPathComponent("mods"), withIntermediateDirectories: true)
            try fm.moveItem(at: item, to: pc.appendingPathComponent("mods/" + name))
        }
        try Data("mods = \"mods\"".utf8).write(to: pc.appendingPathComponent("config.toml"))
        try intake.inbox.receive(pc)
        mods.pending = intake.pending
        mods.importAll()
        await drain(host.modQueue)
        #expect(mods.page.resources.filter { !$0.enabled }.map(\.title) == ["alpha", "B"])
        try mods.changeProfile(.select("乙"))
        let other = try mods.management().resources
        #expect(other.map(\.title) == ["gamma", "alpha", "beta", "A", "B"])
        #expect(other.filter { !$0.enabled }.map(\.title) == ["beta"])
        try intake.inbox.receive(resource("alpha"))
        mods.pending = intake.pending
        mods.importAll()
        await drain(host.modQueue)
        try mods.changeProfile(.select("默认"))
        #expect(try mods.management().resources.filter { !$0.enabled }.map(\.title) == ["alpha", "B"])
        var notes = Notes()
        try mods.delete([b], notes: &notes)
        let saved = try JSON.read(home.mods.deletingLastPathComponent().appendingPathComponent("manager.json").path)
        for row in try saved["profiles"].items {
            #expect(try !row["order"].strings.contains(b))
            #expect(try !row["disabled"].strings.contains(b))
        }
    }

    @Test func profileUndo() async throws {
        try intake.inbox.receive(resource("alpha"))
        let mods = try model()
        mods.importAll()
        await drain(host.modQueue)
        try mods.setEnabled(["mods-alpha-8ed3f6ad"], enabled: false)
        let manager = UndoManager()
        manager.groupsByEvent = false
        let edits = Edits { try! $0.write() }
        edits.manager = manager
        var notes = Notes()
        try notes.save(home: home)
        func files() throws -> [Data] {
            try [Data(contentsOf: home.mods.appendingPathComponent("mods.json")),
                 Data(contentsOf: home.mods.deletingLastPathComponent().appendingPathComponent("manager.json"))]
        }
        func record(_ before: Edits.Snapshot, _ after: Edits.Snapshot) {
            manager.beginUndoGrouping()
            edits.record("配置", before: before, after: after)
            manager.endUndoGrouping()
        }
        func step(_ change: Profiles.Change) throws {
            let old = try Edits.Snapshot(home: home, profile: true)
            try mods.changeProfile(change)
            try record(old, Edits.Snapshot(home: home, profile: true))
        }
        let first = try files()
        try step(.create("乙"))
        try step(.copy("丙"))
        try step(.rename("丁"))
        try step(.select("乙"))
        try step(.delete)
        let last = try files()
        for _ in 0..<5 { manager.undo() }
        #expect(try files() == first)
        for _ in 0..<5 { manager.redo() }
        #expect(try files() == last)
        let start = try Edits.Snapshot(home: home, note: true)
        notes["alpha"] = "新备注"
        try notes.save(home: home)
        try step(.select("丁"))
        try record(start, Edits.Snapshot(home: home, note: true))
        manager.undo()
        #expect(try Notes(home: home)["alpha"] == "")
        #expect(try Profiles(home: home).name == "丁")
        #expect(try mods.management().resources.first?.enabled == true)
        manager.undo()
        #expect(try files() == last)
    }
}
