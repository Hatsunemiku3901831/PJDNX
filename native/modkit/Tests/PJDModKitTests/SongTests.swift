import Foundation
import Testing
@testable import PJDModKit

struct SongTests {
    @Test func identity() {
        let names = [("中文","中文","pack-72726d88"), ("かな","かな","pack-384231ea"),
                     ("ＡＢＣ","ａｂｃ","pack-7410406b"), ("É","é","pack-a755f65d"), ("ß","ß","pack-cd3a7e92"),
                     ("İ","i\u{307}","i-a65018cf"), ("ΟΣ","ος","pack-f286d82b"),
                     ("DEMO_01/中文İΣ","demo_01/中文i\u{307}ς","demo-01-i-1f71f55b"), ("曲名\0作者","曲名\0作者","pack-c61e00bb")]
        for (name, lower, prefix) in names {
            #expect(identityLowercase(name).utf8.elementsEqual(lower.utf8))
            #expect(identityPrefix(name) == "mods-" + prefix)
        }
    }

    @Test func unnamedPackageIdentityUsesComposedFolderName() {
        let prefixes = [("ガイドパック","mods-pack-3c431d65"), ("Pokémon","mods-pok-mon-749896ed"),
                        ("한국","mods-pack-5c28040a"), ("はなび","mods-pack-84febc0d"), ("歌包","mods-pack-5afe0fff")]
        for (name, prefix) in prefixes {
            for form in [name.precomposedStringWithCanonicalMapping, name.decomposedStringWithCanonicalMapping] {
                let folder = URL(string: "file:///" + form.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)!
                #expect(packagePrefix(folder, config: [:]) == prefix)
            }
        }
    }

    @Test func resolveUsesOnDiskSpelling() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("rom/2D/a.farc")
        try Data().writeFile(file)
        #expect(try resolve([root], "rom/2d/a.farc").path == file.path)
        do {
            _ = try resolve([root], "rom/2d/missing.farc")
            Issue.record("accepted missing dependency")
        } catch let error as ModKitError {
            #expect(error.message == "missing dependency: rom/2d/missing.farc")
        }
    }

    @Test func functionModDependenciesDoNotLoadPlugins() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = dir.appendingPathComponent("config.toml")
        try Data(#"dependencies = ["SongIDPatch", "SongLimitPatch", "ModuleIDPatch", "High Frame Rate"]"#.utf8).write(to:config)
        #expect(try sources(dir).1 == [dir])
        for (text,reason) in [(#"dependencies = ["SongIDPatch", "Unknown"]"#,"Unknown"), (#"dll = ["SongIDPatch.dll"]"#,"PC 插件")] {
            try Data(text.utf8).write(to:config)
            do {
                _ = try sources(dir)
                Issue.record("accepted \(text)")
            } catch let error as ModKitError { #expect(error.message.contains(reason)) }
        }
    }

    @Test func damagedDeclarationsAndPaths() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        for raw in [#"{"id":"a","id":"b"}"#, #"{"x":Infinity}"#] {
            try Data(raw.utf8).write(to:file)
            #expect(throws: ModKitError.self) { try JSON.read(file.path) }
        }
        for name in ["C:/p","../r","charts/../x.dsc","audio/test.exe","charts/B.DSC","movie/file.mp4:code",
                     "art\\payload.dll","art/X.farc","audio/x.dll.ogg"] {
            #expect(throws: ModKitError.self) { try safeFile(.string(name)) }
        }
        #expect(try safeFile(.string("charts/pv_990_hard.dsc")) == "charts")
        do {
            _ = try loadPack(file.deletingLastPathComponent(),choice:["id":.string("../a"),"lock":.string(""),"slot":.int(5)])
            Issue.record("accepted invalid selection")
        } catch let error as ModKitError { #expect(error.message.contains("invalid selection")) }
    }

    @Test func noSilentlyWiderLimits() throws {
        for (key,text,wide) in [("lyric.007",String(repeating:"abc",count:26),false),
                                ("lyric.007",String(repeating:"x",count:256),true), ("lyric.150","x",true)] {
            do {
                _ = try analyzeCharts([(key,text)],files:[:],name:"synthetic",longLyrics:wide)
                Issue.record("accepted invalid lyric")
            } catch let error as ModKitError { #expect(error.message.contains("JP lyric")) }
        }
        let fields = [("difficulty.hard.length","1"), ("difficulty.hard.0.script_file_name","chart.dsc"),
                      ("difficulty.hard.0.script_format","0x14050921"), ("difficulty.hard.0.edition","0"), ("lyric.007","ok")]
        let words: [Int32] = [0x14050921,1,0,14,1,4,0,0,25,67,1,68,1,58,1200,1,123456,6,1,240000,90000,
                              0,300000,500,1,24,7,-1,1,200000,24,-1,-1,32,0]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try words.withUnsafeBytes { try Data($0).write(to:file) }
        defer { try? FileManager.default.removeItem(at: file) }
        for controls in [true,false] {
            do {
                _ = try analyzeCharts(fields,files:["chart.dsc":file],name:"test",geometry:!controls,controls:controls)
                Issue.record("accepted unknown revision")
            } catch let error as ModKitError { #expect(error.message.contains("revision")) }
        }
    }
}
