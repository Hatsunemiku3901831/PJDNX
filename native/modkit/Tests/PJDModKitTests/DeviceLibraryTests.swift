import Foundation
import Testing
@testable import PJDModKit

@Suite(.serialized)
struct DeviceLibraryTests {
    private let f: DeviceFixture
    private let fm = FileManager.default
    private let imported = "2026-12-20T00:00:00Z"

    init() throws {
        f = try DeviceFixture()
    }

    @Test(arguments: ["inbox", "disk", "flat", "zip", "alphabetical", "pair", "bare", "wrapped"])
    func pcCollection(_ route: String) throws {
        try importResource("existing")
        try importResource("old")
        let home = DeviceHome(f.root)
        var inbox = DeviceInbox(home)
        try inbox.start()
        let base = route == "disk" ? home.inbox : f.root
        let root = route == "flat" ? home.inbox : base.appendingPathComponent("PC")
        let priority = route == "alphabetical" ? "" : "priority = [\"ガ\", \"d\", \"b\"]\n"
        try Data(("mods = \"MODS\"\n" + priority).utf8).writeFile(root.appendingPathComponent("config.toml"))
        for name in ["a", "B", "c", "d", "カ\u{3099}"] {
            let pack = root.appendingPathComponent("mods/" + name)
            let off = name == "d" && route != "alphabetical" ? "enabled = false\n" : ""
            try Data(("id = \"\(name)\"\n" + off).utf8).writeFile(pack.appendingPathComponent("config.toml"))
            try f.addFiles(["light_param/a.txt"], to: pack)
        }
        let mods = root.appendingPathComponent("mods")
        let config = root.appendingPathComponent("config.toml")
        if route == "zip" || route == "wrapped" {
            _ = try receive(testZip(f.root, "pc.zip", [route == "zip" ? "PC" : "PC/mods"]))
        } else {
            let items: [DevicePending]
            if route == "disk" || route == "flat" {
                let now = Date()
                _ = try inbox.scan(at: now)
                items = try inbox.scan(at: now.addingTimeInterval(3)).items
            } else {
                let selection = route == "pair" ? [mods, config] : [route == "bare" ? mods : root]
                let intake = try DeviceIntake(selection)
                #expect(intake.game.isEmpty)
                for pack in intake.mods { try inbox.receive(pack, intake: intake) }
                inbox = DeviceInbox(home)
                try inbox.start()
                items = try inbox.list()
            }
            for item in items {
                let report = try f.library.importReport(item.url, available: .max, media: f.media, imported: imported,
                                                        pending: item, progress: { _,_,_,_ in }, cancelled: { false })
                #expect(report.failure == nil)
                try inbox.finish(item, failure: report.failure)
            }
            #expect(try inbox.list().isEmpty)
        }
        let packs = try f.library.management().resources
        if ["alphabetical", "bare", "wrapped"].contains(route) {
            #expect(packs.map(\.title) == ["old", "existing", "a", "B", "c", "d", "ガ"])
            #expect(packs.filter { !$0.enabled }.map(\.title) == (route == "alphabetical" ? [] : ["d"]))
        } else {
            #expect(packs.map(\.title) == ["old", "existing", "ガ", "d", "B", "a", "c"])
            #expect(packs.filter(\.enabled).map(\.title) == ["old", "existing", "ガ", "B"])
        }
        if route == "inbox" {
            let previous = try f.library.order()
            try f.library.setEnabled(packs[2].id, enabled: false)
            _ = try receive(root)
            #expect(try f.library.order() == previous)
            #expect(try f.library.management().resources[2].enabled)
            try importResource("new")
            #expect(try f.library.management().resources.first?.title == "new")
        }
    }

    @Test func ordinaryPacks() throws {
        try importResource("old")
        let pack = try f.folder("new")
        try f.addFiles(["light_param/a.txt"], to: pack)
        let wrapper = f.root.appendingPathComponent("wrapper/mods")
        try fm.createDirectory(at: wrapper, withIntermediateDirectories: true)
        try fm.copyItem(at: pack, to: wrapper.appendingPathComponent("new"))
        _ = try receive(testZip(f.root, "one.zip", ["wrapper"]))
        #expect(try f.library.management().resources.map(\.title) == ["new", "old"])
        let bad = try f.folder("bad")
        try Data("invalid = [".utf8).write(to: bad.appendingPathComponent("config.toml"))
        let intake = try DeviceIntake([bad, pack])
        #expect(intake.mods == [bad, pack])
        #expect(try receive(bad)["packs"].items[0]["result"].text == "rejected")
        #expect(try receive(pack)["packs"].items[0]["result"].text == "updated")
    }

    @Test func singlePackSwitch() throws {
        let pack = try f.folder("first")
        try f.addFiles(["light_param/a.txt"], to: pack)
        let config = pack.appendingPathComponent("config.toml")
        try Data("id = \"first\"\nenabled = false\n".utf8).write(to: config)
        _ = try receive(pack)
        let values = try f.library.management().resources
        #expect(values.map(\.enabled) == [false])
        try Data("id = \"first\"\n".utf8).write(to: config)
        _ = try receive(pack)
        let expected = #"{"disabled":[],"format":"pjdios-device-mods/1","order":["mods-first-a7937b64"]}"# + "\n"
        #expect(try Data(contentsOf: f.mods.appendingPathComponent("mods.json")) == Data(expected.utf8))
    }

    @Test func damagedConfig() throws {
        let root = f.root.appendingPathComponent("set")
        for name in ["bad", "good"] {
            let pack = root.appendingPathComponent(name)
            let text = "id = \"\(name)\"\ninclude = [\".\"]\n"
            try Data(text.utf8).writeFile(pack.appendingPathComponent("config.toml"))
            try f.addFiles(["light_param/a.txt"], to: pack.appendingPathComponent("sub"))
            if name == "good" { try f.addFiles(["light_param/a.txt"], to: pack) }
        }
        let report = try f.library.importSource(root, available: .max, media: f.media, imported: imported)
        let rows = try report["packs"].items
        let results = try rows.map { try $0["result"].text }
        #expect(results == ["rejected", "imported"])
        #expect(try rows[0]["reason"].text == "这个包的配置被 PC 上的管理器改坏了，请重新下载原包。")
    }

    @Test func isolateRejectedSong() throws {
        let folder = try f.pack("trial", charts: [1, 2])
        let db = folder.appendingPathComponent("rom/mod_pv_db.txt")
        let bad = "pv_101.bpm\npv_101.performer.0.chara=XYZ\npv_101.performer.0.pv_costume=99\n"
        try (Data(bad.utf8) + Data(contentsOf: db)).write(to: db)
        let (pack, progress) = try progressReport(folder)
        let songs = try pack["songs"].items
        try #require(try songs.map { try $0["status"].text } == ["rejected", "ok"])
        let id = try songs[0]["id"].text
        let reason = "\(id) PV101 缺少角色衣装 XYZ COS 99，请核对 performer.0.pv_costume；歌曲表里有 1 行读不懂，已跳过（第 1 行）"
        #expect(try songs[0]["reason"].text == reason)
        #expect(progress.filter { $0.hasPrefix("试合并") } == ["试合并 2/2", "试合并 0/2", "试合并 1/2"])
        let files = try fm.contentsOfDirectory(atPath: f.mods.appendingPathComponent("ready/songs").path)
        #expect(try files == [songs[1]["id"].text])
    }

    @Test(arguments: [
        ([1, 1], true, ["rejected", "ok"]),
        ([1, 1, 1], true, ["rejected", "ok", "rejected"]),
        ([1, 1], false, ["ok", "rejected"]),
    ])
    func duplicateInPack(_ charts: [Int], _ badFirst: Bool, _ expected: [String]) throws {
        let folder = try f.pack("trial", charts: charts)
        if badFirst {
            let db = folder.appendingPathComponent("rom/mod_pv_db.txt")
            let bad = "pv_101.bpm\npv_101.performer.0.chara=XYZ\npv_101.performer.0.pv_costume=99\n"
            try (Data(bad.utf8) + Data(contentsOf: db)).write(to: db)
        }
        let pack = try receive(folder)["packs"].items[0]
        try #require(try pack["result"].text == "imported")
        let songs = try pack["songs"].items
        try #require(try songs.map { try $0["status"].text } == expected)
        let accepted = badFirst ? 1 : 0
        let id = try songs[accepted]["id"].text
        if badFirst {
            let first = try songs[0]["id"].text
            let reason = "\(first) PV101 缺少角色衣装 XYZ COS 99，请核对 performer.0.pv_costume；歌曲表里有 1 行读不懂，已跳过（第 1 行）"
            #expect(try songs[0]["reason"].text == reason)
        }
        if accepted + 1 < songs.count {
            let duplicate = songs[accepted + 1]
            let reason = try "\(duplicate["id"].text) 与 \(id)/pv-\(101 + accepted) 的谱面完全重复"
            #expect(try duplicate["reason"].text == reason)
        }
        let files = try fm.contentsOfDirectory(atPath: f.mods.appendingPathComponent("ready/songs").path)
        #expect(files == [id])
    }

