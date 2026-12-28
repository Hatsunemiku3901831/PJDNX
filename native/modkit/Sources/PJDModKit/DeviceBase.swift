import Foundation

// Increment the suffix when base generation changes without a change to the tables.
public let baseKit = tablesDigest + "-2"
let baseManifest = try! baseTables["OVERLAY"].text
let edenLedger: [JSON] = Dictionary(grouping: edenRows, by: \.chart.id).map { id, rows in
    ["id": .string(id), "slot": .int(rows[0].slot)]
}

public struct DeviceBase {
    let doc: JSON
    let inputs: MergeInputs
    let files: URL

    package init(_ root: URL) throws {
        files = root.appendingPathComponent("files")
        doc = try JSON.read(root.appendingPathComponent("base.json").path)
        func path(_ name: String) -> JSON { .string(root.appendingPathComponent("files/" + name).path) }
        inputs = try MergeInputs(["rom": path("rom"), "jp": path("jp"), "profile": path("game.tsv"),
                                  "preset": path("preset"), "dlc": [:], "index": path("index"), "modules": path("modules")])
    }

    public static func isCurrent(_ home: DeviceHome, installed: [String]) -> Bool {
        guard let doc = try? JSON.read(home.base.appendingPathComponent("base.json").path),
              (try? doc["kit"].text) == baseKit, (try? doc["mounts"].strings) == installed,
              (try? doc["manifest"].text) == baseManifest else { return false }
        let mod = home.base.appendingPathComponent("MOD"), manifest = mod.appendingPathComponent("manifest.json")
        guard (try? digest(manifest.path)) == baseManifest,
              let files = try? JSON.read(manifest.path)["files"].pairs else { return false }
        return files.allSatisfy { name, row in
            let size = try? mod.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize
            return size == (try? row["bytes"].integer)
        }
    }

    public static func build(_ home: DeviceHome) throws {
        let root = home.base.appendingPathExtension("part"), files = root.appendingPathComponent("files")
        if exists(root) { try FileManager.default.removeItem(at: root) }
        let content = GameContent(home), rom = try content.volume("romfs")
        let dlc = try content.installed.filter { $0 != "romfs" }.map(content.volume)
        let game = MountedGame(volumes: [rom] + dlc)
        var records = [(String, JSON)]()
        func save(_ name: String, _ bytes: Data) throws {
            try bytes.writeFile(files.appendingPathComponent(name))
            records.append((name, bytes.fileRecord))
        }
        let shared = localizedSprites.flatMap { [$0.0, $0.1] } + [fontPath]
        for path in shared.map({ String($0.dropFirst(6)) }) + [databasePath, listPath] + costumeTables {
            try save("rom/" + path, rom.data(path))
        }
        let table = try gameSprites(rom.data(spritePath))
        if spriteSource != spritePath { try save("rom/" + spriteSource, table) }
        let atlas = try openSealed(rom.data(albumPath))
        try require(sha256(atlas) == coverTables["TMB_SHA"].text, "本体的封面小图集和登记的不一样")
        try save("jp/spr_sel_pvtmb.bin", atlas)
        let assets = try game.deviceAssets()
        try save("assets.json", assets.stored)
        let costumes = try deviceCostumes(assets, rom: files.appendingPathComponent("rom"))
        try save("scenes.json", game.deviceScenes().stored)
        try save("romfs.json", JSON.strings(rom.paths).stored)
        let manifest = try overlay(root.appendingPathComponent("MOD"), sprites: table)
        let folder = root.appendingPathComponent("without-11/romfs/rom_switch_dlc/dlc_patch/rom")
        let empty = folder.appendingPathComponent("dlc10_customize_item_info.txt")
        try Data("customize_item.length=0\r\n".utf8).writeFile(empty)
        try write(root, files: records, occupied: reservedSlots, ledger: edenLedger, mounts: content.installed,
                  manifest: manifest, costumes: costumes)
        // The running game can still be reading the previous overlay by path.
        _ = try FileManager.default.replaceItemAt(home.base, withItemAt: root)
        try keepOutOfBackups(home.base)
    }

