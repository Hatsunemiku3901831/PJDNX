import Foundation

private let lengthPrefix = Data("pv_list.data_list.length=".utf8)

private func menu(_ data: Data) throws -> (raw: Data, ids: Set<Int>, entries: [Int: SongFields]) {
    let raw = try unpackList(data), ids = try listIDs(raw)
    var entries = [Int:SongFields]()
    for line in raw.lines() where line.starts(with: "pv_list.".utf8) && !line.starts(with: lengthPrefix) {
        let tail = line.dropFirst(8)
        let dot = tail.firstIndex(of: 46)!, equal = tail.firstIndex(of: 61)!
        let key = String(decoding: line[(dot+1)..<equal], as: UTF8.self)
        entries[tail[..<dot].decimal!, default: [:]][key] = String(decoding: line[(equal+1)...], as: UTF8.self)
    }
    return (raw, ids, entries)
}

package func checkMenu(_ source: Data, _ output: Data, additions: Set<Int>) throws -> ([Int:SongFields], Int) {
    let old = try menu(source), new = try menu(output)
    try require(new.ids == old.ids.union(additions) && old.ids.isDisjoint(with: additions), "GM ID set changed")
    let original = old.raw.lines(keepingEnds: true).filter { !$0.starts(with: lengthPrefix) }
    let surviving = new.raw.lines(keepingEnds: true).filter { line in
        if line.starts(with: lengthPrefix) { return false }
        guard line.starts(with: "pv_list.".utf8), let slot = line.dropFirst(8).prefix(while: { $0 != 46 }).decimal else {
            return true
        }
        return slot < old.ids.count
    }
    try require(original == surviving, "GM original rows or order changed")
    var matched = [Int:SongFields]()
    for row in new.entries.values {
        let id = Int(row["id"]!)!
        if additions.contains(id) { matched[id] = row }
    }
    return (matched, old.ids.count)
}

package func checkChartRows(_ fields: SongFields, _ menu: SongFields, _ song: JSON) throws {
    var expected = Set<Data>()
    for difficulty in ["easy", "normal", "hard", "extreme", "encore"] {
        guard let count = Int(fields["difficulty.\(difficulty).length"] ?? "0"),
              Int(menu[difficulty + ".length"] ?? "") == max(1, count) else { throw ModKitError("GM size") }
        if count == 0 {
            try require(menu[difficulty + ".0.edition"] == "-1" && menu[difficulty + ".0.ver"] == "-1",
                        "inactive edition unexpectedly visible")
        }
        for i in 0..<max(0, count) {
            let key = "\(difficulty).\(i).", stem = "difficulty." + key
            guard let ref = fields[stem + "script_file_name"], let edition = fields[stem + "edition"],
                  let version = fields[stem + "version"], menu[key + "edition"] == edition, menu[key + "ver"] == version else {
                throw ModKitError("GM chart mismatch at \(key)")
            }
            guard let start = Int(menu[key + "st_year"] ?? ""), let end = Int(menu[key + "ed_year"] ?? ""),
                  start <= 2026 && 2026 <= end else { throw ModKitError("GM date gate") }
            expected.insert(Data(ref.utf8))
        }
    }
    let actual = try song["charts"].pairs.map { key, _ in
        let path = try song["resources"][key].text
        return Data(path.utf8.dropFirst(path.hasPrefix("rom_switch/") ? 11 : 0))
    }
    try require(expected == Set(actual), "GM/DSC reference mismatch")
}

func lookupPVKey(_ keys: [Data], _ key: Data) -> Bool {
    var low = 0, high = keys.count
    while low < high {
        let mid = (low + high) / 2
        if keys[mid].lexicographicallyPrecedes(key) { low = mid + 1 }
        else { high = mid }
    }
    return low < keys.count && keys[low] == key
}

func verifyPV(_ parent: Data, _ result: Data, _ fields: [Int:SongFields]) throws {
    let prefixes = Set(try fields.keys.map { try Data(pvName($0).utf8) })
    var added = Data(), retained = Data(), keys = [Data]()
    for line in result.lines(keepingEnds: true) {
        if line.starts(with: "pv_".utf8) { keys.append(line.prefix { $0 != 61 }) }
        if prefixes.contains(line.prefix { $0 != 46 }) { added.append(line) }
        else { retained.append(line) }
    }
    // The original has an empty reading. Only the new records use the pack grammar.
    try require(retained == parent, "PV 数据库回读不符，原始记录或新增曲目有变化")
    let songs = try parsePV(added, databasePath).songs
    try require(songs.keys == fields.keys && fields.allSatisfy { slot, song in
        try JSON.fields(song).matches(.fields(songs[slot]!))
    }, "PV 数据库回读不符，原始记录或新增曲目有变化")
    for slot in fields.keys.sorted() {
        let pv = try pvName(slot)
        for field in fields[slot]!.keys.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
            let key = Data("\(pv).\(field)".utf8)
            try require(lookupPVKey(keys, key), "PV 数据库索引无法定位 \(repr(key))")
        }
    }
}