    @Test func importWithDamagedLibrarySong() throws {
        let id = try importSong("old", chart: 1)["id"].text
        let audio = f.mods.appendingPathComponent("ready/songs/\(id)/audio/song.ogg")
        let data = try Data(contentsOf: audio)
        try data.dropLast().write(to: audio)
        _ = try importSong("new", chart: 2)
        let error = #expect(throws: ModKitError.self) { try f.library.apply(mounted: []) }
        #expect(error?.message.contains("\(id): bad file audio/song.ogg") == true)
    }

    @Test func partialImport() throws {
        let pack = try importPack("partial", charts: [1, 2, 3], badAudio: 102)
        let songs = try pack["songs"].items
        try #require(songs.count == 3)
        #expect(try songs.map { try $0["status"].text } == ["ok", "rejected", "ok"])
        #expect(try !songs[1]["reason"].text.isEmpty)
        let id = try pack["id"].text
        let stored = try JSON.read(f.mods.appendingPathComponent("Packs/\(id)/pack.json").path)
        for key in ["id", "name", "author", "version", "songs"] {
            #expect(try stored[key].matches(pack[key]))
        }
        let base = try JSON.read(f.root.appendingPathComponent("Base/base.json").path)
        #expect(try stored["kit"].matches(base["kit"]))
    }

    @Test func reportsSkippedPVRowForAcceptedAndRejectedSongs() throws {
        func pack(_ name: String, _ charts: [Int]) throws -> URL {
            let folder = try f.pack(name, charts: charts)
            let db = folder.appendingPathComponent("rom/mod_pv_db.txt")
            try (Data("pv_101.bpm\n".utf8) + Data(contentsOf: db)).write(to: db)
            return folder
        }
        let songs = try receive(pack("both", [1, 2]))["packs"].items[0]["songs"].items
        #expect(try songs.map { try $0["status"].text } == ["ok", "ok"])
        let pv = try f.library.list()["pv"]
        #expect(try pv[songs[0]["id"].text]["notes"].strings == ["歌曲表里有 1 行读不懂，已跳过（第 1 行）"])
        #expect(songs[1].get("notes") == nil)

        let folder = try pack("partial", [3, 4])
        let chart = Data.words([0x14050921, 1, 0, 25, 1, 100000, 32, 0])
        try chart.write(to: folder.appendingPathComponent("rom/script/pv_101_easy.dsc"))
        let partial = try receive(folder)["packs"].items[0]["songs"].items
        #expect(try partial.map { try $0["status"].text } == ["rejected", "ok"])
        #expect(try partial[0]["reason"].text == "easy：谱面里没有音符；歌曲表里有 1 行读不懂，已跳过（第 1 行）")
    }

    @Test func keepsDLLPack() throws {
        let folder = try f.pack("addon", charts: [1])
        try Data().write(to: folder.appendingPathComponent("addon.dll"))
        let config = FileHandle(forWritingAtPath: folder.appendingPathComponent("config.toml").path)!
        try config.seekToEnd()
        try config.write(contentsOf: Data("dll = [\"\"]\n".utf8))
        try config.close()
        let report = try receive(folder)
        #expect(try report["rejected"].matches(.null))
        let pack = try #require(report["packs"].items.first)
        #expect(try pack["result"].text == "imported")
        #expect(try pack["notes"].strings == ["PC 插件 addon.dll 不会运行，靠它的效果会没有"])
    }

    @Test func mixedArchive() throws {
        let bad = try f.pack("bad", charts: [1], badAudio: 101)
        let good = try f.pack("good", charts: [2])
        let outer = f.root.appendingPathComponent("outer")
        try fm.createDirectory(at: outer, withIntermediateDirectories: false)
        for folder in [good, bad] {
            try fm.moveItem(at: folder, to: outer.appendingPathComponent(folder.lastPathComponent))
        }
        let archive = try testZip(f.root, "mixed.zip", ["outer"])

        let packs = try receive(archive)["packs"].items
        #expect(try packs.map { try $0["name"].text } == ["bad", "good"])
        #expect(try packs.map { try $0["result"].text } == ["rejected", "imported"])
        let stored = try f.library.list()["packs"].items
        #expect(try stored.map { try $0["name"].text } == ["good"])
        #expect(try fm.contentsOfDirectory(atPath: f.mods.appendingPathComponent("tmp").path).isEmpty)
    }

    @Test func archiveSpace() throws {
        let folder = try songWithMovie("small"), unit = 1 << 20
        let size = try inventory(folder.path).reduce(0) {
            try $0 + folder.appendingPathComponent($1).resourceValues(forKeys: [.fileSizeKey]).fileSize!
        }
        try Data(count: unit - size).writeFile(folder.appendingPathComponent("padding"))
        try Data(count: 3 * unit).writeFile(folder.appendingPathComponent("rom/osage_play_data/a"))
        let archive = try testZip(f.root, "small.zip", ["small"])
        let low = try receive(archive, available: unit)
        #expect(try low["rejected"].text == "剩余空间不足：需要 2 MB，可用 1 MB")
        let pack = try #require(receive(archive, available: 2 * unit)["packs"].items.first)
        #expect(try pack["result"].text == "imported")
        let doc = try JSON.read(f.mods.appendingPathComponent("Packs/\(pack["id"].text)/pack.json").path)
        #expect(try doc["source"].pairs.map(\.0).sorted() == ["bytes", "name"])
        let ready = f.mods.appendingPathComponent("ready/songs")
        let names = try inventory(ready.path)
        let archived = try names.map { try Data(contentsOf: ready.appendingPathComponent($0)) }
        let updated = try #require(receive(folder, available: unit)["packs"].items.first)
        #expect(try updated["result"].text == "updated")
        #expect(try inventory(ready.path) == names)
        for (name, bytes) in zip(names, archived) {
            #expect(try Data(contentsOf: ready.appendingPathComponent(name)) == bytes)
        }
    }

    private func songWithMovie(_ name: String) throws -> URL {
        let folder = try f.pack(name, charts: [1]), rom = folder.appendingPathComponent("rom")
        let out = f.root.appendingPathComponent("clip")
        _ = try prepareMovie(rom.appendingPathComponent("2d/spr_sel_pv101.farc"),
                             ogg: rom.appendingPathComponent("sound/song/pv_101.ogg"), endTicks: 100000,
                             out: out, repeatStill: false)
        try fm.createDirectory(at: rom.appendingPathComponent("movie"), withIntermediateDirectories: false)
        try fm.moveItem(at: out.appendingPathComponent("movie.mp4"), to: rom.appendingPathComponent("movie/pv_101.mp4"))
        return folder
    }

    @Test func skipMovies() throws {
        let folder = try songWithMovie("video")
        let movie = try #require(receive(folder)["packs"].items.first?["songs"].items.first)
        #expect(try movie["pv"]["base"].text == "movie")
        let report = try f.library.importSource(folder, available: .max, media: f.media, imported: imported,
                                                movies: false)
        let cover = try #require(report["packs"].items.first?["songs"].items.first)
        #expect(try cover["status"].text == "ok")
        #expect(try cover["pv"]["base"].text == "cover")
        #expect(try cover["revision"].text == movie["revision"].text)
    }

