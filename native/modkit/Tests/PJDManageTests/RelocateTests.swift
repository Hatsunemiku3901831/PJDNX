import Foundation
@testable import PJDManage
@testable import PJDModKit
import Testing

@Suite(.serialized)
final class RelocateTests {
    let fm = FileManager.default
    let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let session: Session
    let save = "Documents/save/slot/save.bin"
    var home: URL { place.appendingPathComponent("Data") }
    var disk: URL { place.appendingPathComponent("disk") }
    var other: URL { disk.appendingPathComponent("测试 数据") }
    var location: URL { place.appendingPathComponent("location") }

    init() throws {
        session = try #require(try Session(place: place))
        try fm.createDirectory(at: disk, withIntermediateDirectories: true)
        try Data([1, 2, 3]).writeFile(home.appendingPathComponent(save))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)],
                             ofItemAtPath: home.appendingPathComponent(save).path)
    }

    deinit { try? fm.removeItem(at: place) }

    func check(_ root: URL, _ bytes: [UInt8] = [1, 2, 3]) throws {
        if root.path == home.path {
            #expect(!fm.fileExists(atPath: location.path))
        } else {
            #expect(try String(contentsOf: location, encoding: .utf8) == root.path)
        }
        #expect(try Data(contentsOf: root.appendingPathComponent(save)) == Data(bytes))
    }

    func attach(_ format: String, at folder: URL) throws {
        let image = place.appendingPathComponent("external.dmg").path
        try imageTool(["create", "-size", "240m", "-fs", format, "-volname", "PJDTest", image])
        try imageTool(["attach", "-nobrowse", "-mountpoint", folder.path, image])
    }

    func imageTool(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    @Test func sameVolume() throws {
        for folder in ["Documents", "Library"] {
            try Data([9]).writeFile(disk.appendingPathComponent(folder + "/untouched"))
        }
        for path in ["Documents/temp", "Library/Application Support/Mods/tmp"] {
            try Data([4]).writeFile(home.appendingPathComponent(path + "/skip"))
        }
        try session.relocate(.move(disk), app: "测试") { question in
            guard case .remove = question else { Issue.record("没有问删不删"); return .cancel }
            return .remove
        }
        try check(other)
        #expect(!fm.fileExists(atPath: home.path))
        for path in ["Documents/temp", "Library/Application Support/Mods/tmp"] {
            #expect(!fm.fileExists(atPath: other.appendingPathComponent(path).path))
        }
        try session.relocate(.home, app: "测试") { _ in .remove }
        try check(home)
        #expect(!fm.fileExists(atPath: other.path))
        for folder in ["Documents", "Library"] {
            #expect(try Data(contentsOf: disk.appendingPathComponent(folder + "/untouched")) == Data([9]))
        }
    }

    @Test func crossVolume() throws {
        try attach("APFS", at: disk)
        defer { try! imageTool(["detach", disk.path]) }
        try session.relocate(.move(disk), app: "测试") { _ in .cancel }
        try check(other)
        try Data([0, 7]).write(to: other.appendingPathComponent(save))
        try session.relocate(.home, app: "测试") { question in
            if case .existing = question { return .replace }
            return .cancel
        }
        try check(home, [0, 7])
    }

    @Test(arguments: [Relocation.Answer.use, .replace, .cancel])
    func returning(_ choice: Relocation.Answer) throws {
        try session.relocate(.move(disk), app: "测试") { _ in .cancel }
        let newer = other.appendingPathComponent(save)
        try Data([9, 8, 7]).write(to: newer)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: newer.path)
        var asked = false
        try session.relocate(.home, app: "测试") { question in
            guard case let .existing(there, here, false, true) = question else { return .cancel }
            asked = true
            #expect(there == Date(timeIntervalSince1970: 100))
            #expect(here == Date(timeIntervalSince1970: 200))
            return choice
        }
        #expect(asked)
        #expect(try Data(contentsOf: newer) == Data([9, 8, 7]))
        switch choice {
        case .use: try check(home)
        case .replace: try check(home, [9, 8, 7])
        default: try check(other, [9, 8, 7])
        }
    }

    // The volume holds nothing but game data and has our folder's name, so only being a volume can save it.
    @Test(arguments: [false, true])
    func existingAtRoot(_ volume: Bool) throws {
        let extra = other.appendingPathComponent(volume ? "Library/info" : "个人备份/info")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        if volume { try attach("APFS", at: other) }
        defer { if volume { try! imageTool(["detach", other.path]) } }
        try Data([5]).writeFile(other.appendingPathComponent(save))
        try Data([6]).writeFile(extra)
        try session.relocate(.use(other), app: "测试") { _ in .use }
        try check(other, [5])
        var left = false
        try session.relocate(.home, app: "测试") { question in
            switch question {
            case .existing: return .replace
            case .left(let path): left = path == other.path
            default: Issue.record("不能删用户自己的文件夹")
            }
            return .cancel
        }
        #expect(left)
        try check(home, [5])
        #expect(try Data(contentsOf: other.appendingPathComponent(save)) == Data([5]))
        #expect(try Data(contentsOf: extra) == Data([6]))
        #expect(!fm.fileExists(atPath: home.appendingPathComponent("个人备份").path))
    }

    @Test(arguments: [("照片/原片", false), ("照片/原片", true), ("Documents/笔记", false)])
    func mixedTarget(_ name: String, _ played: Bool) throws {
        let mine = other.appendingPathComponent(name), old = other.appendingPathComponent(save)
        try Data([9]).writeFile(mine)
        if played { try Data([5]).writeFile(old) }
        #expect(throws: ModKitError.self) { try session.relocate(.move(disk), app: "测试") { _ in .replace } }
        try check(home)
        #expect(try Data(contentsOf: mine) == Data([9]))
        if played { #expect(try Data(contentsOf: old) == Data([5])) }
    }

    @Test(arguments: [false, true])
    func reopen(_ retry: Bool) throws {
        try session.relocate(.move(disk), app: "测试") { _ in .cancel }
        let gone = place.appendingPathComponent("gone")
        try fm.moveItem(at: disk, to: gone)
        #expect(try session.start(host: Host(other)) == nil)
        // The save lock is gone with the disk, so only the notification knows about the game.
        session.gameChanged(true)
        for request in [Relocation.use(home), .fresh] {
            #expect(throws: ModKitError.self) {
                try session.relocate(request, app: "测试") { _ in Issue.record("不该问"); return .cancel }
            }
        }
        session.gameChanged(false)
        if retry {
            try fm.moveItem(at: gone, to: disk)
        } else {
            try session.relocate(.use(home), app: "测试") { question in
                guard case .existing(_, nil, true, false) = question else {
                    Issue.record("应当只问用不用现成的一份")
                    return .cancel
                }
                return .use
            }
        }
        let root = retry ? other : home
        #expect(try session.start(host: Host(root)) != nil)
        try check(root)
    }

    @Test func emptyShell() throws {
        try Data().writeFile(other.appendingPathComponent("Documents/save.lock"))
        for (request, shell) in [(Relocation.move(disk), other), (.home, home)] {
            try session.relocate(request, app: "测试") { question in
                if case .existing = question { Issue.record("空壳不问") }
                return .remove
            }
            try check(shell)
            // The game writes a log before it finds out that nothing has been imported.
            try Data([1]).writeFile(home.appendingPathComponent("Documents/log.txt"))
        }
    }

    @Test(arguments: [Relocation.Answer.use, .fresh, .cancel])
    func lost(_ choice: Relocation.Answer) throws {
        try session.relocate(.move(disk), app: "测试") { _ in .cancel }
        try fm.moveItem(at: disk, to: place.appendingPathComponent("gone"))
        var saved = home, asked = false
        try session.relocate(.fresh, app: "测试") { question in
            switch question {
            case .start(let path, true, let date):
                asked = true
                #expect(path == other.path && date == Date(timeIntervalSince1970: 100))
                return choice
            case .aside(let path): saved = URL(fileURLWithPath: path)
            default: Issue.record("不该问")
            }
            return .cancel
        }
        #expect(asked)
        #expect(try Data(contentsOf: saved.appendingPathComponent(save)) == Data([1, 2, 3]))
        #expect(fm.fileExists(atPath: location.path) == (choice == .cancel))
        #expect(fm.fileExists(atPath: home.appendingPathComponent(save).path) == (choice != .fresh))
        if choice != .cancel { #expect(try session.start(host: Host(home)) != nil) }
    }
}