    static func write(_ root: URL, files: [(String, JSON)], occupied: Set<Int>, ledger: [JSON],
                      mounts: [String], manifest: String, costumes: JSON) throws {
        let doc: JSON = try [
            "kit": .string(baseKit), "mounts": .strings(mounts),
            "manifest": .string(manifest), "files": .object(files),
            "occupied": .array(occupied.sorted().map(JSON.int)), "artSpace": .int(wideCapacity - jpSets),
            "ledger": ledgerRows(ledger), "costumes": costumes,
        ]
        try doc.save(root.appendingPathComponent("base.json").path)
    }

    package func allocate(ledger: [JSON], songs: [JSON]) throws -> JSON {
        var pending = [String:JSON]()
        for song in songs {
            let id = try song["id"].text
            pending[id] = try ["id": .string(id), "original": song["original"]]
        }
        let absent = try ledger.filter { try pending[$0["id"].text] == nil }
        var occupied = Set(try doc["occupied"].items.map { try $0.integer })
        occupied.formUnion(try absent.map { try $0["slot"].integer })
        let (rows, _, _) = try PJDModKit.allocate(pending, previous: ledger, occupied: occupied, artSpace: doc["artSpace"].integer)
        return try ["songs": .array(rows), "ledger": ledgerRows(absent + rows)]
    }
}

let costumeTables = [switchRoot + "chritm_prop.farc", "rom_ps4_patch/rom/chritm_prop.farc",
                     "rom_ps4_dlc/rom/mdata_chritm_prop.farc"]
private let reservedSlots = Set(try! baseTables["OCCUPIED"].items.map { try $0.integer })

// Replacing the rows in place keeps the table identical with or without the DLC.
private func gameSprites(_ game: Data) throws -> Data {
    var bytes = game
    let sets = try game.word(4), rows = try game.word(12)
    let names = try (0..<game.word(0)).flatMap { [sets + 16 * $0 + 4, sets + 16 * $0 + 8] }
        + (0..<game.word(8)).map { rows + 12 * $0 + 4 }
    for row in try coverTables["SPRITES"]["rows"].items {
        let fields = try row.items, entry = try rows + 12 * fields[0].integer, name = try fields[2].text
        let start = try bytes.word(entry + 4), old = try bytes.text(start)
        for field in names {
            let offset = try bytes.word(field)
            if offset > start { bytes.put(field, [offset + name.utf8.count - old.utf8.count]) }
        }
        bytes.put(entry, [try fields[1].integer])
        bytes.replaceSubrange(start..<(start + old.utf8.count), with: name.utf8)
    }
    try require(sha256(bytes) == coverTables["SPRITES"]["sha256"].text, "本体的精灵表和登记的不一样")
    return bytes
}

// The overlay needs a reproducible digest, so it contains no device-compressed assets.
func overlay(_ mod: URL, sprites: Data) throws -> String {
    let wide = try SpriteDB(sprites).wideSerialized()
    let primary = "romfs/" + spritePath
    for name in [primary] + spriteCopies.filter({ $0.0 == primary }).map(\.1) {
        try wide.writeFile(mod.appendingPathComponent(name))
    }
    let rules = try packRules["RULES"].merging(["offlineTestOnly": .bool(true), "requires": .array([]),
                                                "language": .string(language)]).merging(featureHooks)
    try rules.save(mod.appendingPathComponent("rules/active.json").path)
    try JSON.array([]).save(mod.appendingPathComponent("catalog/songs.json").path)
    let doc: JSON = try [
        "format": .string("a1-fixed/1"), "target": jpTarget, "dlc": .strings(dlcIDs), "profile": .string(profileHash),
        "base": .string(baseHash), "purpose": .string("jp-custom-songs"), "packs": .array([]),
        "extension": ["base": .string("jp"), "spriteSetBits": .int(13)],
        "rules": .string(fingerprint(rules)), "files": payloadFiles(mod.path),
    ]
    let manifest = mod.appendingPathComponent("manifest.json").path
    try doc.save(manifest)
    return try digest(manifest)
}

func ledgerRows(_ rows: [JSON]) throws -> JSON {
    let entries = try rows.map { try ($0["slot"].integer, $0["id"].text) }
    return .array(entries.sorted { $0.0 < $1.0 }.map { ["slot": .int($0.0), "id": .string($0.1)] })
}
