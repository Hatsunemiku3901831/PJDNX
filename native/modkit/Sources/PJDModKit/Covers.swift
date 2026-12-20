import Foundation

package typealias CoverInput = (source: Int, target: Int, archive: Data, thumbnail: Data)
private let sharedGroup = try! tables["thumbnail_group"].integer
private let edenEntries = try! tables["eden_entries"].integer
private let artRoot = "rom_switch/rom/2d/"
private let spriteFile = artRoot + "spr_db.bin"
private let album = artRoot + "spr_sel_pvtmb.farc"

private func label(_ n: Int) -> String { String(format: "%03d", n) }

extension Artwork {
    func coverNames() throws -> ([String], [String]) {
        var names = textures.map(\.name)
        let formats = textures.map { $0.levels[0].format }, order = sprites.map { $0.bounds.texture }
        let sprites = sprites.map(\.name)
        if [["Texture #0","Texture #1"],["","Texture #1"],["",""]].contains(names) {
            try require(formats == [9,9] && order == [0,0,1], "unexpected PC cover texture order")
            names = ["MERGE_D5COMP_0","MERGE_D5COMP_1"]
        } else if names == ["MERGE_BC5COMP_0","MERGE_D5COMP_0"] {
            try require(formats == [2,6] && order == [1,1,0], "unexpected X cover texture order")
        } else {
            try require(names == ["MERGE_D5COMP_0","MERGE_D5COMP_1"] && sprites.count == 3, "unsupported cover layout")
        }
        let suffix = sprites[0].dropFirst(7)
        try require(suffix.wholeMatch(of: #/[0-9]{3,}/#) != nil &&
                    sprites == ["BG","JK","LOGO"].map { "SONG_" + $0 + suffix }, "unsupported cover sprite order")
        return (names, sprites)
    }
}

package func jpAtlas(_ jp: URL) throws -> Data {
    let bytes = try Data(contentsOf: jp.appendingPathComponent("spr_sel_pvtmb.bin"))
    try require(sha256(bytes) == coverTables["TMB_SHA"].text, "JP decoded shared atlas hash differs")
    return bytes
}

package func mergeArt(_ rom: URL, _ art: [CoverInput], jp: URL, wide: Bool = false,
                      spriteDB: Data? = nil) throws -> [(String, Data)] {
    let raw = try Data(contentsOf: rom.appendingPathComponent(spriteFile))
    try require(sha256(raw) == coverTables["DB_SHA"].text, "JP sprite DB hash differs")
    let thumb = try jpAtlas(jp)
    return try appendArt(SpriteDB(spriteDB ?? raw), thumb, art, jpShape, wide: wide)
}

package func artLimits(_ rom: URL, fromJP: Bool = false) throws -> (Set<Int>, Int) {
    let db = try SpriteDB(Data(contentsOf: rom.appendingPathComponent(spriteFile)))
    try require(db.groups.count == (fromJP ? jpSets : edenSets), "基础精灵组数有变化")
    var reserved = Set<Int>()
    for (names,prefix) in [(db.groups.map(\.name),"SPR_SEL_PV"),(db.rows.map(\.name),"SPR_SEL_PVTMB_")] {
        for name in names where name.hasPrefix(prefix) {
            if let number = Data(name.utf8.dropFirst(prefix.utf8.count)).decimal { reserved.insert(number) }
        }
    }
    return (reserved, wideCapacity - db.groups.count)
}

package func extendArt(_ rom: URL, _ art: [CoverInput]) throws -> [(String, Data)] {
    let db = try SpriteDB(Data(contentsOf: rom.appendingPathComponent(spriteFile)))
    try require(db.groups.count == edenSets && db.rows.count == edenEntries, "spr_db.bin 与 EDAN 144 首衣装母版布局不符")
    let (member, thumb) = try farcUnpack(Data(contentsOf: rom.appendingPathComponent(album)))
    try require(member == "spr_sel_pvtmb.bin", "EDAN 母版小图成员名不符：\(member)")
    return try appendArt(db, thumb, art, edenShape, wide: wideSprites(art.count))
}

package func checkExtension(_ rom: URL, slots: [Int], wide: Bool, fromJP: Bool = false, previews: Int = 0) throws -> JSON {
    let db = try SpriteDB(Data(contentsOf: rom.appendingPathComponent(spriteFile)), wide: wide)
    let atlas = try Atlas(farcUnpack(Data(contentsOf: rom.appendingPathComponent(album))).1)
    let shape = fromJP ? jpShape : edenShape
    let pages = shape[0], oldCount = shape[1], base = fromJP ? jpSets+previews : edenSets
    try require(db.groups.count == base + slots.count && (slots.isEmpty ? atlas.nt == pages : atlas.nt > pages)
                && atlas.sprites.dropFirst(oldCount).elementsEqual(slots.map(label)), "扩展封面组、曲号或缩略图页数不符")
    let shift = wide ? 15 : 16
    let refs = Dictionary(uniqueKeysWithValues: db.rows.map { ($0.name,$0.info) })
    try require(Set(refs.values).count == db.rows.count, "扩展表内存在重叠索引")
    for page in pages..<atlas.nt {
        try require(refs["SPRTEX_SEL_PVTMB_MERGE_D5COMP_\(page)"] == (textureFlag | sharedGroup << shift | page),
                    "缩略图第 \(page+1) 页纹理引用不符")
    }
    for (i, slot) in slots.enumerated() {
        let group = base+i, code = label(slot), name = "SPR_SEL_PV" + code
        let matches = ["BG","JK","LOGO"].enumerated().allSatisfy { j, kind in
            refs["\(name)_SONG_\(kind)\(code)"] == (group << shift | j)
        }
        try require(db.groups[group].name == name && matches, "PV\(code) 封面指向错误")
        let thumb = oldCount+i
        let page = try atlas.data.word(atlas.rect + 40*thumb)
        try require(refs["SPR_SEL_PVTMB_\(code)"] == (sharedGroup << shift | thumb)
                    && pages <= page && page < atlas.nt, "PV\(code) 缩略图页号错误")
    }
    return ["groups": .int(db.groups.count), "entries": .int(db.rows.count),
            "pages": .int(atlas.nt), "thumbnails": .int(atlas.ns)]
}

func appendArt(_ base: SpriteDB, _ thumb: Data, _ art: [CoverInput], _ shape: [Int], wide: Bool) throws -> [(String, Data)] {
    let shift = wide ? 15 : 16, capacity = wide ? wideCapacity : setCapacity
    let available = capacity - base.groups.count
    try require(!art.isEmpty, "未指定新增封面")
    try require(art.count <= available, "spr_db.bin 的组索引最多容纳 \(capacity) 组，已用 \(base.groups.count) 组，还可新增 \(available) 首，本批需要 \(art.count) 首")
    let oldRows = wide ? try wideRows(base.rows) : base.rows
    var db = SpriteDB(base.groups, oldRows)
    try require(db.groups.count > sharedGroup && db.groups[sharedGroup].name == "SPR_SEL_PVTMB", "shared atlas index differs")
    var groupID = db.groups.map(\.id).max()! + 1
    guard let lastRow = db.rows.map(\.id).max() else { throw ModKitError("empty sprite rows") }
    var rowID = lastRow+1
    func add(_ name: String, _ info: Int) {
        db.rows.append(SpriteRow(rowID, name, info))
        rowID += 1
    }

    var output = [(String, Data)](), seen = Set<Int>(), thumbs = [(Int,Int,String)](), shared = [String: Data]()
    for (source, target, archive, thumbnail) in art {
        try require((0...maxSourcePV).contains(source) && (0...9999).contains(target) && seen.insert(target).inserted,
                    "invalid or duplicate PV")
        let code = label(target), src = label(source)
        let (member, payload) = try farcUnpack(archive)
        let hash = sha256(thumbnail)
        if shared[hash] == nil {
            let (name, data) = try farcUnpack(thumbnail)
            try require(name == "spr_sel_pvtmb.bin", "unexpected PC thumbnail member")
            shared[hash] = data
        }
        thumbs.append((source, target, hash))
        try require(member == "spr_sel_pv\(src).bin", "source archive member mismatch")
        let (textures, sprites) = try Artwork(archive).coverNames()
        let group = "SPR_SEL_PV\(code)", filename = "spr_sel_pv\(code).bin"
        try require(db.groups.allSatisfy { $0.name != group && $0.file != filename }, "target sprite set exists")
        let index = db.groups.count
        db.groups.append(SpriteGroup(groupID,group,filename,index))
        groupID += 1
        for (i,name) in textures.enumerated() { add("SPRTEX_SEL_PV\(code)_\(name)", textureFlag | index << shift | i) }
        for (i,name) in sprites.enumerated() {
            let kind = name.dropFirst(5).prefix { !$0.isNumber }
            add("\(group)_SONG_\(kind)\(code)", index << shift | i)
        }
        output.append((artRoot+"spr_sel_pv\(code).farc", try farcPack(filename, payload)))
    }
    let original = try Atlas(thumb)
    let atlas = try original.adding(thumbs, sources: shared, shape: shape)
    let count = try atlas.word(8)
    for page in original.nt..<count {
        add("SPRTEX_SEL_PVTMB_MERGE_D5COMP_\(page)", textureFlag | sharedGroup << shift | page)
    }
    for (i, entry) in thumbs.enumerated() { add("SPR_SEL_PVTMB_\(label(entry.1))", sharedGroup << shift | (original.ns+i)) }
    output.append((album, try farcPack("spr_sel_pvtmb.bin", atlas)))
    let encoded = try db.serialized()
    let check = try SpriteDB(encoded, wide: wide)
    if wide { try require(Set(check.rows.map(\.info)).count == db.rows.count, "扩展精灵和纹理索引重复") }
    try require(check.groups.starts(with: base.groups) && check.rows.starts(with: oldRows), "original records changed")
    try require(check == db, "sprite DB roundtrip differs")
    output.append((spriteFile, encoded))
    return output
}
