import Foundation

extension MergeInputs {
    package func deviceBase(_ out: URL, ledger: URL?, kit: String) throws {
        try validateBase()
        _ = try validateOutput(preset, expected: edenManifest, profile: profile)
        var occupied = try artLimits(rom, fromJP: true).0
        occupied.formUnion(try reservedIDs(rom, Array(dlc.values), display: String(describing: dlc)))
        occupied.formUnion(try edenPacks.map { try $0["slot"].integer })
        let plan = try ledger.map { try JSON.read($0.path) }
        let previous = plan?.get("previousSongs") ?? plan?.get("songs") ?? .array([])
        let assets = out.appendingPathComponent("files/assets.json")
        try deviceAssets().save(assets.path)
        let scenes = out.appendingPathComponent("files/scenes.json")
        try deviceScenes().save(scenes.path)
        let sources = deviceSources + [("assets.json", assets), ("scenes.json", scenes)]
        try DeviceBase.write(out, sources: sources, occupied: occupied,
                             romfs: inventory(rom.path), ledger: previous.items, kit: kit)
    }

    private var deviceSources: [(String, URL)] {
        let shared = localizedSprites.flatMap { [$0.0, $0.1] } + [fontPath]
        let original = shared.map { String($0.dropFirst(6)) }
            + ["rom_ps4_patch/rom/chritm_prop.farc", "rom_ps4_dlc/rom/mdata_chritm_prop.farc"]
        let tables = [databasePath, listPath, spritePath, albumPath, switchRoot + "chritm_prop.farc"]
        let parent = ["rules/active.json", "catalog/songs.json"] + tables.map { "romfs/" + $0 }
        var sources = original.map { ("rom/" + $0, rom.appendingPathComponent($0)) }
        if !original.contains(spriteSource) { sources.append(("rom/" + spriteSource, sprites)) }
        sources += parent.map { ("preset/" + $0, preset.appendingPathComponent($0)) }
        sources.append(("jp/spr_sel_pvtmb.bin", jp.appendingPathComponent("spr_sel_pvtmb.bin")))
        sources.append(("game.tsv", profile))
        return sources
    }
}

package struct DeviceBase {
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

    static func write(_ root: URL, sources: [(String, URL)], occupied: Set<Int>, romfs: [String],
                      ledger: [JSON], kit: String) throws {
        let files = root.appendingPathComponent("files")
        var records = [(String, JSON)]()
        for (name, source) in sources {
            let bytes = try Data(contentsOf: source)
            try bytes.writeFile(files.appendingPathComponent(name))
            records.append((name, bytes.fileRecord))
        }
        let doc: JSON = try [
            "format": .string("pjdios-device-base/1"), "base": .string(baseHash), "preset": .string(edenManifest),
            "files": .object(records), "occupied": .array(occupied.sorted().map(JSON.int)),
            "artSpace": .int(wideCapacity - edenSets), "romfs": .strings(romfs),
            "ledger": ledgerRows(ledger), "kit": .string(kit),
        ]
        try doc.save(root.appendingPathComponent("base.json").path)
    }

    package func allocate(ledger: [JSON], songs: [JSON]) throws -> JSON {
        var pending = [String:JSON]()
        for song in songs {
            let id = try song["id"].text
            pending[id] = try ["id": .string(id), "original": song["original"]]
        }
        let taken = Set(try edenPacks.map { try $0["id"].text })
        let conflicts = pending.keys.filter(taken.contains).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        try require(conflicts.isEmpty, "与 Eden 预设曲包身份冲突：\(JSON.strings(conflicts).pythonString)")
        let absent = try ledger.filter { try pending[$0["id"].text] == nil }
        var occupied = Set(try doc["occupied"].items.map { try $0.integer })
        occupied.formUnion(try absent.map { try $0["slot"].integer })
        let (rows, _, _) = try PJDModKit.allocate(pending, previous: ledger, occupied: occupied, artSpace: doc["artSpace"].integer)
        return try ["songs": .array(rows), "ledger": ledgerRows(absent + rows)]
    }
}

func ledgerRows(_ rows: [JSON]) throws -> JSON {
    let entries = try rows.map { try ($0["slot"].integer, $0["id"].text) }
    return .array(entries.sorted { $0.0 < $1.0 }.map { ["slot": .int($0.0), "id": .string($0.1)] })
}
