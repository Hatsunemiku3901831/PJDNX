import Foundation

private let jpArt = "rom_switch/rom/2d/"
private let cnArt = "rom_switch_cn/rom/2d/"
private let dbFile = "spr_db.bin"
private let thumbFile = "spr_sel_pvtmb.farc"
let localizedSprites = [dbFile, thumbFile].map { ("romfs/" + jpArt + $0, "romfs/" + cnArt + $0) }
let spriteCopies = localizedSprites
    + (try! coverTables["SPRITES"]["copies"].strings.map { ("romfs/" + jpArt + dbFile, "romfs/" + $0) })

struct SharedSprites {
    let databaseHash: String, archiveHash: String, atlasHash: String
    static let jp = try! SharedSprites(databaseHash: coverTables["DB_SHA"].text, archiveHash: baseTables["ARCHIVE_SHA"].text,
                                      atlasHash: coverTables["TMB_SHA"].text)

    func apply(_ mod: URL, rom: URL, jp: URL, sprites: URL, wide: Bool, fromJP: Bool,
               archiveAvailable: ((String) -> Bool)? = nil) throws -> [String] {
        let original = rom.appendingPathComponent(cnArt)
        let source = mod.appendingPathComponent("romfs/" + jpArt)
        let destination = mod.appendingPathComponent("romfs/" + cnArt)
        let fm = FileManager.default
        for (name, expected) in [(dbFile,databaseHash), (thumbFile,archiveHash)] {
            try require(digest(original.appendingPathComponent(name).path) == expected
                        && digest(rom.appendingPathComponent(jpArt + name).path) == expected,
                        "\(try! baseTables["VERSION"].text) shared sprite base differs: \(name)")
            try require(!fm.fileExists(atPath: destination.appendingPathComponent(name).path), "existing CN overlay: \(name)")
        }
        let old = try SpriteDB(Data(contentsOf: sprites))
        let db = try SpriteDB(Data(contentsOf: source.appendingPathComponent(dbFile)), wide: wide)
        let rows = wide ? try wideRows(old.rows) : old.rows
        try require(db.groups.starts(with: old.groups) && db.rows.starts(with: rows), "original CN sprite DB changed")
        let added = db.groups.dropFirst(old.groups.count)
        for group in added {
            let archive = ((group.file as NSString).deletingPathExtension as NSString).lastPathComponent + ".farc"
            let file = source.appendingPathComponent(archive)
            try require(archiveAvailable?(archive) ?? (!fm.fileExists(atPath: original.appendingPathComponent(archive).path)
                        && (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true),
                        "shadowed or missing sprite archive: \(archive)")
        }
        let labels = try thumbnailLabels(source, jp: jp, fromJP: fromJP)
        try require(added.map(\.name).filter { $0.hasPrefix("SPR_SEL_PV") } == labels.map { "SPR_SEL_PV" + $0 },
                    "cover and thumbnail order differs")
        let refs = Dictionary(uniqueKeysWithValues: db.rows.dropFirst(rows.count).map { ($0.name, $0.info) })
        let group = try tables["thumbnail_group"].integer
        for (i, label) in labels.enumerated() {
            try require(refs["SPR_SEL_PVTMB_" + label] == (group << (wide ? 15 : 16) | (i + jpShape[1])),
                        "thumbnail reference differs: \(label)")
        }
        for (name, copy) in spriteCopies {
            let data = try Data(contentsOf: mod.appendingPathComponent(name))
            let target = mod.appendingPathComponent(copy)
            try data.writeFile(target)
            try require(Data(contentsOf: target) == data, "CN sprite readback differs: \(copy)")
        }
        return spriteCopies.map(\.1)
    }

    private func thumbnailLabels(_ source: URL, jp: URL, fromJP: Bool) throws -> [String] {
        let raw = try Data(contentsOf: jp.appendingPathComponent("spr_sel_pvtmb.bin"))
        try require(sha256(raw) == atlasHash, "JP decoded shared atlas hash differs")
        let (name, merged) = try farcUnpack(Data(contentsOf: source.appendingPathComponent(thumbFile)))
        try require(name == "spr_sel_pvtmb.bin", "unexpected thumbnail member")
        let base = try Atlas(raw), atlas = try Atlas(merged)
        let shape = fromJP ? jpShape : edenShape
        let extra = max(0, atlas.ns - shape[1])
        let pages = shape[0] + (extra + tilesPerPage - 1) / tilesPerPage
        try require(pages <= atlas.nt && atlas.nt <= pages + (extra > 0 ? 1 : 0)
                    && (atlas.ns > jpShape[1] || (fromJP && merged == raw))
                    && atlas.blocks.prefix(jpShape[0]).elementsEqual(base.blocks)
                    && atlas.textures.prefix(jpShape[0]).elementsEqual(base.textures)
                    && atlas.sprites.prefix(jpShape[1]).elementsEqual(base.sprites), "original CN thumbnails changed")
        for (key, start, old, size) in [("mode",atlas.mode,base.mode,8), ("rect",atlas.rect,base.rect,40)] {
            let n = jpShape[1] * size
            try require(merged[start..<(start+n)] == raw[old..<(old+n)], "original CN thumbnail \(key) changed")
        }
        return Array(atlas.sprites.dropFirst(jpShape[1]))
    }
}

extension MergeInputs {
    @discardableResult
    package func applySprites(_ mod: URL, wide: Bool, fromJP: Bool) throws -> [String] {
        try SharedSprites.jp.apply(mod, rom: rom, jp: jp, sprites: sprites, wide: wide, fromJP: fromJP)
    }

    package func chineseFont() throws -> ChineseFont { try ChineseFont(source: font) }
}

package func localized(_ variant: String, source: JSON, active: JSON, parent: String, font: [String:Data])
    throws -> (rules: JSON, doc: JSON) {
    try require(active["mode"].text == "standard" && active["judgment"].text == "unchanged"
                && active["autoplay"].isFalse && active["scoreHook"].isFalse, "parent is not the fixed standard-mode test")
    var rules = try active.merging(["language": .string(language)])
    if variant == "ensemble" {
        let fromJP = try source.get("extension")?.get("base")?.text == "jp"
        try require((fromJP || active["requires"].strings.contains(longLyric)) && active["offlineTestOnly"].isTrue,
                    "wrong extension parent")
        rules = try rules.merging(featureHooks)
    }
    let files = try source["files"]
    var changes: [(String,JSON)] = [("rules/active.json", try rules.stored.fileRecord)]
    for (jp, cn) in spriteCopies { changes.append((cn, try files[jp])) }
    for (path, bytes) in font { changes.append((path, bytes.fileRecord)) }
    let apple: JSON = ["parent": .string(parent), "language": .string(language)]
    return try (rules, source.merging(["apple": apple, "rules": .string(fingerprint(rules)), "files": files.merging(.object(changes))]))
}
