import Foundation

let presetTables = try! tables["preset"]
let fixedLab = try! packRules["LAB"].text
let voicePurpose = try! presetTables["PURPOSE"].text

package func bindMovieActor(_ data: Data, song: JSON) throws -> Data {
    let slot = try song["slot"].integer, actor = try movieActors[String(slot)].items
    let mapping = try moduleMapping[actor[1].text]!
    let prefix = try "pv_\(slot).performer.\(actor[2].integer)."
    let old = Data("\(prefix)pv_costume=\(mapping[0])".utf8)
    let lines = data.lines()
    try require(song["key"].text == actor[0].text && lines.contains(Data((prefix + "chara=" + actor[1].text).utf8))
                && lines.filter { $0 == old }.count == 1 && !lines.contains { $0.starts(with: (prefix + "costume=").utf8) },
                "unreviewed movie actor \(slot)")
    var result = data
    result.replaceSubrange(data.range(of: old)!, with: Data("\(prefix)pv_costume=\(mapping[1])".utf8))
    return result
}

package func updatePV(_ data: Data, entry: JSON) throws -> (Data, JSON) {
    let request = try entry.items
    let pv = try request[1].integer
    guard let pilot = try moduleTables["PILOT"].items.first(where: {
        try JSON.array(Array($0.items.prefix(3))).matches(entry)
    }) else { throw ModKitError("unknown PV\(pv) module entry") }
    let row = try pilot.items
    let role = try row[3].text, actor = try row[4].integer, ids = moduleMapping[role]!
    try require(sha256(data) == row[5].text, "stale PV\(pv) database")
    let prefix = "pv_\(pv).performer.\(actor)."
    var lines = data.lines(keepingEnds: true)
    let text = data.lines()
    try require(text.filter { $0 == Data("\(prefix)chara=\(role)".utf8) }.count == 1, "wrong PV actor for module")
    var modified = [JSON]()
    for field in ["costume","pv_costume"] {
        let key = prefix + field + "="
        let positions = text.indices.filter { text[$0].starts(with: key.utf8) }
        guard positions.count == 1 else { throw ModKitError("missing or ambiguous \(key)") }
        let i = positions[0]
        try require(text[i] == Data((key + String(ids[0])).utf8), "unexpected source costume")
        lines[i] = Data((key + String(ids[1])).utf8) + lines[i].dropFirst(text[i].count)
        modified.append(.int(i+1))
    }
    return (Data(lines.joined()), ["character": .string(role), "index": .int(actor), "old": .int(ids[0]), "new": .int(ids[1]),
                                   "originalModule": .int(ids[2]), "newModule": .int(ids[3]), "lines": .array(modified)])
}

package let baselineSelection: JSON = [
    "format": .string("a1-selection/1"), "target": jpTarget, "purpose": .string("baseline"), "packs": .array([]),
]

private struct FixedSelection {
    let choices: [JSON], purpose: String, assets: JSON?