extension RelocateTests {
    @Test(arguments: [false, true])
    func interrupted(_ cancel: Bool) throws {
        try Data([7, 8, 9]).writeFile(home.appendingPathComponent("Documents/save/slot/b"))
        let progress = Progress(totalUnitCount: 0)
        let monitor = progress.observe(\.completedUnitCount) { [self] value, _ in
            guard value.completedUnitCount == 3 else { return }
            if cancel { progress.cancel() }
            else { try! fm.moveItem(at: disk, to: place.appendingPathComponent("gone")) }
        }
        defer { monitor.invalidate() }
        let result = Result { try session.relocate(.move(disk), app: "测试", progress: progress) { _ in .cancel } }
        if cancel {
            try result.get()
            #expect(progress.isCancelled)
        } else if case .success = result { Issue.record("目标已丢失") }
        #expect(progress.completedUnitCount == 3)
        try check(home)
        #expect(try Data(contentsOf: home.appendingPathComponent("Documents/save/slot/b")) == Data([7, 8, 9]))
        if cancel {
            #expect(try fm.contentsOfDirectory(atPath: disk.path).isEmpty)
        } else {
            // The disk comes back with what the failed copy left on it.
            try fm.moveItem(at: place.appendingPathComponent("gone"), to: disk)
            let unfinished = disk.appendingPathComponent(".测试 数据.pjd-copy")
            let link = place.appendingPathComponent("link")
            try fm.createSymbolicLink(at: link, withDestinationURL: unfinished)
            for request in [Relocation.use(unfinished), .move(unfinished), .use(link)] {
                #expect(throws: ModKitError.self) { try session.relocate(request, app: "测试") { _ in .use } }
                try check(home)
            }
        }
        try session.relocate(.move(disk), app: "测试") { _ in .cancel }
        try check(other)
        #expect(try fm.contentsOfDirectory(atPath: disk.path) == ["测试 数据"])
    }

