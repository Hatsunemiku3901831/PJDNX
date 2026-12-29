import Foundation
@testable import PJDManage
@testable import PJDModKit
import Testing

final class SessionTests {
    let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let session: Session

    init() throws { session = try #require(try Session(place: place)) }
    deinit { try? FileManager.default.removeItem(at: place) }

    @Test func singleManager() throws {
        #expect(try Session(place: place) == nil)
        #expect(!FileManager.default.fileExists(atPath: session.data.path))
    }

    @Test func gameNotifications() throws {
        let peer = try #require(try SessionLock(place.appendingPathComponent("library.lock")))
        defer { withExtendedLifetime(peer) {} }
        let file = place.appendingPathComponent("events.ndjson")
        session.gameChanged(false)
        #expect(try !session.interrupted())
        let start = "{\"ev\":\"start\"}\n"
        try Data(start.utf8).write(to: file)
        session.gameChanged(true)
        #expect(!session.canRemoveDLC)
        #expect(try !session.interrupted())
        session.gameChanged(false)
        #expect(session.canRemoveDLC)
        #expect(try session.interrupted())
        try Data((start + "{\"ev\":\"end\",\"outcome\":\"quit\"}\n").utf8).write(to: file)
        #expect(try !session.interrupted())
    }

    @Test func unavailable() throws {
        let folder = place.appendingPathComponent("移动盘")
        try (folder.path + "\n").write(to: place.appendingPathComponent("location"), atomically: true, encoding: .utf8)
        let host = Host(folder)
        #expect(try session.start(host: host) == nil)
        #expect(session.data.path == folder.path)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func openingState() throws {
        let host = StartupHost(session: session)
        let empty = try #require(try session.start(host: host))
        #expect(empty.boot == .empty && empty.mods == nil)
        try Data([0]).writeFile(host.home.content.appendingPathComponent("romfs.img"))
        let broken = try #require(try session.start(host: host))
        #expect(broken.boot == .broken && broken.mods == nil)
    }

    @Test(arguments: [false, true])
    func openingAndActions(playing: Bool) throws {
        let host = StartupHost(session: session), fm = FileManager.default
        let library = place.appendingPathComponent("library.lock")
        let save = session.data.appendingPathComponent("Documents/save.lock")
        let layers = host.home.mods.appendingPathComponent("Layers")
        let tmp = host.home.mods.appendingPathComponent("tmp/stale")
        for directory in [save.deletingLastPathComponent(), tmp, layers.appendingPathComponent("3"),
                          layers.appendingPathComponent("4")] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try #"{"package":"v589824","data":"\#(session.data.path)","mounted":["3"]}"#
            .write(to: place.appendingPathComponent("running.json"), atomically: true, encoding: .utf8)
        let game = try playing ? SessionLock(save) : nil
        defer { withExtendedLifetime(game) {} }
        #expect(try session.start(host: host) != nil)
        #expect(!fm.fileExists(atPath: tmp.path))
        #expect(!fm.fileExists(atPath: layers.appendingPathComponent("4").path))
        #expect(fm.fileExists(atPath: layers.appendingPathComponent("3").path) == playing)
        #expect(try SessionLock(library) != nil)
        #expect(session.canRemoveDLC == !playing)
        #expect(session.mounted == (playing ? ["3"] : []))
        var changed = false
        let allowed = try session.changeData { () throws -> Void in
            #expect(try SessionLock(library) == nil)
            #expect(try SessionLock(save) != nil)
            changed = true
        }
        #expect(allowed == !playing && changed == !playing)
    }

    @MainActor @Test func removeDLC() async throws {
        let host = StartupHost(session: session)
        _ = try session.start(host: host)
        let game = try gameModel(host)
        let source = place.appendingPathComponent("game.xci")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("plain.pkg"), to: source)
        game.take(try DeviceIntake([source]), scoped: [])
        await host.drain()
        game.run()
        while game.busy { await host.drain() }
        let image = home.aoc.appendingPathComponent("1.img")
        let save = session.data.appendingPathComponent("Documents/save.lock")
        try #"{"package":"v589824","data":"\#(session.data.path)","mounted":[]}"#
            .write(to: place.appendingPathComponent("running.json"), atomically: true, encoding: .utf8)
        var player = try SessionLock(save)
        #expect(player != nil)
        game.remove("1")
        await host.drain()
        #expect(!game.deleted && !game.busy)
        #expect(FileManager.default.fileExists(atPath: image.path))
        player = nil
        var writer = try SessionLock(place.appendingPathComponent("library.lock"))
        #expect(writer != nil)
        game.remove("1")
        try await Task.sleep(for: .milliseconds(250))
        #expect(game.busy && !game.deleted)
        #expect(FileManager.default.fileExists(atPath: image.path))
        writer = nil
        while game.busy { await host.drain() }
        #expect(game.deleted && !FileManager.default.fileExists(atPath: image.path))
    }

