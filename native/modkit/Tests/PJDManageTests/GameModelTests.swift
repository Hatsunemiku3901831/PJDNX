import Foundation
import PJDManage
@testable import PJDModKit
import Testing

final class Job: ManageTask {
    let flag = Progress(totalUnitCount: 0)
    var success: Bool?
    func update(_ subtitle: String, _ amount: (done: Int, total: Int)?) {}
    func finish(success: Bool) { self.success = success }
}

final class Host: ManageHost {
    let home: DeviceHome
    let app = "测试", version = "1.0.9"
    let modQueue = DispatchQueue(label: "test.mod")
    let receiveQueue = DispatchQueue(label: "test.receive")
    let gameQueue = DispatchQueue(label: "test.game")
    var mounted = [String]()
    var profiles: Profiles? { nil }
    let canRemoveDLC = true
    var jobs = [Job]()
    var stopAfterFirst = false

    init(_ root: URL) { home = DeviceHome(root) }
    func changeData(_ work: () throws -> Void) throws -> Bool {
        try work()
        return true
    }

    func pick(folder: Bool, game: GameModel) {}
    func task(title: String, background: Bool) -> ManageTask {
        let job = Job()
        jobs.append(job)
        return job
    }
    func logMemory(_ event: String) {
        if stopAfterFirst && event == "gameimport romfs" { jobs.last!.flag.cancel() }
    }
    func quit() {}
}

