import Foundation

struct PreviousCover {
    let file: URL
    let record: JSON
}

// A whole import uses the same signed catalog for every trial.
struct DeviceCatalog {
    let inputs: MergeInputs
    let mod: URL
    let manifest: String
    let product: Product
    let romfs: Set<Data>
    let font: FontPlan
    let sprites: SharedSprites
}

extension DeviceCatalog {
    init(_ base: DeviceBase, mod: URL) throws {
        let inputs = base.inputs, data = try Data(contentsOf: mod.appendingPathComponent("manifest.json"))
        let parent = try Product(rom: inputs.rom,
                                 doc: JSON.parse(data, name: "manifest.json"),
                                 rules: packRules["RULES"].merging(["offlineTestOnly": .bool(true)]), songs: [])
        let paths = try JSON.read(base.files.appendingPathComponent("romfs.json").path).strings
        try self.init(inputs: inputs, mod: mod, manifest: sha256(data), product: parent,
                      romfs: Set(paths.map { Data($0.utf8) }), font: inputs.chineseFont().plan(), sprites: .jp)
    }

    func compose(_ root: URL, out: URL, choices: [JSON], bindings: [String:JSON], labels: [String:String],
                 previous: [Int:PreviousCover] = [:], core: EdenCore? = nil, sources: [String:URL] = [:],
                 progress: (String, Int, Int) -> Void = { _,_,_ in }, cancelled: () -> Bool = { false },
                 missing: (([Unicode.Scalar]) -> Void)? = nil) throws -> String {
        func check() throws { try require(!cancelled(), "已取消") }
        func step(_ stage: String, _ index: Int, _ total: Int) throws {
            progress(stage, index, total)
            try check()
        }
        let layer = try DeviceLayer(out, base: manifest, files: product.doc["files"])
        let voices = core?.voices ?? []
        let audio = Dictionary(uniqueKeysWithValues: voices.map {
            (switchRoot + "sound/song/" + $0.file, ($0.source, $0.sha256))
        })
        if choices.isEmpty, let core {
            try step(DeviceText.writing, 0, 0)
            let db = try Data(contentsOf: product.rom.appendingPathComponent(databasePath))
            try layer.write([databasePath: core.addVoices(to: db)], media: audio, romfs: romfs,
                            voices: Set(audio.keys), check: check)
            try check()
            try layer.tables([], rows: [], font: .empty)
            try check()
            return try layer.finish(songs: [])
        }
        var merged = product
        let sorted = try choices.sorted { try $0["slot"].integer < $1["slot"].integer }
        var additions = try inputs.collect(root, product: &merged, choices: sorted, bindings: bindings, labels: labels,
                                           sources: sources, unchanged: Set(previous.keys), step: step)
        try check()
        let lyrics = try core?.addLyrics(to: &additions)
        var patch = try inputs.mergedTables(merged, additions, write: { slot, path, make in
            if let cover = previous[slot] {
                try layer.copyCover(cover, to: path)
            } else {
                try layer.writePatch(path, make())
            }
        }, step: step)
        try step(DeviceText.writing, 0, 0)
        if let lyrics { patch.merge(lyrics) { _, chart in chart } }
        if let core, !voices.isEmpty {
            patch[databasePath] = try core.addVoices(to: patch[databasePath]!)
            additions.media.merge(audio) { _, voice in voice }
        }
        try layer.write(patch, media: additions.media, romfs: romfs, voices: Set(audio.keys), check: check)
        try check()
        try layer.localize(self, product: merged, choices: sorted, voices: voices.map(\.file))
        try check()
        _ = try checkExtension(out.appendingPathComponent("romfs"), slots: additions.identities.map(\.slot))
        if let missing {
            missing(try font.missing(out, songs: merged.songs, imported: Set(sources.keys)))
        }
        try check()
        try layer.tables(additions.identities, rows: merged.songs, font: font)
        try check()
        return try layer.finish(songs: sorted)
    }
}

final class DeviceLayer {
    let out: URL, base: String
    let original: [Data:JSON]
    private var records = [String:JSON]()
    private var payload: JSON { .object(records.map { ($0.key, $0.value) }) }

    init(_ out: URL, base: String, files: JSON) throws {
        self.out = out
        self.base = base
        original = try Dictionary(uniqueKeysWithValues: files.pairs.map { (Data($0.0.utf8), $0.1) })
        try FileManager.default.createDirectory(at: out.appendingPathComponent("romfs"), withIntermediateDirectories: true)
    }