    @Test func full() throws {
        try attach("APFS", at: disk)
        defer { try! imageTool(["detach", disk.path]) }
        let file = home.appendingPathComponent("Documents/romfs.img")
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 512 << 20)
        try handle.close()
        #expect(throws: ModKitError.self) { try session.relocate(.move(disk), app: "测试") { _ in .cancel } }
        try check(home)
    }

    @Test func exfat() throws {
        try attach("ExFAT", at: disk)
        defer { try! imageTool(["detach", disk.path]) }
        #expect(throws: ModKitError.self) { try session.relocate(.move(disk), app: "测试") { _ in .cancel } }
        try check(home)
    }

    @Test func colon() throws {
        let folder = disk.appendingPathComponent("a:b")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        #expect(throws: ModKitError.self) { try session.relocate(.move(folder), app: "测试") { _ in .cancel } }
        try check(home)
    }

    @Test func sameLocation() throws {
        func unchanged(_ request: Relocation) throws {
            do {
                try session.relocate(request, app: "测试") { _ in Issue.record("不该问"); return .cancel }
                Issue.record("没有提示")
            } catch { #expect(DeviceText.reason(error) == "已经在这里。") }
        }
        try unchanged(.home)
        try check(home)
        let link = place.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: disk)
        try session.relocate(.move(link), app: "测试") { _ in .cancel }
        let linked = link.appendingPathComponent("测试 数据")
        for request in [Relocation.move(disk), .move(other), .move(link), .use(linked)] { try unchanged(request) }
        try check(other)
        // Moved by hand, with a link left at the old place.
        let moved = place.appendingPathComponent("moved")
        try fm.moveItem(at: disk, to: moved)
        try fm.createSymbolicLink(at: disk, withDestinationURL: moved)
        try unchanged(.move(moved))
        try check(other)
    }

    // The user may keep our folder in Application Support on another disk, behind a link.
    @Test func linkedPlace() throws {
        let link = place.appendingPathComponent("link"), data = disk.appendingPathComponent("Data")
        try fm.createSymbolicLink(at: link, withDestinationURL: disk)
        try fm.moveItem(at: home, to: data)
        let session = try #require(try Session(place: link))
        for request in [Relocation.move(place), .home] {
            var asked = false
            try session.relocate(request, app: "测试") { question in
                if case .remove = question { asked = true }
                return .remove
            }
            #expect(asked)
        }
        #expect(!fm.fileExists(atPath: disk.appendingPathComponent("location").path))
        #expect(try Data(contentsOf: data.appendingPathComponent(save)) == Data([1, 2, 3]))
    }

    @Test func inside() throws {
        let link = place.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: home.appendingPathComponent("Documents"))
        for folder in [home, link] {
            #expect(throws: ModKitError.self) { try session.relocate(.move(folder), app: "测试") { _ in .remove } }
            try check(home)
        }
    }
}