    @Test func skipMoviesKeepsReadyPack() throws {
        let id = try importSong("single", chart: 1)["id"].text
        let path = "ready/songs/" + id, folder = f.root.appendingPathComponent("ready")
        try fm.copyItem(at: f.mods.appendingPathComponent(path), to: folder)
        let names = try inventory(folder.path)
        let bytes = try names.map { try Data(contentsOf: folder.appendingPathComponent($0)) }
        let archive = try testZip(f.root, "ready.zip", ["ready"])
        for source in [folder, archive] {
            let target = try DeviceFixture()
            let report = try target.library.importSource(source, available: .max, media: target.media,
                                                         imported: imported, movies: false)
            let pack = try #require(report["packs"].items.first)
            try #require(pack["result"].text == "imported")
            let stored = target.mods.appendingPathComponent(path)
            #expect(try inventory(stored.path) == names)
            for (name, expected) in zip(names, bytes) {
                #expect(try Data(contentsOf: stored.appendingPathComponent(name)) == expected)
            }
            if source == folder {
                let doc = try JSON.read(target.mods.appendingPathComponent("Packs/\(id)/pack.json").path)
                #expect(try doc["source"]["bytes"].integer == bytes.reduce(0) { $0 + $1.count })
            }
        }
    }

    @Test func archiveKeepsFilteredIncludes() throws {
        let main = try songWithMovie("Main"), video = f.root.appendingPathComponent("Video/rom")
        try fm.createDirectory(at: video, withIntermediateDirectories: true)
        try fm.moveItem(at: main.appendingPathComponent("rom/movie"), to: video.appendingPathComponent("movie"))
        try Data([1]).writeFile(video.appendingPathComponent("osage_play_data/a"))
        let config = "id = \"split\"\ninclude = [\"Main\", \"Video\"]\n"
        try Data(config.utf8).writeFile(f.root.appendingPathComponent("config.toml"))
        let files = ["config.toml", "Main/rom"]
        for (directory, movies) in [("movie", false), ("osage_play_data", true)] {
            let archive = try testZip(f.root, directory + ".zip", files + ["Video/rom/" + directory])
            let target = try DeviceFixture()
            let report = try target.library.importSource(archive, available: .max, media: target.media,
                                                         imported: imported, movies: movies)
            let pack = try #require(report["packs"].items.first)
            #expect(try pack["result"].text == "imported")
            if !movies { #expect(try pack["songs"].items.first?["pv"]["base"].text == "cover") }
        }
        let missing = try testZip(f.root, "missing.zip", files)
        #expect(try receive(missing)["packs"].items.first?["result"].text == "rejected")
    }

    @Test func skipMoviesOutsideMovieDirectory() throws {
        let folder = try songWithMovie("outside"), rom = folder.appendingPathComponent("rom")
        try fm.moveItem(at: rom.appendingPathComponent("movie"), to: rom.appendingPathComponent("video"))
        let db = rom.appendingPathComponent("mod_pv_db.txt")
        let table = try String(contentsOf: db, encoding: .utf8)
        try Data(table.replacing("rom/movie/pv_101.usm", with: "rom/video/pv_101.mp4").utf8).write(to: db)
        let movie = try #require(receive(folder)["packs"].items.first?["songs"].items.first)
        #expect(try movie["pv"]["base"].text == "movie")
        let archive = try testZip(f.root, "outside.zip", ["outside"])
        for source in [archive, folder] {
            let report = try f.library.importSource(source, available: .max, media: f.media, imported: imported,
                                                    movies: false)
            let cover = try #require(report["packs"].items.first?["songs"].items.first)
            #expect(try cover["pv"]["base"].text == "cover")
            #expect(try cover["revision"].text == movie["revision"].text)
        }
    }

    @Test func archiveProgressAfterDuplicateMember() throws {
        let archive = f.root.appendingPathComponent("duplicate.zip")
        let bytes = Data(base64Encoded: """
        UEsDBBQAAAAAAAAAIQBMh4ViBgAAAAYAAAANAAAAQS9jb25maWcudG9tbGlkPSJhIlBLAwQUAAAAAAAAACEAo+DjmwQAAAAEAAAA
        AwAAAEEvZjEyMzRQSwMEFAAAAAAAAAAhAAdWUn4EAAAABAAAAAMAAABBL2Y1Njc4UEsDBBQAAAAAAAAAIQCP1KhJBgAAAAYAAAAN
        AAAAQi9jb25maWcudG9tbGlkPSJiIlBLAQIUAxQAAAAAAAAAIQBMh4ViBgAAAAYAAAANAAAAAAAAAAAAAACAAQAAAABBL2NvbmZp
        Zy50b21sUEsBAhQDFAAAAAAAAAAhAKPg45sEAAAABAAAAAMAAAAAAAAAAAAAAIABMQAAAEEvZlBLAQIUAxQAAAAAAAAAIQAHVlJ+
        BAAAAAQAAAADAAAAAAAAAAAAAACAAVYAAABBL2ZQSwECFAMUAAAAAAAAACEAj9SoSQYAAAAGAAAADQAAAAAAAAAAAAAAgAF7AAAA
        Qi9jb25maWcudG9tbFBLBQYAAAAABAAEANgAAACsAAAAAAA=
        """, options: .ignoreUnknownCharacters)!
        try bytes.writeFile(archive)
        var totals = [Int]()
        _ = try f.library.importSource(archive, available: .max, media: f.media, imported: imported,
                                       progress: { stage, _, _, written in
            if stage == "解包" { totals.append(written) }
        })
        #expect(totals == [18, 22, 22, 22, 22, 28])
    }

    @Test func archivesWithoutMods() throws {
        let placeholder = f.root.appendingPathComponent("sample.rar")
        try rar5.writeFile(placeholder)
        let small = try receive(placeholder)
        #expect(try small["rejected"].text == "sample.rar是作者放的占位文件，里面没有 MOD，真正的文件要到作者写的地方下载")
        try Data(count: 1300).writeFile(f.root.appendingPathComponent("a.nsp"))
        let game = try receive(testZip(f.root, "game.zip", ["a.nsp"], store: true))
        #expect(try game["rejected"].text == "game.zip里面是游戏文件，先在电脑上解开，再选进来")
    }

    @Test func emptyConfig() throws {
        try Data().writeFile(f.root.appendingPathComponent("config.toml"))
        let archive = try testZip(f.root, "empty.zip", ["config.toml"])
        var unpacked = false
        let report = try f.library.importSource(archive, available: .max, media: f.media, imported: imported,
                                                progress: { stage, done, total, written in
            _ = DeviceText.progress(stage, done: done, total: total, written: written, seconds: 1)
            if stage == "解包" { unpacked = true }
        })
        #expect(!unpacked)
        let pack = try #require(report["packs"].items.first)
        #expect(try pack["result"].text == "rejected")
        #expect(try pack["reason"].text == "没有可以使用的文件")
    }

    @Test func updateReplacesSong() throws {
        let first = try importSong("update", chart: 1)
        let folder = try f.mods.appendingPathComponent("ready/songs/\(first["id"].text)")
        let chart = folder.appendingPathComponent("charts/chart_1.dsc")
        let old = try digest(chart.path)
        let marker = folder.appendingPathComponent("old")
        try Data().write(to: marker)
        let updated = try importSong("update", chart: 2, result: "updated")
        #expect(try updated["slot"].integer == first["slot"].integer)
        #expect(try digest(chart.path) != old)
        #expect(!fm.fileExists(atPath: marker.path))
    }

    @Test func duplicateAcrossPacks() throws {
        let first = try importSong("first", chart: 1)
        let songs = try importPack("second", charts: [1, 2])["songs"].items
        try #require(songs.count == 2)
        #expect(try songs.map { try $0["status"].text } == ["rejected", "ok"])
        let reason = try "\(songs[0]["id"].text) 与 \(first["id"].text)/pv-101 的谱面完全重复"
        #expect(try songs[0]["reason"].text == reason)
    }

    @Test func insufficientSpace() throws {
        let folder = try f.pack("space", charts: [1])
        let unit = 1 << 20
        try Data(count: unit).write(to: folder.appendingPathComponent("padding"))
        let report = try receive(folder, available: unit + 1)
        #expect(try report["rejected"].text == "剩余空间不足：需要 2 MB，可用 1 MB")
        try expectEmptyLibrary()
    }

    @Test func cancelBetweenSongs() throws {
        let folder = try f.pack("cancel", charts: [1, 2])
        var stop = false
        do {
            _ = try f.library.importSource(folder, available: .max, media: f.media, imported: imported,
                                           progress: { stage, done, total, _ in
                if stage == "转制" && done == 1 && total == 2 { stop = true }
            }, cancelled: { stop })
            Issue.record("取消后仍完成导入")
        } catch let error as ModKitError {
            #expect(error.message == "已取消")
        }
        try expectEmptyLibrary()
    }

    @Test func cancelDuringTrialMerge() throws {
        let folder = try f.pack("merge", charts: [1, 2])
        var stop = false
        let error = #expect(throws: ModKitError.self) {
            _ = try f.library.importSource(folder, available: .max, media: f.media, imported: imported,
                                           progress: { stage, _, _, _ in
                if stage == "做封面" { stop = true }
            }, cancelled: { stop })
        }
        #expect(error?.message == "已取消")
        try expectEmptyLibrary()
    }