    private func write(_ name: String, _ data: Data) throws {
        let entry = data.fileRecord
        if try original[Data(name.utf8)]?.matches(entry) == true { return }
        try data.writeFile(out.appendingPathComponent(name))
        records[name] = entry
    }

    func copyCover(_ cover: PreviousCover, to path: String) throws {
        let name = "romfs/" + path, target = out.appendingPathComponent(name)
        let fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: cover.file, to: target)
        records[name] = cover.record
    }

    func writePatch(_ path: String, _ data: Data) throws {
        try write("romfs/" + path, data)
    }

    func write(_ patch: [String:Data], media: [String:(URL,String)], romfs: Set<Data>,
               voices: Set<String> = [], check: () throws -> Void = {}) throws {
        let fm = FileManager.default
        for (path, data) in patch {
            try check()
            try writePatch(path, data)
        }
        for (path, (source, expected)) in media {
            try check()
            let name = "romfs/" + path
            try require(original[Data(name.utf8)] == nil && records[name] == nil && !romfs.contains(Data(path.utf8)),
                        "文件冲突 \(path)")
            let target = out.appendingPathComponent(name)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: target)
            if voices.contains(path) {
                let entry = try record(target.path)
                try require(entry["sha256"].text == expected, "文件回读不符 \(path)")
                records[name] = entry
            } else {
                let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize!
                records[name] = ["bytes": .int(size), "sha256": .string(expected)]
            }
        }
    }

    func localize(_ base: DeviceCatalog, product: Product, choices: [JSON], voices: [String]) throws {
        let inputs = base.inputs, romfs = base.romfs
        let parent = try product.doc["files"]
        let catalog = try JSON.array(product.songs).stored.fileRecord
        let merged = try parent.merging(payload).merging(["catalog/songs.json": catalog])
        let source = try product.doc.merging(["files": merged, "packs": .array(product.doc["packs"].items + choices)])
        let font = base.font.files.mapValues(\.fileRecord)
        let overlay = try localized("ensemble", source: source, active: product.rules, parent: sha256(source.stored), font: font)
        _ = try base.sprites.apply(out, rom: inputs.rom, jp: inputs.jp, sprites: inputs.sprites) { [self] archive in
            let path = "romfs/" + switchRoot + "2d/" + archive
            return !romfs.contains(Data(("rom_switch_cn/rom/2d/" + archive).utf8))
                && (records[path] != nil || original[Data(path.utf8)] != nil)
        }
        for (jp, cn) in spriteCopies { records[cn] = records[jp] }
        let changed = try base.font.files.filter { try original[Data($0.key.utf8)]?.matches(font[$0.key]!) != true }
        for path in try applyFont(changed, to: out) { records[path] = font[path] }
        // Reconstruct the logical payload in memory. Only the delta belongs on disk.
        let actual = try parent.merging(payload).merging([
            "catalog/songs.json": catalog, "rules/active.json": overlay.rules.stored.fileRecord,
        ])
        _ = try validateContents(overlay.doc, profile: profileHash, payload: actual,
                                 rules: overlay.rules, songs: product.songs, voices: voices)
    }

    func tables(_ identities: [SongIdentity], rows: [JSON], font: FontPlan) throws {
        let masks = try Dictionary(uniqueKeysWithValues: extraMasks(rows).pairs)
        var roster = "", glyphs = ""
        for song in identities {
            let mask = try masks[song.key]!.integer
            roster += "\(song.slot)\t\(song.key)\t\(song.revision)\t\(mask)\n"
        }
        for cell in font.cells { glyphs += "cell\t" + cell.map(String.init).joined(separator: "\t") + "\n" }
        for char in font.extra { glyphs += "extra\t" + String(char.unicodeScalars.first!.value, radix: 16) + "\n" }
        try write("tables/roster.tsv", Data(roster.utf8))
        try write("tables/font.tsv", Data(glyphs.utf8))
    }

    func finish(songs: [JSON]) throws -> String {
        let paths = try inventory(out.path)
        if let path = Set(paths).symmetricDifference(records.keys).first {
            throw ModKitError("文件回读不符 \(path)")
        }
        for path in paths {
            let size = try out.appendingPathComponent(path).resourceValues(forKeys: [.fileSizeKey]).fileSize
            try require(size == records[path]!["bytes"].integer, "文件回读不符 \(path)")
        }
        let doc: JSON = ["format": .string("pjdios-device-layer/1"), "base": .string(base),
                         "files": payload, "songs": .array(songs)]
        let path = out.appendingPathComponent("layer.json").path
        try doc.save(path)
        return try digest(path)
    }
}