@MainActor @Suite(.serialized) final class GameModelTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/game")
    private let host: Host
    private let source: URL
    private var home: DeviceHome { host.home }

    init() throws {
        host = Host(root)
        source = root.appendingPathComponent("game.xci")
        try DeviceInbox(host.home).start()
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    private func model(_ other: Host? = nil, bad: String = "") throws -> GameModel {
        let host = other ?? host
        let rows = try JSON.read(fixtures.appendingPathComponent("expected.json").path)["records"].items
        let records = try rows.map { row in
            let name = try row["name"].text
            let songs = ["1", "26"].contains(name) ? ["晴空"] : []
            return try GameRecord(name: name, title: row["title"].text,
                                  bytes: row["bytes"].integer,
                                  label: "包 \(name)", songs: songs, version: row["version"].integer,
                                  sha256: name == bad ? "wrong" : row["sha256"].text, index: row["index"].text)
        }
        return GameModel(host: host, importer: GameImport(host.home, records, others: []), received: 0)
    }

    private func settle(_ game: GameModel) async {
        while game.busy { try! await Task.sleep(for: .milliseconds(1)) }
    }

    private func damage() throws {
        let image = home.content.appendingPathComponent("romfs.img")
        var data = try Data(contentsOf: image)
        data[32] ^= 1
        try data.write(to: image)
    }

    private func select(_ game: GameModel, _ package: String = "plain.pkg") async throws {
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent(package), to: source)
        game.take(try DeviceIntake([source]), scoped: [])
        await settle(game)
    }

    @Test func empty() async throws {
        let game = try model()
        game.enter(.empty)
        await settle(game)
        #expect(!game.selected && !game.canStart(available: game.available))
        #expect(game.missing.map(\.name) == ["1", "23", "24", "26"])
    }

    @Test func plain() async throws {
        let game = try model()
        try await select(game)
        #expect(game.foundBase?.bytes == 31_402)
        #expect(game.foundSongs.map(\.name) == ["1", "26"])
        #expect(game.unlocks == 2)
        #expect(game.checked == ["romfs", "1", "23", "24", "26"])
        #expect(!game.canConsume)
    }

    @Test func keys() async throws {
        let game = try model()
        try await select(game, "standard.pkg")
        #expect(game.scan.keys == .none)
        let key = root.appendingPathComponent("test.keys")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("keys.txt"), to: key)
        game.take(try DeviceIntake([key]), scoped: [])
        await settle(game)
        #expect(game.scan.keys == .fine)
        #expect(game.checked.count == 5)
        #expect(game.keys > 0)
    }

    @Test func refused() async throws {
        let game = try model()
        try await select(game, "expected.json")
        #expect(game.scan.refused.map(\.source) == ["game.xci"])
        #expect(!game.canStart(available: game.available))
    }

    @Test func keepChoice() async throws {
        let game = try model()
        try await select(game)
        #expect(game.write == 36_124)
        game.toggle("1")
        game.look()
        await settle(game)
        #expect(game.checked == ["romfs", "23", "24", "26"])
        #expect(game.need == 32_534)
        game.toggle("1")
        #expect(game.checked.count == 5)
    }

    @Test func discard() async throws {
        let game = try model()
        try await select(game)
        game.discard()
        #expect(!game.selected && game.checked.isEmpty)
        #expect(game.foundBase == nil)
    }

    @Test func inbox() async throws {
        let game = try model()
        let file = home.inbox.appendingPathComponent("game.xci")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("plain.pkg"), to: file)
        game.look()
        await settle(game)
        #expect(game.canConsume)
        game.consume = true
        #expect(game.need == 31_402)
        game.clean(keys: false)
        await settle(game)
        #expect(!game.selected && !game.consume)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func noSpace() async throws {
        let game = try model()
        try await select(game)
        #expect(game.checked.count == 5)
        #expect(!game.canStart(available: 2_147_483_648))
        #expect(game.canStart(available: 2_147_519_772))
    }

    @Test func stop() async throws {
        let game = try model()
        try await select(game)
        host.stopAfterFirst = true
        game.run()
        await settle(game)
        #expect(game.message == "停下了。导好的都在，再点“开始导入”接着导。")
        #expect(game.installed.map(\.name) == ["romfs"])
        #expect(host.jobs.map(\.success) == [false])
    }

    @Test func oneFailure() async throws {
        let game = try model(bad: "1")
        try await select(game)
        game.run()
        await settle(game)
        #expect(game.failed.map(\.name) == ["1"])
        #expect(game.installed.map(\.name) == ["romfs", "23", "24", "26"])
    }

    @Test func finish() async throws {
        let game = try model()
        try await select(game)
        game.run()
        await settle(game)
        #expect(game.content == "本体 1.0.9，DLC 4 份")
        // The synthetic images do not contain the commercial game's base tables.
        #expect(game.prepareError != nil)
        #expect(host.jobs.map(\.success) == [true, false])
        #expect(game.phase == nil)
    }

    @Test(arguments: [true, false]) func remove(verify: Bool) async throws {
        let game = try model()
        try await select(game)
        game.run()
        await settle(game)
        game.remove("1")
        await settle(game)
        #expect(game.deleted)
        #expect(game.installedDLC.map(\.name) == ["23", "24", "26"])
        if verify { game.verify() } else { game.run() }
        await settle(game)
        #expect(!game.deleted)
        #expect(game.installedDLC.count == (verify ? 3 : 4))
    }

    @Test func repair() async throws {
        let first = try model()
        try await select(first)
        first.run()
        await settle(first)
        try damage()
        first.verify()
        await settle(first)
        let game = try model()
        #expect(game.bad(try #require(game.installedBase)))
        game.take(try DeviceIntake([source]), scoped: [])
        await settle(game)
        #expect(game.checked == ["romfs"])
        game.run()
        await settle(game)
        #expect(!game.bad(try #require(game.installedBase)))
        game.verify()
        await settle(game)
        #expect(game.message == "5 份都是好的。")
    }

    // Moving to another data directory builds a new model, and so does coming back.
    @Test func damageStaysWithData() async throws {
        let other = Host(root.appendingPathComponent("other"))
        try DeviceInbox(other.home).start()
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("plain.pkg"), to: source)
        for host in [host, other] {
            let game = try model(host)
            game.take(try DeviceIntake([source]), scoped: [])
            await settle(game)
            game.run()
            await settle(game)
        }
        try damage()
        let first = try model()
        first.verify()
        await settle(first)
        let second = try model(other)
        #expect(!second.bad(try #require(second.installedBase)))
        second.take(try DeviceIntake([source]), scoped: [])
        await settle(second)
        #expect(second.checked.isEmpty)
        second.verify()
        await settle(second)
        #expect(second.message == "5 份都是好的。")
        let back = try model()
        #expect(back.bad(try #require(back.installedBase)))
    }
}