    @Test func songPackWithoutNameUsesItsFolder() throws {
        let folder = try f.pack("Kitty Cat", charts: [1])
        try Data("id = \"kitty\"\n".utf8).write(to: folder.appendingPathComponent("config.toml"))
        #expect(try receive(folder)["packs"].items[0]["name"].text == "Kitty Cat")
    }

    @Test func deletedSlotsStayReserved() throws {
        let first = try importSong("first", chart: 1)
        try f.library.delete(identityPrefix("first"))
        let second = try importSong("second", chart: 2)
        let restored = try importSong("first", chart: 1)
        #expect(try second["slot"].integer != first["slot"].integer)
        #expect(try restored["slot"].integer == first["slot"].integer)
    }

    @Test func applyEnabledSongs() throws {
        let first = try importSong("first", chart: 1), second = try importSong("second", chart: 2)
        let choices: [JSON] = try [first, second].map { try ["id": $0["id"], "slot": $0["slot"], "lock": $0["lock"]] }
        let labels = try [first["id"].text: "first", second["id"].text: "second"]
        let reference = f.root.appendingPathComponent("reference")
        _ = try f.library.catalog.compose(f.mods, out: reference, choices: choices, bindings: [:], labels: labels)
        try f.library.apply(mounted: [])
        let current = f.mods.appendingPathComponent("current")
        let layer = try JSON.read(current.path)["layer"].text
        let actual = f.mods.appendingPathComponent("Layers/\(layer)")
        #expect(try payloadFiles(actual.path).matches(payloadFiles(reference.path)))
        for name in ["first", "second"] { try f.library.setEnabled(identityPrefix(name), enabled: false) }
        try f.library.apply(mounted: [layer])
        #expect(!fm.fileExists(atPath: current.path))
    }

    @Test func heldSlotsStayFree() throws {
        let held: JSON = ["id": .string("held"), "slot": .int(984)]
        let old: JSON = ["id": .string("old"), "slot": .int(983)]
        let f = try DeviceFixture(ledger: [held]), path = f.mods.appendingPathComponent("ledger.json").path
        try JSON.object([("songs", .array([old]))]).save(path)
        let source = try f.pack("new", charts: [1])
        let report = try f.library.importSource(source, available: .max, media: f.media, imported: imported)
        #expect(try report["packs"].items[0]["songs"].items[0]["slot"].integer == 985)
        #expect(try JSON.read(path)["songs"].items.map { try $0["slot"].integer } == [983, 984, 985])
    }

    @Test func newOverlayIsPending() throws {
        _ = try importSong("first", chart: 1)
        try f.library.apply(mounted: [])
        #expect(try f.library.list()["pending"].boolean == false)
        let old = f.library.catalog
        let catalog = DeviceCatalog(inputs: old.inputs, mod: old.mod, manifest: "another", product: old.product,
                                    romfs: old.romfs, font: old.font, sprites: old.sprites)
        let library = DeviceLibrary(root: f.mods, base: f.library.base, catalog: catalog)
        #expect(try library.list()["pending"].boolean)
        try library.apply(mounted: [])
        #expect(try library.list()["pending"].boolean == false)
        #expect(try JSON.read(f.mods.appendingPathComponent("Layers/2/layer.json").path)["base"].text == "another")
    }