    init(_ selection: JSON) throws {
        assets = selection.get("assets")
        var names: Set<String> = ["format","target","purpose","packs"]
        if assets?.truth == true { names.insert("assets") }
        try require(selection["format"].text == "a1-selection/1" && selection["target"].matches(jpTarget)
                    && Set(selection.pairs.map(\.0)) == names, "invalid selection")
        let packs = try selection["packs"].items
        purpose = try selection["purpose"].text
        try require(packs.isEmpty ? purpose == "baseline" : ["static-cover-test",fixedLab].contains(purpose),
                    "refuse empty, downgraded or unverified combination")
        let ids = try packs.map { try Data($0["id"].text.utf8) }
        let ordered = try packs.map { (try $0["slot"].integer, $0) }
        try require(Set(ids).count == packs.count && Set(ordered.map(\.0)).count == packs.count, "duplicate package or slot")
        choices = ordered.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

private struct FixedSongs {
    var parts = [Data](), rows = [JSON](), art = [CoverInput]()
    var media = [String:(URL,String)]()

    func rules(_ selection: FixedSelection) throws -> JSON {
        let needs = Set(try rows.flatMap { try $0.get("requires")?.strings ?? [] })
        try require(!needs.isEmpty == (selection.purpose == fixedLab), "wrong experimental capabilities")
        try require((selection.assets != nil) == needs.contains(moduleFeature), "Module must have one fixed asset pack")
        let rules = try packRules["RULES"].merging(["testBackground": .string(rows.isEmpty ? "none" : "static-cover")])
        if needs.isEmpty { return rules }
        return try rules.merging(["requires": .strings(needs.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }),
                                  "offlineTestOnly": .bool(true)])
    }
}

extension MergeInputs {
    package func buildFixed(_ selection: JSON, root: URL, out: URL) throws -> JSON {
        let fixed = try FixedSelection(selection)
        let songs = try fixedSongs(fixed, root: root)
        let rules = try songs.rules(fixed)
        let patch = try fixedPatch(songs, assets: fixed.assets)
        let output = out.appendingPathComponent("romfs")
        for (name, data) in patch { try data.writeFile(output.appendingPathComponent(name)) }
        for (name, (source, expected)) in songs.media {
            let file = output.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: file)
            try require(digest(file.path) == expected, "copy mismatch \(name)")
        }
        try JSON.array(songs.rows).save(out.appendingPathComponent("catalog/songs.json").path)
        try rules.save(out.appendingPathComponent("rules/active.json").path)
        var doc: JSON = try [
            "format": .string("a1-fixed/1"), "target": jpTarget, "dlc": .strings(dlcIDs), "profile": .string(digest(profile.path)),
            "base": .string(baseHash), "purpose": .string(fixed.purpose), "packs": .array(fixed.choices),
            "rules": .string(fingerprint(rules)), "files": payloadFiles(out.path),
        ]
        if let assets = fixed.assets { doc = try doc.merging(["assets": assets]) }
        try doc.save(out.appendingPathComponent("manifest.json").path)
        return try validateOutput(out, expected: nil, profile: profile)
    }

    private func fixedSongs(_ selection: FixedSelection, root: URL) throws -> FixedSongs {
        var songs = FixedSongs()
        if selection.choices.isEmpty { return songs }
        try validateBase()
        let reserved = try reservedIDs(rom, Array(dlc.values), display: String(describing: dlc))
        var thumbs = [Data:Data]()
        for choice in selection.choices {
            let id = try choice["id"].text, slot = try choice["slot"].integer
            try require(!reserved.contains(slot), "\(id): occupied JP slot \(slot)")
            let loaded = try loadPack(root, choice: choice)
            var song = loaded.catalog, part = loaded.part
            let key = try song["key"].text
            for (name, resource) in loaded.resources {
                try require(songs.media[name] == nil && !FileManager.default.fileExists(atPath: rom.appendingPathComponent(name).path),
                            "\(key): resource conflict")
                songs.media[name] = resource
            }
            if selection.assets != nil && movieActors.get(String(slot)) != nil {
                part = try bindMovieActor(part, song: song)
                let requires = try song.get("requires")?.strings ?? []
                song = try song.merging(["requires": .strings(requires + [movieCostume])])
            }
            songs.parts.append(part)
            songs.rows.append(song)
            let image = loaded.art
            if thumbs[image.thumbnail] == nil { thumbs[image.thumbnail] = image.thumbnail }
            songs.art.append((image.source, image.target, image.archive, thumbs[image.thumbnail]!))
        }
        return songs
    }

    private func fixedPatch(_ songs: FixedSongs, assets: JSON?) throws -> [String:Data] {
        var patch = try mergeCatalog(rom, Array(dlc.values), display: String(describing: dlc), db: songs.parts, includeList: true)
        if !songs.art.isEmpty {
            let graphics = try mergeArt(sprites, songs.art, jp: jp)
            try require(!graphics.isEmpty && graphics.allSatisfy {
                $0.0.wholeMatch(of: #/rom_switch\/rom\/2d\/spr_(?:db\.bin|sel_pv(?:[0-9]+(?:tmb)?|tmb)\.farc)/#) != nil
            }, "invalid art output")
            for (path, bytes) in graphics { patch[path] = bytes }
        }
        if let assets {
            let paired = try moduleAssets(modules, current: patch[spritePath]!, expected: assets.text)
            try require(Set(patch.keys).intersection(paired.keys) == [spritePath], "unplanned Module override")
            for (path, bytes) in paired { patch[path] = bytes }
        }
        return patch
    }
}
