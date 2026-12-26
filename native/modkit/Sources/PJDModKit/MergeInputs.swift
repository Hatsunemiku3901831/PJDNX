import Foundation

let baseTables = try! tables["base"]
let adapters = try! tables["adapters"]
let moduleTables = try! tables["modules"]
let baseHash = try! baseTables["INDEX_HASH"].text
let profileHash = try! baseTables["PROFILE"].text
let edenManifest = try! baseTables["MANIFEST"].text
let dlcIDs = try! baseTables["DLC"].strings
let language = try! baseTables["LANGUAGE"].text
let spritePath = try! moduleTables["SPR"].text
let switchRoot = try! moduleTables["SW"].text
let albumPath = switchRoot + "2d/spr_sel_pvtmb.farc"
let spriteOwner = try! coverTables["SPRITES"]["dlc"].text
let spriteSource = try! coverTables["SPRITES"]["path"].text
let previewGroups = try! moduleTables["PREVIEWS"].items.map { try $0.strings }
let moduleFiles = Set(try! moduleTables["NEW_FILES"].strings)
let moduleLock = try! moduleTables["TRIO_LOCK"].text
let moduleFeature = try! moduleTables["MODULE"].text
let movieCostume = try! moduleTables["MOVIE_COSTUME"].text
let movieActors = try! moduleTables["MOVIE_ACTORS"]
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
    var originalMenu: URL { rom.appendingPathComponent(listPath) }

    package func readDeployment(_ mod: URL, manifest: String) throws -> (JSON, [SongIdentity], String) {
        try deploymentCatalog(mod, manifest: manifest, original: originalMenu, index: index, indexHash: baseHash)
    }

    package func validateBase() throws {
        try require(digest(index.path) == baseHash, "unrecognized baseline")
        let expected = try JSON.read(index.path)
        try require(Set(expected["dlc"].strings) == Set(dlc.keys) && Set(dlc.keys) == Set(dlcIDs), "DLC identity")
        let motionFile = rom.appendingPathComponent(switchRoot + "rob/mot_db.farc")
        let archive = try readFarc(Data(contentsOf: motionFile), members: ["mot_db.bin"])
        guard let motion = archive.first(where: { $0.0 == "mot_db.bin" })?.1 else {
            throw ModKitError("missing mot_db.bin")
        }
        try require(sha256(motion) == baseTables["MOTION"].text && motion.range(of: Data("CMN_MRA00_13_01\0".utf8)) != nil,
                    "unverified JP motion")
        let files = try expected["files"].items.map { try ($0["path"].text, $0["sha256"].text) }
        var content = Set<Data>()
        for (id, root) in dlc {
            for name in try inventory(root.path) { content.insert(Data("\(id)/romfs/\(name)".utf8)) }
        }
        try require(content == Set(files.filter { $0.0.hasPrefix("dlc/") }.map { Data($0.0.utf8.dropFirst(4)) }),
                    "DLC content mismatch")
        let paths = Set(files.filter { $0.0.hasPrefix("game/romfs/") }.map { Data($0.0.utf8.dropFirst(11)) })
        try require(Set(inventory(rom.path).map { Data($0.utf8) }) == paths, "RomFS path mismatch")
        let pinned = ["pv_db.txt", "pv_field.txt", "pv_db_switch.txt", "/spr_db.bin", "/mot_db.farc",
                      "chritm_prop.farc", "/gm_pv_list_tbl.farc"]
        for (name, sha) in files where pinned.contains(where: name.hasSuffix) {
            let path: URL
            if name.hasPrefix("game/romfs/") {
                path = rom.appendingPathComponent(String(name.dropFirst(11)))
            } else {
                let parts = name.split(separator: "/", maxSplits: 3)
                guard parts.count == 4, let root = dlc[String(parts[1])] else { throw ModKitError("未挂载 \(name)，请运行 tools/import_inputs.py") }
                path = root.appendingPathComponent(String(parts[3]))
            }
            try require(digest(path.path) == sha, "changed baseline table \(name)")
        }
    }
}

package func validateOutput(_ root: URL, expected: String?, profile: URL) throws -> JSON {
    let manifest = root.appendingPathComponent("manifest.json").path
    try checkPlain(manifest)
    if let expected, !expected.isEmpty { try require(digest(manifest) == expected, "manifest changed since build") }
    let doc = try JSON.read(manifest)
    return try validateContents(doc, profile: digest(profile.path), payload: payloadFiles(root.path),
                                rules: JSON.read(root.appendingPathComponent("rules/active.json").path),
                                songs: JSON.read(root.appendingPathComponent("catalog/songs.json").path).items)
}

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
                    && (1...999).contains(slot), "pack identity mismatch")
        accepted.insert("romfs/\(switchRoot)2d/spr_sel_pv\(number).farc")
        for (_, value) in try song["resources"].pairs {
            let path = try value.text
            guard let m = path.wholeMatch(of: #/rom_switch\/rom\/(?:sound\/song|movie|script)\/pv_([0-9]{3})(?:_[a-z0-9_]+)?\.(?:ogg|mp4|dsc)/#),
                  m.1 == number else { throw ModKitError("invalid resource path: \(path)") }
            accepted.insert("romfs/" + path)
        }
    }
    for name in voices {
        accepted.insert("romfs/\(switchRoot)sound/song/" + name)
    }
    if try doc["purpose"].text == "static-cover-core-audio-test" {
        try require(doc["coreAudio"]["target"].matches(jpTarget), "alternate track target mismatch")
        for item in try voiceFiles(doc.get("assets") != nil) {
            accepted.insert(try "romfs/\(switchRoot)sound/song/" + item.items[1].text)
        }
    }
    if let lock = doc.get("moduleAssets") {
        try require(lock.text == moduleLock && fromJP && doc["extension"]["modulePreviews"].integer == previewGroups.count
                    && rows.contains { $0.get("moduleBindings")?.truth == true }, "unbound JP module assets")
        accepted.formUnion(moduleFiles.map { "romfs/" + $0 })
    }
    if let lock = doc.get("assets") {
        var pairs = Set<Data>(), actors = [String:String]()
        for row in rows {
            let required = try row.get("requires")?.strings ?? []
            if required.contains(moduleFeature) {
                pairs.insert(try JSON.array([row["key"], row["slot"]]).canonical())
            }
            if required.contains(movieCostume) { actors[try row["slot"].pythonString] = try row["key"].text }
        }
        try require(pairs == Set(moduleTables["PILOT_KEYS"].items.map { try $0.canonical() })
                    && lock.text.wholeMatch(of: #/[0-9a-f]{64}/#) != nil, "unbound module assets")
        try require(actors == Dictionary(uniqueKeysWithValues: movieActors.pairs.map { ($0.0, try $0.1.items[0].text) }),
                    "unbound movie costume")
        accepted.formUnion(moduleFiles.map { "romfs/" + $0 })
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
