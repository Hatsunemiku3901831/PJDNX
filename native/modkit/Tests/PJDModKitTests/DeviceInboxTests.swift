import Foundation
import Testing
@testable import PJDModKit

final class DeviceInboxTests {
    private let fm = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let inbox: URL, tmp: URL, folder: URL
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private var store: DeviceInbox

    init() throws {
        let home = DeviceHome(root)
        inbox = home.mods.appendingPathComponent("Inbox")
        tmp = home.mods.appendingPathComponent("tmp")
        folder = root.appendingPathComponent("Documents/导入")
        store = DeviceInbox(home)
        try store.start()
    }

    deinit { try? fm.removeItem(at: root) }

    @Test func backupAfterUpgrade() throws {
        let home = DeviceHome(root)
        try fm.createDirectory(at: home.base, withIntermediateDirectories: true)
        try keepOutOfBackups(home.mods)
        let records = ["mods.json", "ledger.json"].map { home.mods.appendingPathComponent($0) }
        for file in records { try Data().write(to: file) }
        try store.start()
        let folders = ["Packs", "ready", "Layers", "Inbox", "tmp"].map { home.mods.appendingPathComponent($0) }
        for url in folders + [home.base] {
            #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        }
        for url in records + [home.mods] {
            #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == false)
        }
    }

    @Test func finderFiles() throws {
        let source = root.appendingPathComponent("song.zip")
        try Data([1]).write(to: source)
        try Data().write(to: inbox.appendingPathComponent(".DS_Store"))
        try store.receive(source)
        let batch = try #require(store.list().first).url.deletingLastPathComponent()
        try Data().write(to: batch.appendingPathComponent(".DS_Store"))
        let hidden = root.appendingPathComponent(".song.zip")
        try Data([2]).write(to: hidden)
        try store.receive(hidden)
        #expect(try store.list().map(\.name) == ["song.zip"])
    }

    @Test func receiveFile() throws {
        let source = root.appendingPathComponent("pack.zip")
        #expect(throws: (any Error).self) { try store.receive(source) }
        #expect(try fm.contentsOfDirectory(atPath: inbox.path).isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: tmp.path).isEmpty)

        let bytes = Data([1, 2, 3])
        try bytes.write(to: source)
        try store.receive(source)
        let uuid = try #require(fm.contentsOfDirectory(atPath: inbox.path).first)
        #expect(UUID(uuidString: uuid) != nil)
        #expect(try Data(contentsOf: inbox.appendingPathComponent("\(uuid)/pack.zip")) == bytes)
        #expect(try fm.contentsOfDirectory(atPath: tmp.path).isEmpty)
    }

    @Test func listAndFinishInbox() throws {
        let newer = inbox.appendingPathComponent("00000000-0000-4000-8000-000000000001")
        let older = inbox.appendingPathComponent("00000000-0000-4000-8000-000000000002")
        try Data([1]).writeFile(newer.appendingPathComponent("a.zip"))
        try Data([2]).writeFile(older.appendingPathComponent("z.zip"))
        try fm.setAttributes([.creationDate: start], ofItemAtPath: older.path)
        let items = try store.list()
        try #require(items.map(\.name) == ["z.zip", "a.zip"])
        try store.finish(items[0], failure: nil)
        #expect(!fm.fileExists(atPath: older.path))
    }

    @Test func listReceivedFolder() throws {
        let pack = root.appendingPathComponent("pack")
        try Data([1, 2]).writeFile(pack.appendingPathComponent("config.toml"))
        try Data([3, 4, 5]).writeFile(pack.appendingPathComponent("rom/a.bin"))
        try store.receive(pack)
        #expect(try store.list().map(\.bytes) == [5])
    }

    @Test func folderWithLink() throws {
        let pack = root.appendingPathComponent("pack"), link = pack.appendingPathComponent("rom/readme")
        try Data([1]).writeFile(pack.appendingPathComponent("config.toml"))
        try Data([2]).writeFile(pack.appendingPathComponent("rom/a.bin"))
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "a.bin")
        let error = #expect(throws: ModKitError.self) { try store.receive(pack) }
        #expect(error?.message == DeviceText.linked)
        #expect(try store.list().isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: tmp.path).isEmpty)
        try fm.removeItem(at: link)
        try store.receive(pack)
        #expect(try store.list().map(\.name) == ["pack"])
    }

    @Test func scanCandidates() throws {
        for path in ["a.ZIP", "b.7z", "c.rar", "dir/config.toml", "other/file.txt", "game.xci", "prod.keys",
                     "skip.txt", ".hidden.zip",
                     "已导入/old.zip", "未通过/bad.zip"] {
            try Data([1]).writeFile(folder.appendingPathComponent(path))
        }
        _ = try store.scan(at: start)
        let names = try store.scan(at: start.addingTimeInterval(3)).items.map(\.name)
        #expect(names.sorted() == ["a.ZIP", "b.7z", "c.rar", "dir"])
    }

    @Test func waitForStableSize() throws {
        let changing = folder.appendingPathComponent("changing.zip")
        try Data([1]).write(to: folder.appendingPathComponent("stable.zip"))
        try Data([1]).write(to: changing)
        try fm.setAttributes([.modificationDate: start], ofItemAtPath: changing.path)
        _ = try store.scan(at: start)
        try Data([1, 2]).write(to: changing)
        try fm.setAttributes([.modificationDate: start], ofItemAtPath: changing.path)
        let early = try store.scan(at: start.addingTimeInterval(2))
        #expect(early.items.isEmpty)
        let ready = try store.scan(at: start.addingTimeInterval(3))
        #expect(ready.items.map(\.name) == ["stable.zip"])
        let both = try store.scan(at: start.addingTimeInterval(5))
        #expect(both.items.map(\.name).sorted() == ["changing.zip", "stable.zip"])
    }

    @Test func finishFolderItems() throws {
        for path in ["new.zip", "same.zip", "已导入/same.zip", "bad.rar"] {
            try Data([1]).write(to: folder.appendingPathComponent(path))
        }
        _ = try store.scan(at: start)
        let items = try store.scan(at: start.addingTimeInterval(3)).items
        for item in items {
            try store.finish(item, failure: item.name == "bad.rar" ? "文件损坏" : nil)
        }
        #expect(try inventory(folder.path) == ["已导入/new.zip", "已导入/same (2).zip", "已导入/same.zip",
                                               "未通过/bad.rar", "未通过/bad.rar.txt"])
        #expect(try Data(contentsOf: folder.appendingPathComponent("未通过/bad.rar.txt")) == Data("文件损坏".utf8))
    }
}
