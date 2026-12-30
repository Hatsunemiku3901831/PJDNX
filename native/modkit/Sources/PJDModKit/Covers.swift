import Foundation

package typealias CoverInput = (source: Int, target: Int, archive: Data, thumbnail: Data)
package typealias CoverWriter = (Int, String, () throws -> Data) throws -> Void
private let sharedGroup = try! tables["thumbnail_group"].integer
private let artRoot = "rom_switch/rom/2d/"
private let spriteFile = artRoot + "spr_db.bin"
private let album = artRoot + "spr_sel_pvtmb.farc"

private func label(_ n: Int) -> String { String(format: "%03d", n) }

func coverPath(_ slot: Int) -> String { artRoot + "spr_sel_pv\(label(slot)).farc" }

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
    try Data(contentsOf: jp.appendingPathComponent("spr_sel_pvtmb.bin"))
}

package func mergeArt(_ sprites: URL, _ art: [CoverInput], jp: URL, write: CoverWriter,
                      step: (String, Int, Int) throws -> Void = { _,_,_ in }) throws -> [(String, Data)] {
    let raw = try Data(contentsOf: sprites)
    let thumb = try jpAtlas(jp)
    return try appendArt(SpriteDB(raw), thumb, art, write: write, step: step)
}

package func checkExtension(_ rom: URL, slots: [Int]) throws -> JSON {
    let db = try SpriteDB(Data(contentsOf: rom.appendingPathComponent(spriteFile)), wide: true)
    let atlas = try Atlas(farcUnpack(Data(contentsOf: rom.appendingPathComponent(album))).1)
    let pages = jpShape[0], oldCount = jpShape[1], base = jpSets
    try require(db.groups.count == base + slots.count && (slots.isEmpty ? atlas.nt == pages : atlas.nt > pages)
                && atlas.sprites.dropFirst(oldCount).elementsEqual(slots.map(label)), "扩展封面组、曲号或缩略图页数不符")
    let shift = 15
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

func appendArt(_ base: SpriteDB, _ thumb: Data, _ art: [CoverInput],
               write: CoverWriter, step: (String, Int, Int) throws -> Void = { _,_,_ in })
    throws -> [(String, Data)] {
    let shift = 15, capacity = wideCapacity
    let available = capacity - base.groups.count
    try require(!art.isEmpty, "未指定新增封面")
    try require(art.count <= available, "spr_db.bin 的组索引最多容纳 \(capacity) 组，已用 \(base.groups.count) 组，还可新增 \(available) 首，本批需要 \(art.count) 首")
    let oldRows = try wideRows(base.rows)
    var db = SpriteDB(base.groups, oldRows)
    try require(db.groups.count > sharedGroup && db.groups[sharedGroup].name == "SPR_SEL_PVTMB", "shared atlas index differs")
    var groupID = db.groups.map(\.id).max()! + 1
    guard let lastRow = db.rows.map(\.id).max() else { throw ModKitError("empty sprite rows") }
    var rowID = lastRow+1
    func add(_ name: String, _ info: Int) {
        db.rows.append(SpriteRow(rowID, name, info))
        rowID += 1
    }

    var groups = Set(db.groups.map(\.name)), filenames = Set(db.groups.map(\.file))
    var seen = Set<Int>(), thumbs = [(Int,Int,String)](), shared = [String: Data]()
    for (offset, item) in art.enumerated() {
        try step(DeviceText.covers, offset + 1, art.count)
        let (source, target, archive, thumbnail) = item
        try require((0...maxSourcePV).contains(source) && (0...9999).contains(target) && seen.insert(target).inserted,
                    "invalid or duplicate PV")
        let code = label(target), src = label(source)
        let cover = try Artwork(archive)
        let hash = sha256(thumbnail)
        if shared[hash] == nil {
            let (name, data) = try farcUnpack(thumbnail)
            try require(name == "spr_sel_pvtmb.bin", "unexpected PC thumbnail member")
            shared[hash] = data
        }
        thumbs.append((source, target, hash))
        try require(cover.member == "spr_sel_pv\(src).bin", "source archive member mismatch")
        let (textures, sprites) = try cover.coverNames()
        let group = "SPR_SEL_PV\(code)", filename = "spr_sel_pv\(code).bin"
        try require(groups.insert(group).inserted && filenames.insert(filename).inserted, "target sprite set exists")
        let index = db.groups.count
        db.groups.append(SpriteGroup(groupID,group,filename,index))
        groupID += 1
        for (i,name) in textures.enumerated() { add("SPRTEX_SEL_PV\(code)_\(name)", textureFlag | index << shift | i) }
        for (i,name) in sprites.enumerated() {
            let kind = name.dropFirst(5).prefix { !$0.isNumber }
            add("\(group)_SONG_\(kind)\(code)", index << shift | i)
        }
        try write(target, coverPath(target)) { try farcRename(archive, to: filename) }
    }
    let original = try Atlas(thumb)
    let atlas = try original.adding(thumbs, sources: shared, shape: jpShape)
    let count = try atlas.word(8)
    for page in original.nt..<count {
        add("SPRTEX_SEL_PVTMB_MERGE_D5COMP_\(page)", textureFlag | sharedGroup << shift | page)
    }
    for (i, entry) in thumbs.enumerated() { add("SPR_SEL_PVTMB_\(label(entry.1))", sharedGroup << shift | (original.ns+i)) }
    let thumbnails = try packThumbnails(atlas, songs: art.count)
    let encoded = try db.serialized()
    let check = try SpriteDB(encoded, wide: true)
    try require(Set(check.rows.map(\.info)).count == db.rows.count, "扩展精灵和纹理索引重复")
    try require(check.groups.starts(with: base.groups) && check.rows.starts(with: oldRows), "original records changed")
    try require(check == db, "sprite DB roundtrip differs")
    return [(album, thumbnails), (spriteFile, encoded)]
}

func packThumbnails(_ atlas: Data, songs: Int) throws -> Data {
    try require(atlas.count <= farcMemberLimit,
                "启用的歌有 \(songs) 首，选曲页的小图册放不下。停用或删掉一些包，再点“应用更改”")
    return try farcPack("spr_sel_pvtmb.bin", atlas)
}