    @MainActor @Test func tasks() async throws {
        let host = StartupHost(session: session)
        let opened = try #require(try session.start(host: host))
        let game = try gameModel(host)
        let source = place.appendingPathComponent("game.xci")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("plain.pkg"), to: source)
        game.take(try DeviceIntake([source]), scoped: [])
        await host.drain()
        let library = place.appendingPathComponent("library.lock")
        var peer = try SessionLock(library)
        #expect(peer != nil)
        game.run()
        await host.drain()
        try await Task.sleep(for: .milliseconds(250))
        #expect(game.installed.count == 5)
        #expect(game.phase == GameText.finishing)
        peer = nil
        await host.drain()
        await host.drain()
        #expect(game.prepareError != nil && !game.busy)
        peer = try SessionLock(library)
        #expect(peer != nil)
        game.verify()
        await host.drain()
        await host.drain()
        #expect(game.message == "5 份都是好的。")
        let resource = place.appendingPathComponent("alpha")
        try Data("id = \"alpha\"\n".utf8).writeFile(resource.appendingPathComponent("config.toml"))
        try Data([1]).writeFile(resource.appendingPathComponent("rom/light_param/a.txt"))
        try opened.intake.inbox.receive(resource)
        let mods = try model(opened.intake)
        mods.importAll()
        await host.drain()
        #expect(mods.page.resources.map(\.id) == ["mods-alpha-8ed3f6ad"])
        mods.apply()
        try await Task.sleep(for: .milliseconds(250))
        #expect(mods.applying && !mods.applied)
        peer = nil
        await host.drain()
        #expect(mods.applied && !mods.applying)
        #expect(try SessionLock(library) != nil)
    }

    private var home: DeviceHome { DeviceHome(session.data) }
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/game")

    private func gameModel(_ host: StartupHost) throws -> GameModel {
        let rows = try JSON.read(fixtures.appendingPathComponent("expected.json").path)["records"].items
        let records = try rows.map { row in
            try GameRecord(name: row["name"].text, title: row["title"].text, bytes: row["bytes"].integer,
                           label: "", songs: [], version: row["version"].integer,
                           sha256: row["sha256"].text, index: row["index"].text)
        }
        return GameModel(host: host, importer: GameImport(home, records, others: []), received: 0)
    }

    private func model(_ intake: Intake) throws -> ModModel {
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

}

private struct StartupHost: ManageHost {
    let session: Session
    var home: DeviceHome { DeviceHome(session.data) }
    var mounted: [String] { session.mounted }
    var profiles: Profiles? { session.profiles }
    var canRemoveDLC: Bool { session.canRemoveDLC }
    let app = "测试", version = "1.0.9"
    let modQueue = DispatchQueue(label: "test.library")
    var gameQueue: DispatchQueue { modQueue }
    let receiveQueue = DispatchQueue(label: "test.receive")
    func changeData(_ work: () throws -> Void) throws -> Bool { try session.changeData(work) }
    func pick(folder: Bool, game: GameModel) {}
    func task(title: String, background: Bool) -> ManageTask {
        session.task(Job(), background: background, queue: modQueue) { Issue.record($0) }
    }
    func logMemory(_ event: String) {
        if event == "modapply" {
            #expect((try? SessionLock(session.place.appendingPathComponent("library.lock"))) == nil)
        }
    }
    func quit() {}
    func drain() async {
        await withCheckedContinuation { continuation in
            modQueue.async { DispatchQueue.main.async { continuation.resume() } }
        }
    }
}