package func extraMasks(_ rows: [JSON]) throws -> JSON {
    var masks = [(String, JSON)](), seen = Set<Data>()
    for row in rows {
        let key = try row["key"].text, charts = try row["charts"].pairs
        try require(seen.insert(Data(key.utf8)).inserted && !charts.isEmpty, "duplicate or empty chart entry: \(key)")
        var mask = 0
        for (_, chart) in charts where try chart["difficulty"].text == "extreme" {
            let ed = try chart["edition"]
            guard case .int(let n) = ed, (0...1).contains(n), mask & (1 << n) == 0 else {
                throw ModKitError("unknown or duplicate EX edition: \(key)/\(ed.pythonString)")
            }
            mask |= 1 << n
        }
        masks.append((key, .int(mask)))
    }
    return .object(masks)
}

package func scorePolicy(_ active: JSON, deployed: Bool = false) throws -> String {
    let hooks: JSON = deployed ? featureHooks : ["scoreHook": .bool(false)]
    try require(active["mode"].text == "standard" && active["autoplay"].isFalse
                && active["judgment"].text == "unchanged" && active["offlineTestOnly"].isTrue
                && hooks.pairs.allSatisfy { try active.get($0.0)?.matches($0.1) == true }, "unexpected product rules")
    return try fingerprint(adapters["PLAY"].merging(["main": adapters["MAIN_SHA"], "layout": featureConfig["scoreLayout"]]))
}

package struct SongIdentity: Equatable {
    package let slot: Int, key: String, revision: String
    package var array: JSON { .array([.int(slot), .string(key), .string(revision)]) }

    package init(_ row: JSON) throws {
        key = try row["key"].text
        try require(key.wholeMatch(of: #/[a-z0-9_-]+\/pv-[0-9]+/#) != nil, "invalid song identity: \(key)")
        let charts = try row["charts"].pairs.map { _, chart in
            try (chart["difficulty"].text, chart["edition"].integer, (chart.get("source") ?? chart["revision"]).text)
        }.sorted { a, b in
            if !a.0.utf8.elementsEqual(b.0.utf8) { return a.0.utf8.lexicographicallyPrecedes(b.0.utf8) }
            if a.1 != b.1 { return a.1 < b.1 }
            return a.2.utf8.lexicographicallyPrecedes(b.2.utf8)
        }
        revision = try fingerprint(.array(charts.map { .array([.string($0.0), .int($0.1), .string($0.2)]) }))
        slot = try row["slot"].integer
    }
}

package func deploymentCatalog(_ mod: URL, manifest: String, original: URL, index: URL, indexHash: String)
    throws -> (JSON, [SongIdentity], String) {
    let path = mod.appendingPathComponent("manifest.json").path
    let doc = try JSON.read(path)
    try require(digest(path) == manifest, "unexpected deployment manifest")
    let rules = try JSON.read(mod.appendingPathComponent("rules/active.json").path)
    let catalog = mod.appendingPathComponent("catalog/songs.json").path
    let rows = try JSON.read(catalog)
    try require(doc["files"]["catalog/songs.json"]["sha256"].text == digest(catalog)
                && doc["rules"].text == fingerprint(rules), "changed catalog or hooks")
    let songs = try rows.items.map(SongIdentity.init)
    let slots = Set(songs.map(\.slot))
    try require((!songs.isEmpty || (doc.get("extension")?.get("base")?.text == "jp" && doc["packs"].items.isEmpty))
                && slots.count == songs.count && Set(songs.map(\.key)).count == songs.count, "empty or duplicate song registration")
    try require(digest(index.path) == indexHash && digest(original.path) == JSON.read(index.path)["files"].items.first {
        try $0["path"].text == "game/romfs/" + listPath
    }?["sha256"].text, "JP selection table changed")
    let (_, count) = try checkMenu(Data(contentsOf: original), Data(contentsOf: mod.appendingPathComponent("romfs/" + listPath)),
                                   additions: slots)
    try require(count == 221, "wrong JP roster")
    return try (rows, songs, scorePolicy(rules, deployed: true))
}