    @Test func cancelApplyKeepsLayer() throws {
        _ = try importSong("first", chart: 1)
        try Data().write(to: f.mods.appendingPathComponent("Packs/.DS_Store"))
        try f.library.apply(mounted: [])
        let current = f.mods.appendingPathComponent("current"), layers = f.mods.appendingPathComponent("Layers")
        let before = try Data(contentsOf: current), files = try payloadFiles(layers.path)
        _ = try importSong("other", chart: 2)
        #expect(try f.library.list()["packs"].items.count == 2)
        let expected = ["读歌，第 1 首，共 2 首", "读歌，第 2 首，共 2 首",
                        "做封面，第 1 首，共 2 首", "做封面，第 2 首，共 2 首", "最后写文件、核对"]
        let oldLayer = layers.appendingPathComponent("1")
        for stop in [2, 4, 5, 6] {
            var steps = [String]()
            let error = #expect(throws: ModKitError.self) {
                try f.library.apply(mounted: [], progress: {
                    steps.append(DeviceText.applyProgress($0, $1, $2))
                }, cancelled: { steps.count == stop || !exists(oldLayer) })
            }
            #expect(error?.message == "已取消")
            #expect(steps == Array(expected.prefix(stop)))
            #expect(try Data(contentsOf: current) == before)
            #expect(try payloadFiles(layers.path).matches(files))
            #expect(try fm.contentsOfDirectory(atPath: f.mods.appendingPathComponent("tmp").path).isEmpty)
        }
    }

    @discardableResult
    private func compareFresh() throws -> URL {
        let current = f.mods.appendingPathComponent("current"), layers = f.mods.appendingPathComponent("Layers")
        let prior = try JSON.read(current.path)["layer"].text
        try f.library.apply(mounted: [])
        let next = try JSON.read(current.path)["layer"].text
        try #require(prior != next)
        let incremental = layers.appendingPathComponent(next)
        try fm.removeItem(at: current)
        try f.library.apply(mounted: [next])
        let fresh = try layers.appendingPathComponent(JSON.read(current.path)["layer"].text)
        let names = try inventory(incremental.path)
        try #require(try inventory(fresh.path) == names)
        for name in names {
            let data = try Data(contentsOf: incremental.appendingPathComponent(name))
            #expect(try data == Data(contentsOf: fresh.appendingPathComponent(name)), "\(name)")
        }
        return fresh
    }

    @Test func reuseSongCovers() throws {
        // Reuse the finished pack so the movie encoder cannot change its lock on reimport.
        let source = try DeviceFixture()
        func ready(_ chart: Int) throws -> URL {
            let pack = try source.pack("first", charts: [chart])
            let report = try source.library.importSource(pack, available: .max, media: source.media, imported: imported)
            let id = try report["packs"].items[0]["songs"].items[0]["id"].text
            let folder = f.root.appendingPathComponent("ready-\(chart)")
            try fm.copyItem(at: source.mods.appendingPathComponent("ready/songs/" + id), to: folder)
            return folder
        }
        let original = try ready(1)
        let first = try receive(original)["packs"].items[0]["songs"].items[0]
        try f.library.apply(mounted: [])
        _ = try importSong("second", chart: 2)
        try compareFresh()
        let second = identityPrefix("second")
        try f.library.setEnabled(second, enabled: false)
        try compareFresh()
        let same = try receive(original)["packs"].items[0]["songs"].items[0]
        #expect(try first["lock"].text == same["lock"].text)
        try f.library.setEnabled(second, enabled: true)
        try compareFresh()
        let changed = try receive(ready(3))["packs"].items[0]["songs"].items[0]
        #expect(try first["lock"].text != changed["lock"].text)
        try compareFresh()
        try f.library.delete(second)
        try compareFresh()
    }

    @Test func reuseSongWithCore() throws {
        let folder = try f.pack("music", charts: [1]), rom = folder.appendingPathComponent("rom")
        let db = rom.appendingPathComponent("mod_pv_db.txt")
        let text = try String(contentsOf: db, encoding: .utf8).replacingOccurrences(of: "easy", with: "extreme")
        try Data(text.utf8).write(to: db)
        try fm.moveItem(at: rom.appendingPathComponent("script/pv_101_easy.dsc"),
                        to: rom.appendingPathComponent("script/pv_101_extreme.dsc"))
        let song = try receive(folder)["packs"].items[0]["songs"].items[0]
        let slot = try song["slot"].integer
        let core = try f.folder("core")
        try Data("name = \"Eden Project - Core\"\n".utf8).write(to: core.appendingPathComponent("config.toml"))
        let lyrics = #"lyrics = [{time = 00:00:00.2, text = "乙"}]"#
        try Data(lyrics.utf8).writeFile(core.appendingPathComponent("lyrics_eden/101_cn.toml"))
        let id = try receive(core)["packs"].items[0]["id"].text
        try f.library.apply(mounted: [])
        for enabled in [false, true] {
            try f.library.setEnabled(id, enabled: enabled)
            let file = try compareFresh().appendingPathComponent("romfs/" + databasePath)
            let songs = try parsePV(Data(contentsOf: file), "fixture").songs
            #expect(songs[slot]?["lyric.001"] == (enabled ? "乙" : nil))
        }
    }

    @Test(arguments: ["manifest", "cover", "short"])
    func damagedSongLayer(_ issue: String) throws {
        let first = try importSong("first", chart: 1)
        try f.library.apply(mounted: [])
        _ = try importSong("second", chart: 2)
        let layers = f.mods.appendingPathComponent("Layers"), old = layers.appendingPathComponent("1")
        if issue == "short" {
            let current = f.mods.appendingPathComponent("current")
            let before = try Data(contentsOf: current), files = try payloadFiles(layers.path)
            let id = try first["id"].text
            let audio = f.mods.appendingPathComponent("ready/songs/\(id)/audio/song.ogg")
            let data = try Data(contentsOf: audio)
            try data.dropLast().write(to: audio)
            let error = #expect(throws: ModKitError.self) { try f.library.apply(mounted: []) }
            #expect(error?.message.contains("\(id): bad file audio/song.ogg") == true)
            #expect(try Data(contentsOf: current) == before)
            #expect(try payloadFiles(layers.path).matches(files))
            return
        }
        if issue == "manifest" {
            let file = old.appendingPathComponent("layer.json")
            var data = try Data(contentsOf: file)
            data[0] ^= 1
            try data.write(to: file)
        } else {
            try fm.removeItem(at: old.appendingPathComponent("romfs/rom_switch/rom/2d/spr_sel_pv983.farc"))
        }
        try compareFresh()
    }

    @Test func failedComposeKeepsLayer() throws {
        let song = try importSong("broken", chart: 1)
        try f.library.apply(mounted: [])
        let current = f.mods.appendingPathComponent("current"), layers = f.mods.appendingPathComponent("Layers")
        let before = try Data(contentsOf: current), files = try payloadFiles(layers.path)
        _ = try importSong("other", chart: 2)
        let audio = try f.mods.appendingPathComponent("ready/songs/\(song["id"].text)/audio/song.ogg")
        try fm.removeItem(at: audio)
        #expect(throws: ModKitError.self) { try f.library.apply(mounted: ["1"]) }
        #expect(try Data(contentsOf: current) == before)
        #expect(try payloadFiles(layers.path).matches(files))
    }

    @Test func keepsMountedAndLatestLayers() throws {
        _ = try importSong("first", chart: 1)
        try f.library.apply(mounted: [])
        let mounted = try JSON.read(f.mods.appendingPathComponent("current").path)["layer"].text
        _ = try importSong("second", chart: 2)
        try f.library.apply(mounted: [mounted])
        try f.library.setEnabled(identityPrefix("first"), enabled: false)
        try f.library.apply(mounted: [mounted])
        let layers = try fm.contentsOfDirectory(atPath: f.mods.appendingPathComponent("Layers").path)
        #expect(layers.sorted() == ["1", "3"])
    }

    @Test func startupKeepsMountedAndCurrentLayers() throws {
        let layers = try makeLayers()
        try JSON.object([("layer", .string("3"))]).save(f.mods.appendingPathComponent("current").path)
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: ["1"])
        #expect(try fm.contentsOfDirectory(atPath: layers.path).sorted() == ["1", "3"])
    }

    @Test func startupSkipsCleanupAfterBootError() throws {
        let layers = try makeLayers()
        try Data("bad".utf8).write(to: f.mods.appendingPathComponent("current"))
        try Data("error".utf8).write(to: f.mods.appendingPathComponent("boot-error.txt"))
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: ["1"])
        #expect(try fm.contentsOfDirectory(atPath: layers.path).sorted() == ["1", "2", "3"])
    }

    @Test func startupClearsUnusedLayers() throws {
        let layers = try makeLayers()
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: [])
        #expect(try fm.contentsOfDirectory(atPath: layers.path).isEmpty)
    }

    @Test func startupWithoutLayers() throws {
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: [])
    }

    @Test func songPackIsUnchanged() throws {
        let folder = try f.pack("music", charts: [1, 2])
        let (pack, progress) = try progressReport(folder)
        let doc = try JSON.read(f.mods.appendingPathComponent("Packs/\(pack["id"].text)/pack.json").path)
        #expect(try pack.pairs.map(\.0).sorted() == ["author", "id", "name", "result", "songs", "version"])
        #expect(try doc.pairs.map(\.0).sorted() ==
                ["author", "format", "id", "imported", "kit", "name", "songs", "source", "version"])
        #expect(progress == ["检查 0/2", "检查 2/2", "转制 0/2", "转制 1/2",
                             "试合并 2/2", "读歌 1/2", "读歌 2/2", "做封面 1/2", "做封面 2/2", "最后写文件、核对 0/0", "入库 2/2"])
        #expect(!exists(f.mods.appendingPathComponent("costumes.json")))
        #expect(try JSON.read(f.mods.appendingPathComponent("mods.json").path).get("order") == nil)
    }

    @Test func importsCostumePack() throws {
        let folder = try f.folder("suit")
        try f.addCostumes([(31, 12)], to: folder)
        let (pack, progress) = try progressReport(folder)
        let id = try pack["id"].text
        let doc = try JSON.read(f.mods.appendingPathComponent("Packs/\(id)/pack.json").path)
        for row in [pack, doc] {
            #expect(try row["name"].text == "suit")
            #expect(try row["songs"].items.isEmpty)
            let costume = try #require(row["costumes"].items.first)
            #expect(try costume["id"].integer == 2)
            #expect(try costume["cos"].integer == 2)
        }
        let hash = try digest(f.mods.appendingPathComponent("ready/costumes/\(id)/part.json").path)
        #expect(try doc["parts"].matches(["costumes": .string(hash)]))
        #expect(!progress.contains("检查 0/0"))
        #expect(!progress.contains { $0.hasPrefix("转制") || $0.hasPrefix("试合并") })
        #expect(progress.last == "入库 1/1")
    }

    @Test func songsAndCostumes() throws {
        let folder = try f.pack("both", charts: [1], badAudio: 101)
        try f.addCostumes([(31, 12)], to: folder)
        let (pack, progress) = try progressReport(folder)
        #expect(try pack["result"].text == "imported")
        #expect(try pack["songs"].items[0]["status"].text == "rejected")
        #expect(!progress.contains { $0.hasPrefix("试合并") })
    }

    @Test func emptyPacksAreRejected() throws {
        let bad = try f.folder("bad")
        try f.addCostumes([(31, 12)], to: bad, item: 99)
        let suit = try receive(bad)["packs"].items[0]
        #expect(try suit["reason"].text == "没有合格的衣装")
        #expect(try suit["costumes"].items.count == 1)
        let unknown = try f.folder("unknown")
        try f.addFiles(["light_param/unknown.txt"], to: unknown)
        let files = try receive(unknown)["packs"].items[0]
        #expect(try files["reason"].text == "没有可以使用的文件")
        #expect(try files["skipped"].items.count == 1)
        try expectEmptyLibrary()
    }

    @Test func cancelDuringCostumes() throws {
        let folder = try f.folder("cancel")
        try f.addCostumes([(31, 12)], to: folder)
        var stop = false
        let error = #expect(throws: ModKitError.self) {
            _ = try f.library.importSource(folder, available: .max, media: f.media, imported: imported,
                                           progress: { stage, _, _, _ in
                if stage == "衣装" { stop = true }
            }, cancelled: { stop })
        }
        #expect(error?.message == "已取消")
        try expectEmptyLibrary()
    }

    @Test func updateReplacesParts() throws {
        let id = identityPrefix("change")
        let costumes = f.mods.appendingPathComponent("ready/costumes/" + id)
        let resources = f.mods.appendingPathComponent("ready/resources/" + id)
        try importCostume("change")
        #expect(exists(costumes))
        try importResource("change")
        #expect(!exists(costumes))
        #expect(exists(resources))
        #expect(try f.library.order() == [id])
        try importCostume("change")
        #expect(!exists(resources))
        #expect(exists(costumes))
        #expect(try f.library.order().isEmpty)
    }

    @Test func storeOrder() throws {
        let (old, doc, work) = try storeFixture()
        try f.library.edit { update in
            try f.library.store(doc, replacing: old, ledger: [:], costumes: [:], work: work, update: &update)
            let paths = update.changes.map { source, target in
                let file = source.path.hasPrefix(update.work.path) ? target : source
                return String(file.path.dropFirst(f.mods.path.count + 1))
            }
            #expect(paths == [
                "ledger.json", "costumes.json", "ready/songs/track", "ready/costumes/all", "ready/resources/all",
                "Packs/all", "Packs/all", "ready/songs/track", "ready/costumes/all", "ready/resources/all", "mods.json",
            ])
        }
    }

    @Test func failedStoreRollsBack() throws {
        let (old, doc, work) = try storeFixture()
        try fm.removeItem(at: work.appendingPathComponent("resources"))
        let before = try payloadFiles(f.mods.path)
        #expect(throws: (any Error).self) {
            try f.library.edit { update in
                try f.library.store(doc, replacing: old, ledger: [:], costumes: [:], work: work, update: &update)
            }
        }
        #expect(try payloadFiles(f.mods.path).matches(before))
    }

    @Test func interruptedImportStillLists() throws {
        let id = identityPrefix("first")
        let ready = f.mods.appendingPathComponent("ready")
        let mods = f.mods.appendingPathComponent("mods.json")
        try importResource("first")
        try fm.removeItem(at: ready)
        try fm.removeItem(at: mods)
        #expect(try listedIDs() == [id])
        #expect(throws: (any Error).self) { try f.library.apply(mounted: []) }
        try importResource("first")
        try f.library.apply(mounted: [])
        try fm.removeItem(at: ready)
        try fm.removeItem(at: mods)
        try f.library.delete(id)
        #expect(!exists(ready))
    }

    @Test func missingScenePartStillLists() throws {
        try f.addSceneFacts()
        let folder = try f.pack("scene", charts: [1], fields: ["field.0.stage=STG_A"])
        let id = try receive(folder)["packs"].items[0]["id"].text
        try #require(exists(f.mods.appendingPathComponent("ready/scenes/\(id)/part.json")))
        try fm.removeItem(at: f.mods.appendingPathComponent("ready"))
        #expect(try listedIDs() == [identityPrefix("scene")])
    }

    @Test func resourceOrder() throws {
        let first = identityPrefix("first"), second = identityPrefix("second")
        try importResource("first")
        try importResource("second")
        #expect(try f.library.order() == [second, first])
        try importResource("first")
        #expect(try f.library.order() == [second, first])
        for enabled in [false, true] {
            try f.library.setEnabled(first, enabled: enabled)
            #expect(try f.library.order() == [second, first])
            #expect(try listedIDs() == [second, first])
        }
        try f.library.delete(first)
        #expect(try f.library.order() == [second])
    }

    @Test func listsBackgrounds() throws {
        let song: JSON = ["id": .string("new-1"), "original": .int(1), "slot": .int(983), "title": .string("甲"),
                          "status": .string("ok"), "lock": .string("0"), "charts": [:], "bindings": [:],
                          "pv": ["base": .string("cover"), "charts": .strings(["easy：谱面里没有音符"]),
                                 "movie": .strings(["影片放不了：不是 USM 或 MP4"])]]
        let old: JSON = ["id": .string("old-1"), "original": .int(2), "slot": .int(984), "title": .string("乙"),
                         "status": .string("ok"), "lock": .string("0"), "charts": [:], "bindings": [:]]
        for (id, row) in [("new", song), ("old", old)] {
            try place(["id": .string(id), "name": .string(id), "author": .string(""), "version": .string(""),
                       "songs": .array([row])])
        }
        #expect(try f.library.list()["pv"].matches(["new-1": [
            "shown": .string("cover"), "notes": .strings(["easy：谱面里没有音符", "影片放不了：不是 USM 或 MP4"]),
        ]]))
        try f.library.setEnabled("new", enabled: false)
        #expect(try f.library.list()["pv"].matches([:]))
    }

    @Test func setOrderTakesEveryResourcePack() throws {
        let first = identityPrefix("first"), second = identityPrefix("second"), suit = identityPrefix("suit")
        try importResource("first")
        try importResource("second")
        try importCostume("suit")
        let mods = f.mods.appendingPathComponent("mods.json")
        let disabled: JSON = ["disabled": .strings([second])]
        try disabled.save(mods.path)
        try f.library.setOrder([second, first])
        #expect(try f.library.order() == [second, first])
        #expect(try listedIDs() == [second, first, suit])
        let before = try Data(contentsOf: mods)
        for ids in [[first], [second, first, suit]] {
            let error = #expect(throws: ModKitError.self) { try f.library.setOrder(ids) }
            #expect(error?.message == "排序要正好包含全部资源包")
            #expect(try Data(contentsOf: mods) == before)
        }
        try disabled.merging(["order": .strings([second, "absent", first])]).save(mods.path)
        #expect(try listedIDs() == [second, first, suit])
    }

    @Test func rebuildsOnlyChangedLayers() throws {
        _ = try importSong("music", chart: 1)
        try importCostume("suit")
        try f.library.apply(mounted: [])
        let current = f.mods.appendingPathComponent("current")
        let before = try JSON.read(current.path)
        let song = try before["layer"].text
        let costume = try before["costumes"]["layer"].text
        let marker = f.mods.appendingPathComponent("Layers/\(song)/marker")
        try Data().write(to: marker)
        try f.library.setEnabled(identityPrefix("suit"), enabled: false)
        try f.library.apply(mounted: [])
        let after = try JSON.read(current.path)
        #expect(try after["layer"].text == song)
        #expect(exists(marker))
        #expect(after.get("costumes") == nil)
        #expect(!exists(f.mods.appendingPathComponent("Layers/" + costume)))
    }

    @Test func failedOverlayRollsBack() throws {
        try applyThree()
        let current = f.mods.appendingPathComponent("current"), layers = f.mods.appendingPathComponent("Layers")
        let before = try Data(contentsOf: current), files = try payloadFiles(layers.path)
        _ = try importSong("second", chart: 2)
        try importCostume("other")
        try importResource("extra", path: "light_param/B.txt")
        let ready = "ready/resources/\(identityPrefix("extra"))/files/light_param/B.txt"
        try fm.removeItem(at: f.mods.appendingPathComponent(ready))
        #expect(throws: (any Error).self) { try f.library.apply(mounted: []) }
        #expect(try Data(contentsOf: current) == before)
        #expect(try payloadFiles(layers.path).matches(files))
    }

    @Test func noScenesKeepsLayerNumbers() throws {
        try applyThree()
        let doc = try JSON.read(f.mods.appendingPathComponent("current").path)
        #expect(doc.get("scenes") == nil)
        #expect(try doc["layer"].text == "1")
        #expect(try doc["costumes"]["layer"].text == "2")
        #expect(try doc["resources"]["layer"].text == "3")
    }

    @Test func bootErrorRebuildsAll() throws {
        try applyThree()
        let current = f.mods.appendingPathComponent("current")
        let error = f.mods.appendingPathComponent("boot-error.txt")
        try Data("bad".utf8).write(to: current)
        try Data("error".utf8).write(to: error)
        _ = try f.library.list()
        try f.library.apply(mounted: [])
        let doc = try JSON.read(current.path)
        #expect(try doc["layer"].text == "4")
        #expect(try doc["costumes"]["layer"].text == "5")
        #expect(try doc["resources"]["layer"].text == "6")
        #expect(!exists(error))
    }

    @Test func cleanupKeepsEveryLayer() throws {
        let layers = try makeLayers()
        for name in ["4", "5", "6"] {
            try fm.createDirectory(at: layers.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let current = f.mods.appendingPathComponent("current")
        let overlays: JSON = ["costumes": ["layer": .string("5")], "resources": ["layer": .string("6")]]
        try overlays.merging(["layer": .string("4")]).save(current.path)
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: ["1", "2", "3"])
        #expect(try fm.contentsOfDirectory(atPath: layers.path).sorted() == ["1", "2", "3", "4", "5", "6"])
        try overlays.save(current.path)
        try DeviceLibrary.removeUnusedLayers(mods: f.mods, mounted: [])
        #expect(try fm.contentsOfDirectory(atPath: layers.path).sorted() == ["5", "6"])
    }

    @Test func costumesInUse() throws {
        try importCostume("suit", cos: 1954)
        let music = try receive(songWithCostume())["packs"].items[0]["id"].text
        let suit = identityPrefix("suit"), path = f.mods.appendingPathComponent("Packs/\(music)/pack.json").path
        let pack = try JSON.read(path), song = try pack["songs"].items[0]
        let old: JSON = ["character": .string("MIK"), "source": .int(1954), "package": .string(suit),
                         "module": .int(2), "costume": .int(2)]
        let stored = try song.merging(["bindings": ["performer.0.pv_costume": old]])
        try pack.merging(["songs": .array([stored])]).save(path)
        try f.library.setEnabled(suit, enabled: false)
        try f.library.setEnabled(music, enabled: false)
        try f.library.setEnabled(music, enabled: true)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "1")
        try f.library.setEnabled(suit, enabled: true)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "2")
        try f.library.delete(suit)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "1")
        #expect(try JSON.read(path)["songs"].items[0].matches(stored))
    }

    @Test func songUsesOwnPackCostume() throws {
        try importCostume("first", cos: 10451, chara: "LUKA")
        let folder = try songWithCostume(10451, role: "LUK")
        try f.addCostumes([(31, 10451)], to: folder, chara: "LUKA")
        let pack = try receive(folder)["packs"].items[0]
        let song = try pack["songs"].items[0]
        #expect(try song["status"].text == "ok")
        #expect(try pack["costumes"].items[0]["cos"].integer == 3)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "3")
        let id = try pack["id"].text
        try f.library.setEnabled(id, enabled: false)
        try f.library.setEnabled(id, enabled: true)
    }

    @Test func songUsesAnotherPack() throws {
        let folder = try songWithCostume(10451, role: "LUK", fields: ["performer.0.costume=10451"])
        let song = try receive(folder)["packs"].items[0]["songs"].items[0]
        try #require(song["status"].text == "ok", "\(song.pythonString)")
        let id = try song["id"].text, ref: JSON = ["character": .string("LUK"), "source": .int(10451)]
        #expect(try song["bindings"].matches(["performer.0.costume": ref, "performer.0.pv_costume": ref]))
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "1")
        #expect(try layerCostume(song, "costume") == "1")
        let note = "第 1 个角色的衣装（LUK 10451 号）现在没有，先用默认的。装上带它的衣装包或 DLC 以后会自动换回来"
        #expect(try f.library.list()["pv"][id]["notes"].strings == [note])
        try importCostume("suit", cos: 10451, chara: "LUKA")
        #expect(try f.library.list()["pending"].boolean)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "2")
        #expect(try layerCostume(song, "costume") == "2")
        #expect(try f.library.list()["pv"][id]["notes"].strings.isEmpty)
        try f.library.setEnabled(identityPrefix("suit"), enabled: false)
        #expect(try f.library.list()["pending"].boolean)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "1")
        #expect(try layerCostume(song, "costume") == "1")
        #expect(try f.library.list()["pv"][id]["notes"].strings == [note])
    }

    @Test func ambiguousAndDisabledPacks() throws {
        try importCostume("second", cos: 10451, chara: "LUKA")
        try importCostume("first", cos: 10451, chara: "LUKA")
        let folder = try songWithCostume(10451, role: "LUK")
        let song = try receive(folder)["packs"].items[0]["songs"].items[0]
        #expect(try song["status"].text == "ok")
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "3")
        try f.library.setEnabled(identityPrefix("first"), enabled: false)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "2")
        try f.library.setEnabled(identityPrefix("second"), enabled: false)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "1")
    }

    @Test func lowJPCostumeWins() throws {
        let folder = try songWithCostume(1, fields: ["performer.0.costume=1954"])
        try f.addCostumes([(31, 1)], to: folder)
        let pack = try receive(folder)["packs"].items[0]
        try #require(pack["costumes"].items[0]["status"].text == "ok")
        let song = try pack["songs"].items[0]
        #expect(try song["status"].text == "ok")
        let ref: JSON = ["character": .string("MIK"), "source": .int(1)]
        #expect(try song["bindings"].matches(["performer.0.costume": ref, "performer.0.pv_costume": ref]))
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "1")
        #expect(try layerCostume(song, "costume") == "1")
    }

    @Test func officialCostumeKeepsSelection() throws {
        let choice: JSON = ["id": .string("music-101"), "slot": .int(983), "lock": .string("old")]
        let ref: JSON = ["character": .string("MIK"), "source": .int(1)]
        let song = try choice.merging(["status": .string("ok"), "original": .int(101),
                                       "bindings": ["performer.0.pv_costume": ref]])
        try place(["id": .string("music"), "songs": .array([song])])
        let selection = "2cd638ddb5d7e6596e5c03e124132ba1d27e73b49d7b6fd21ddbc6b0bc8ec7d0"
        let current: JSON = ["layer": .string("1"), "selection": .string(selection)]
        try current.save(f.mods.appendingPathComponent("current").path)
        #expect(try !f.library.list()["pending"].boolean)
    }

    @Test func reimportedCostumeKeepsBinding() throws {
        try importCostume("suit", cos: 1954)
        let song = try receive(songWithCostume())["packs"].items[0]["songs"].items[0]
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "2")
        try f.library.setEnabled(identityPrefix("music"), enabled: false)
        try f.library.delete(identityPrefix("suit"))
        try importCostume("suit", cos: 1954)
        try f.library.setEnabled(identityPrefix("music"), enabled: true)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "2")
    }

    @Test func costumeFollowsDLC() throws {
        let song = try receive(songWithCostume(3))["packs"].items[0]["songs"].items[0]
        let id = try song["id"].text
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song) == "1")
        let note = "第 1 个角色的衣装（MIK 3 号）现在没有，先用默认的。装上带它的衣装包或 DLC 以后会自动换回来"
        #expect(try f.library.list()["pv"][id]["notes"].strings == [note])
        let root = f.root.appendingPathComponent("Base"), path = root.appendingPathComponent("base.json").path
        let installed: JSON = ["MIK": .array([.int(1), .int(3)]), "LUK": .array([.int(1)])]
        try JSON.read(path).merging(["costumes": installed]).save(path)
        let library = try DeviceLibrary(root: f.mods, base: DeviceBase(root), catalog: f.library.catalog)
        #expect(try library.list()["pending"].boolean)
        try library.apply(mounted: [])
        #expect(try layerCostume(song) == "3")
        #expect(try library.list()["pv"][id]["notes"].strings.isEmpty)
    }

    @Test func sceneFollowsDLC() throws {
        try f.addSceneFacts(stages: ["STGB"])
        let folder = try f.pack("music", charts: [1], fields: ["field.0.stage=STGB"])
        let id = try receive(folder)["packs"].items[0]["songs"].items[0]["id"].text
        let current = f.mods.appendingPathComponent("current").path
        #expect(try f.library.list()["pv"][id]["shown"].text == "3d")
        try f.library.apply(mounted: [])

        try f.addSceneFacts()
        let bare = DeviceLibrary(root: f.mods, base: f.library.base, catalog: f.library.catalog)
        let list = try bare.list()
        #expect(try list["pending"].boolean)
        #expect(try list["pv"][id]["shown"].text == "cover")
        try bare.apply(mounted: [])
        #expect(try JSON.read(current).get("scenes") == nil)

        try f.addSceneFacts(stages: ["STGB"])
        let full = DeviceLibrary(root: f.mods, base: f.library.base, catalog: f.library.catalog)
        #expect(try full.list()["pv"][id]["shown"].text == "3d")
        try full.apply(mounted: [])
        #expect(try JSON.read(current)["scenes"]["layer"].text == "2")
        try full.apply(mounted: [])
        #expect(try JSON.read(current)["scenes"]["layer"].text == "2")
    }

    @Test func sceneFollowsCostume() throws {
        try f.addSceneFacts()
        let path = f.library.base.files.appendingPathComponent("scenes.json").path
        try JSON.read(path).merging(["stages": .strings(["STG_A"])]).save(path)
        let folder = try songWithCostume(1954, fields: ["field.0.stage=STG_A"])
        let song = try receive(folder)["packs"].items[0]["songs"].items[0]
        #expect(try f.library.list()["pv"][song["id"].text]["shown"].text == "3d")
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song, scene: true) == "1")
        try importCostume("suit", cos: 1954)
        try f.library.apply(mounted: [])
        #expect(try layerCostume(song, scene: true) == "2")
    }

    private func songWithCostume(_ cos: Int = 1954, role: String = "MIK", fields: [String] = []) throws -> URL {
        try f.pack("music", charts: [1],
                   fields: ["performer.0.chara=\(role)", "performer.0.pv_costume=\(cos)"] + fields)
    }

    private func layerCostume(_ song: JSON, _ key: String = "pv_costume", scene: Bool = false) throws -> String? {
        let current = try JSON.read(f.mods.appendingPathComponent("current").path)
        let layer = try (scene ? current["scenes"] : current)["layer"].text
        let database = scene ? "rom_switch_dlc/dlc_patch/rom/dlc_patch_pv_db.txt" : databasePath
        let path = f.mods.appendingPathComponent("Layers/\(layer)/romfs/" + database)
        let slot = try song["slot"].integer
        return try parsePV(Data(contentsOf: path), path.path, only: slot).songs[slot]?["performer.0." + key]
    }

    private func progressReport(_ folder: URL) throws -> (JSON, [String]) {
        var steps = [String]()
        let report = try f.library.importSource(folder, available: .max, media: f.media, imported: imported,
                                                progress: { stage, done, total, _ in
            steps.append("\(stage) \(done)/\(total)")
        })
        return try (report["packs"].items[0], steps)
    }

    private func importCostume(_ name: String, cos: Int = 12, chara: String = "MIKU") throws {
        let folder = try f.folder(name)
        try f.addCostumes([(31, cos)], to: folder, chara: chara)
        _ = try receive(folder)
    }

    private func importResource(_ name: String, path: String = "light_param/a.txt") throws {
        let folder = try f.folder(name)
        try f.addFiles([path], to: folder)
        _ = try receive(folder)
    }

    private func listedIDs() throws -> [String] {
        try f.library.list()["packs"].items.map { try $0["id"].text }
    }

    private func applyThree() throws {
        _ = try importSong("music", chart: 1)
        try importCostume("suit")
        try importResource("light")
        try f.library.apply(mounted: [])
    }

    private func place(_ pack: JSON) throws {
        let id = try pack["id"].text
        try pack.save(f.mods.appendingPathComponent("Packs/\(id)/pack.json").path)
        for song in try pack["songs"].items {
            try Data("old".utf8).writeFile(f.mods.appendingPathComponent("ready/songs/\(song["id"].text)/song"))
        }
        for (key, value) in try pack.get("parts")?.pairs ?? [] {
            try value.save(f.mods.appendingPathComponent("ready/\(key)/\(id)/part.json").path)
        }
    }

    private func storeFixture() throws -> (JSON, JSON, URL) {
        let song: JSON = ["id": .string("track"), "status": .string("ok")]
        let old: JSON = ["id": .string("all"), "songs": .array([song]),
                         "parts": ["costumes": .string("old"), "resources": .string("old")]]
        let doc = try old.merging(["parts": ["costumes": .string("new"), "resources": .string("new")]])
        try place(old)
        for name in ["ledger.json", "costumes.json", "mods.json"] {
            let previous: JSON = ["disabled": .strings(["all"])]
            try previous.save(f.mods.appendingPathComponent(name).path)
        }
        let work = f.root.appendingPathComponent("work")
        for file in ["ready/songs/track/song", "costumes/part.json", "resources/part.json"] {
            try Data("new".utf8).writeFile(work.appendingPathComponent(file))
        }
        return (old, doc, work)
    }

    private func makeLayers() throws -> URL {
        let layers = f.mods.appendingPathComponent("Layers")
        for name in ["1", "2", "3"] {
            try fm.createDirectory(at: layers.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        return layers
    }

    private func receive(_ source: URL, available: Int = .max) throws -> JSON {
        try f.library.importSource(source, available: available, media: f.media, imported: imported)
    }

    private func importPack(_ name: String, charts: [Int], badAudio: Int? = nil, result: String = "imported") throws -> JSON {
        let report = try receive(f.pack(name, charts: charts, badAudio: badAudio))
        let pack = try #require(report["packs"].items.first)
        let actual = try pack["result"].text
        try #require(actual == result, "\(pack.pythonString)")
        return pack
    }

    private func importSong(_ name: String, chart: Int, result: String = "imported") throws -> JSON {
        let pack = try importPack(name, charts: [chart], result: result)
        let song = try #require(pack["songs"].items.first)
        let status = try song["status"].text
        try #require(status == "ok", "\(song.pythonString)")
        return song
    }

    private func expectEmptyLibrary() throws {
        let paths = try fm.subpathsOfDirectory(atPath: f.mods.path)
        #expect(paths.filter { $0 != "tmp" }.isEmpty)
    }
}

extension DeviceLibraryTests {
    @Test func profileSongs() throws {
        _ = try importSong("first", chart: 1)
        _ = try importSong("second", chart: 2)
        let current = f.mods.appendingPathComponent("current"), layers = f.mods.appendingPathComponent("Layers")
        try f.library.apply(mounted: [], histories: [])
        let a = try JSON.read(current.path), first = layers.appendingPathComponent("1")
        let files = try inventory(first.path)
        let bytes = try files.map { try Data(contentsOf: first.appendingPathComponent($0)) }
        try f.library.setEnabled(identityPrefix("second"), enabled: false)
        try f.library.apply(mounted: ["1"], histories: [a])
        let b = try JSON.read(current.path)
        #expect(try b["layer"].text == "2")
        try f.library.setEnabled(identityPrefix("second"), enabled: true)
        var reports = [String]()
        try f.library.apply(mounted: ["1", "2"], histories: [a, b], progress: { line, _, _ in reports.append(line) })
        #expect(reports == ["最后写文件、核对"])
        #expect(try JSON.read(current.path).matches(a))
        #expect(try inventory(first.path) == files)
        #expect(try files.map { try Data(contentsOf: first.appendingPathComponent($0)) } == bytes)
    }

    @Test(arguments: ["missing", "replaced", "incomplete"])
    func profileRebuild(_ reason: String) throws {
        _ = try importSong("first", chart: 1)
        _ = try importSong("second", chart: 2)
        try importCostume("suit")
        let current = f.mods.appendingPathComponent("current"), layers = f.mods.appendingPathComponent("Layers")
        try f.library.apply(mounted: [], histories: [])
        let a = try JSON.read(current.path)
        try f.library.setEnabled(identityPrefix("second"), enabled: false)
        try f.library.apply(mounted: ["1", "2"], histories: [a])
        let b = try JSON.read(current.path)
        #expect(try b["costumes"]["layer"].text == "2")
        let original = layers.appendingPathComponent("1")
        if reason == "missing" {
            try fm.moveItem(at: layers, to: f.root.appendingPathComponent("old"))
        } else if reason == "replaced" {
            try fm.moveItem(at: original, to: f.root.appendingPathComponent("old"))
            try fm.copyItem(at: layers.appendingPathComponent("3"), to: original)
        } else {
            try fm.removeItem(at: original.appendingPathComponent("romfs/" + databasePath))
        }
        try f.library.setEnabled(identityPrefix("second"), enabled: true)
        var steps = [String]()
        try f.library.apply(mounted: ["1", "2", "3"], histories: [a, b],
                            progress: { line, _, _ in steps.append(line) })
        #expect(steps.filter { $0 == "读歌" }.count == 2)
        let loaded = try mountedLayers(f.mods, base: f.library.catalog.manifest)
        #expect(loaded.map(\.root.lastPathComponent) == (reason == "missing" ? ["1", "2"] : ["4", "2"]))
    }
}