extension SessionTests {
    @MainActor @Test func busyDrop() async throws {
        let host = StartupHost(session: session)
        let intake = try #require(try session.start(host: host)).intake
        let game = try gameModel(host)
        let source = place.appendingPathComponent("game.xci"), keys = place.appendingPathComponent("test.keys")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("plain.pkg"), to: source)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("keys.txt"), to: keys)
        let zip = place.appendingPathComponent("first.zip")
        try Data([80]).write(to: zip)
        let done = DispatchSemaphore(value: 0)
        host.modQueue.async { done.wait() }
        await withCheckedContinuation { continuation in
            intake.take([source, keys, zip], game: game) { show, failures in
                #expect(show && failures.isEmpty)
                continuation.resume()
            }
        }
        #expect(intake.pending.map(\.name) == ["first.zip"])
        #expect(game.scanning && game.scan.rows.allSatisfy { $0.state != .found })
        #expect(!FileManager.default.fileExists(atPath: home.keys.path))
        done.signal()
        await host.drain()
        #expect(game.scan.rows.contains { $0.state == .found } && game.scan.keys == .fine)
        #expect(FileManager.default.fileExists(atPath: home.keys.path))
    }
}

extension SessionTests {
    @MainActor @Test func mountedProfiles() async throws {
        let host = StartupHost(session: session), fm = FileManager.default
        let intake = try #require(try session.start(host: host)).intake
        for name in ["alpha", "beta"] {
            let folder = place.appendingPathComponent(name)
            try Data("id = \"\(name)\"\n".utf8).writeFile(folder.appendingPathComponent("config.toml"))
            try Data(name.utf8).writeFile(folder.appendingPathComponent("rom/light_param/a.txt"))
            try intake.inbox.receive(folder)
        }
        let mods = try model(intake)
        mods.importAll()
        await host.drain()
        let layers = home.mods.appendingPathComponent("Layers")
        func apply(_ expected: [String]) async throws {
            mods.apply()
            await host.drain()
            #expect(mods.applyError == nil)
            let file = home.mods.deletingLastPathComponent().appendingPathComponent("manager.json")
            let doc = try JSON.read(file.path)
            let active = try doc["profile"].text
            let row = try #require(try doc["profiles"].items.first { try $0["name"].text == active })
            #expect(try row["applied"].matches(JSON.read(home.mods.appendingPathComponent("current").path)))
            #expect(try fm.contentsOfDirectory(atPath: layers.path).sorted() == expected)
        }
        try await apply(["1"])
        try #"{"package":"v589824","data":"\#(session.data.path)","mounted":["1"]}"#
            .write(to: place.appendingPathComponent("running.json"), atomically: true, encoding: .utf8)
        var game = try SessionLock(session.data.appendingPathComponent("Documents/save.lock"))
        try #require(game != nil)
        try mods.changeProfile(.copy("乙"))
        try mods.setEnabled(["mods-beta-f44e64e7"], enabled: false)
        try await apply(["1", "2"])
        try mods.changeProfile(.copy("丙"))
        try mods.setEnabled(["mods-beta-f44e64e7"], enabled: true)
        try mods.setEnabled(["mods-alpha-8ed3f6ad"], enabled: false)
        try await apply(["1", "2", "3"])
        try mods.changeProfile(.delete)
        try mods.changeProfile(.delete)
        try await apply(["1", "2"])
        game = nil
        try await apply(["2"])
    }
}
