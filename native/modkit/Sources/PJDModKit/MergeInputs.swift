import Foundation

let baseTables = try! tables["base"]
let adapters = try! tables["adapters"]
let moduleTables = try! tables["modules"]
let baseHash = try! baseTables["INDEX_HASH"].text
let profileHash = try! baseTables["PROFILE"].text
let dlcIDs = try! baseTables["DLC"].strings
let language = try! baseTables["LANGUAGE"].text
let spritePath = try! moduleTables["SPR"].text
let switchRoot = try! moduleTables["SW"].text
let albumPath = switchRoot + "2d/spr_sel_pvtmb.farc"
let spriteOwner = try! coverTables["SPRITES"]["dlc"].text
let spriteSource = try! coverTables["SPRITES"]["path"].text
let featureMods = try! adapters["MODS"]
let featureHooks = try! adapters["HOOKS"]
let featureConfig = try! adapters["CONFIG"]

extension JSON {
    func merging(_ updates: JSON) throws -> JSON {
        let additions = try updates.pairs
        let names = Set(additions.map { Data($0.0.utf8) })
        return try .object(pairs.filter { !names.contains(Data($0.0.utf8)) } + additions)
    }

    var isFalse: Bool {
        if case .bool(false) = self { return true }
        return false
    }

    var isTrue: Bool {
        if case .bool(true) = self { return true }
        return false
    }

    func matches(_ other: JSON) throws -> Bool {
        try canonical() == other.canonical()
    }

    var stored: Data {
        get throws { try canonical() + Data([10]) }
    }
}

extension Data {
    var fileRecord: JSON { ["bytes": .int(count), "sha256": .string(sha256(self))] }

    func writeFile(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(to: url)
    }
}

package struct MergeInputs {
    let rom: URL, dlc: [String:URL], jp: URL, index: URL
    package let profile: URL
    let modules: URL, preset: URL

    package init(_ request: JSON) throws {
        func path(_ key: String) throws -> URL { try URL(fileURLWithPath: request[key].text) }
        rom = try path("rom")
        dlc = try request["dlc"].fields.mapValues { URL(fileURLWithPath: $0) }
        jp = try path("jp")
        index = try path("index")
        profile = try path("profile")
        modules = try path("modules")
        preset = try path("preset")
    }

    var font: URL { rom.appendingPathComponent(String(fontPath.dropFirst(6))) }
    // The device base has no DLC folders. It keeps this file under rom.
    var sprites: URL { (dlc[spriteOwner] ?? rom).appendingPathComponent(spriteSource) }
}

private let resourcePath = #/rom_switch\/rom\/(?:sound\/song|movie|script)\/pv_([0-9]{3,4})(?:_[a-z0-9_]+)?\.(?:ogg|mp4|dsc)/#

func validateContents(_ doc: JSON, profile: String, payload: @autoclosure () throws -> JSON,
                      rules: @autoclosure () throws -> JSON, songs: @autoclosure () throws -> [JSON],
                      voices: [String] = []) throws -> JSON {
    try require(doc["format"].text == "a1-fixed/1" && doc["target"].matches(jpTarget)
                && doc["dlc"].strings == dlcIDs && doc["base"].text == baseHash, "target mismatch")
    try require(doc["profile"].text == profile, "stale game profile")
    let files = try doc["files"]
    try require(files.matches(payload()), "payload changed, missing or extra file")
    try require(doc["rules"].text == fingerprint(rules()), "rules changed")
    let rows = try songs()
    let packs = try doc["packs"].items
    try require(rows.count == packs.count && Set(rows.map { try $0["slot"].integer }).count == rows.count,
                "catalog size or slot conflict")
    let fromJP = try doc.get("extension")?.get("base")?.text == "jp"
    var accepted: Set<String> = ["rules/active.json", "catalog/songs.json"]
    if !rows.isEmpty || fromJP {
        accepted.formUnion([databasePath, listPath, spritePath, albumPath].map { "romfs/" + $0 })
    }
    for (pack, song) in zip(packs, rows) {
        let slot = try song["slot"].integer, number = String(format: "%03d", slot)
        try require(pack["slot"].integer == slot && song["key"].text.hasPrefix(pack["id"].text + "/pv-")
                    && songSlots.contains(slot), "pack identity mismatch")
        accepted.insert("romfs/\(switchRoot)2d/spr_sel_pv\(number).farc")
        for (_, value) in try song["resources"].pairs {
            let path = try value.text
            guard let m = path.wholeMatch(of: resourcePath), m.1 == number else {
                throw ModKitError("invalid resource path: \(path)")
            }
            accepted.insert("romfs/" + path)
        }
    }
    for name in voices {
        accepted.insert("romfs/\(switchRoot)sound/song/" + name)
    }
    if let apple = doc.get("apple") {
        try require((!rows.isEmpty || fromJP) && apple["language"].text == language
                    && apple["parent"].text.wholeMatch(of: #/[0-9a-f]{64}/#) != nil, "unrecognized localized overlay")
        if !fromJP || files.get(fontPath) != nil { accepted.insert(fontPath) }
        for (jp, cn) in spriteCopies {
            accepted.insert(cn)
            try require(files[cn].matches(files[jp]), "localized sprite differs: \(cn)")
        }
    }
    try require(Set(accepted.map { Data($0.utf8) }) == Set(files.pairs.map { Data($0.0.utf8) }),
                "unbound, executable or unlisted resource")
    return doc
}
