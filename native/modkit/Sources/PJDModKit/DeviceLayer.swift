import Foundation

extension DeviceBase {
    package func compose(_ root: URL, mod: URL, out: URL, choices: [JSON], bindings: JSON, labels: [String:String]) throws -> String {
        try DeviceCatalog(self, mod: mod).compose(root, out: out, choices: choices, bindings: bindings, labels: labels)
    }
}

// A whole import uses the same signed catalog for every trial.
struct DeviceCatalog {
    let inputs: MergeInputs
    let mod: URL
    let manifest: String
    let product: Product
    let romfs: Set<Data>
    let font: ChineseFont
    let sprites: SharedSprites
}

extension DeviceCatalog {
    init(_ base: DeviceBase, mod: URL) throws {
        let inputs = base.inputs, data = try Data(contentsOf: mod.appendingPathComponent("manifest.json"))
        let parent = try Product(parent: inputs.preset, rom: inputs.preset.appendingPathComponent("romfs"), assets: [:],
                                 doc: JSON.parse(data, name: "manifest.json"),
                                 rules: JSON.read(inputs.preset.appendingPathComponent("rules/active.json").path),
                                 songs: JSON.read(inputs.preset.appendingPathComponent("catalog/songs.json").path).items)
        try self.init(inputs: inputs, mod: mod, manifest: sha256(data), product: parent,
                      romfs: Set(base.doc["romfs"].strings.map { Data($0.utf8) }), font: inputs.chineseFont(), sprites: .jp)
    }

    func compose(_ root: URL, out: URL, choices: [JSON], bindings: JSON, labels: [String:String],
                 sources: [String:URL] = [:], missing: ([Unicode.Scalar]) -> Void = { _ in }) throws -> String {
        let layer = try DeviceLayer(out, base: manifest, files: product.doc["files"])
        var merged = product
        let sorted = try choices.sorted { try $0["slot"].integer < $1["slot"].integer }
        let additions = try inputs.collect(root, product: &merged, choices: sorted, bindings: bindings, labels: labels,
                                           sources: sources)
        let chart: (String) -> URL = { path in
            let name = "romfs/" + path
            return (layer.original[Data(name.utf8)] == nil ? out : mod).appendingPathComponent(name)
        }
        let plan: FontPlan
        if sorted.isEmpty {
            plan = try font.plan(inputs.preset, catalog: merged.songs, chartURL: chart, lenient: true)
        } else {
            let patch = try inputs.mergedTables(merged, additions, wide: true)
            try layer.write(patch, media: additions.media, romfs: romfs)
            plan = try font.plan(out, catalog: merged.songs, chartURL: chart, lenient: true)
            try layer.localize(self, product: merged, choices: sorted, font: plan)
            _ = try checkExtension(out.appendingPathComponent("romfs"), slots: additions.identities.map(\.slot), wide: true)
        }
        missing(plan.missing)
        try layer.tables(additions.identities, rows: Array(merged.songs.suffix(sorted.count)), font: plan)
        return try layer.finish()
    }
}

struct DeviceLayer {
    let out: URL, base: String
    let original: [Data:JSON]

    init(_ out: URL, base: String, files: JSON) throws {
        self.out = out
        self.base = base
        original = try Dictionary(uniqueKeysWithValues: files.pairs.map { (Data($0.0.utf8), $0.1) })
        try FileManager.default.createDirectory(at: out.appendingPathComponent("romfs"), withIntermediateDirectories: true)
    }

    func write(_ patch: [String:Data], media: [String:(URL,String)], romfs: Set<Data>) throws {
        let fm = FileManager.default
        for (path, data) in patch {
            let name = "romfs/" + path
            if try original[Data(name.utf8)]?.matches(data.fileRecord) != true {
                try data.writeFile(out.appendingPathComponent(name))
            }
        }
        for (path, (source, expected)) in media {
            let name = "romfs/" + path
            try require(original[Data(name.utf8)] == nil && patch[path] == nil && !romfs.contains(Data(path.utf8)),
                        "文件冲突 \(path)")
            let target = out.appendingPathComponent(name)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: target)
            try require(digest(target.path) == expected, "文件回读不符 \(path)")
        }
    }

    func localize(_ base: DeviceCatalog, product: Product, choices: [JSON], font: FontPlan) throws {
        let inputs = base.inputs, romfs = base.romfs
        let parent = try product.doc["files"]
        let catalog = try JSON.array(product.songs).stored.fileRecord
        let merged = try parent.merging(payloadFiles(out.path)).merging(["catalog/songs.json": catalog])
        let source = try product.doc.merging(["files": merged, "packs": .array(product.doc["packs"].items + choices)])
        let files = try font.files()
        let overlay = try localized("ensemble", source: source, active: product.rules, parent: sha256(source.stored), font: files)
        _ = try base.sprites.apply(out, rom: inputs.rom, jp: inputs.jp, sprites: inputs.sprites,
                                   wide: true, fromJP: false) { archive in
            let path = "romfs/" + switchRoot + "2d/" + archive
            return !romfs.contains(Data(("rom_switch_cn/rom/2d/" + archive).utf8)) && merged.get(path) != nil
        }
        let changed = try files.filter { try original[Data($0.key.utf8)]?.matches($0.value.fileRecord) != true }
        try applyFont(changed, to: out)
        // Reconstruct the logical payload in memory. Only the delta belongs on disk.
        let actual = try parent.merging(payloadFiles(out.path)).merging([
            "catalog/songs.json": catalog, "rules/active.json": overlay.rules.stored.fileRecord,
        ])
        _ = try validateContents(overlay.doc, profile: inputs.profile, payload: actual, rules: overlay.rules, songs: product.songs)
    }

    func tables(_ identities: [SongIdentity], rows: [JSON], font: FontPlan) throws {
        let masks = try extraMasks(rows)
        var roster = "", glyphs = ""
        for song in identities {
            let mask = try masks[song.key].integer
            roster += "\(song.slot)\t\(song.key)\t\(song.revision)\t\(mask)\n"
        }
        for cell in font.cells { glyphs += "cell\t" + cell.map(String.init).joined(separator: "\t") + "\n" }
        for char in font.extra { glyphs += "extra\t" + String(char.unicodeScalars.first!.value, radix: 16) + "\n" }
        try Data(roster.utf8).writeFile(out.appendingPathComponent("tables/roster.tsv"))
        try Data(glyphs.utf8).writeFile(out.appendingPathComponent("tables/font.tsv"))
    }

    func finish() throws -> String {
        let doc: JSON = try ["format": .string("pjdios-device-layer/1"), "base": .string(base),
                              "files": payloadFiles(out.path)]
        let path = out.appendingPathComponent("layer.json").path
        try doc.save(path)
        return try digest(path)
    }
}
