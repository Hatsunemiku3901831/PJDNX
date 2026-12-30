import Foundation

struct Product {
    let rom: URL
    var doc: JSON, rules: JSON, songs: [JSON]
}

struct Additions {
    var identities = [SongIdentity](), parts = [Data](), art = [CoverInput]()
    var fields = [Int:SongFields](), media = [String:(URL,String)]()
    var shared = [Data:Data]()

    mutating func append(_ loaded: LoadedPack, song: SongFields, identity: SongIdentity) {
        identities.append(identity)
        fields[identity.slot] = song
        parts.append(loaded.part)
        let image = loaded.art
        if shared[image.thumbnail] == nil { shared[image.thumbnail] = image.thumbnail }
        art.append((image.source, image.target, image.archive, shared[image.thumbnail]!))
        media.merge(loaded.resources) { current, _ in current }
    }
}

extension MergeInputs {
    func collect(_ root: URL, product: inout Product, choices: [JSON], bindings: [String:JSON], labels: [String:String],
                 sources: [String:URL] = [:],
                 step: (String, Int, Int) throws -> Void = { _,_,_ in }) throws -> Additions {
        var known = [String:String](), additions = Additions()
        for row in product.songs {
            let identity = try SongIdentity(row)
            known[identity.revision] = identity.key
        }
        var available = try costumes(product.rom)
        for (index, choice) in choices.enumerated() {
            try step(DeviceText.reading, index + 1, choices.count)
            let pid = try choice["id"].text, refs = bindings[pid]
            let loaded: LoadedPack
            do {
                // verifyMedia's AVFoundation objects are autoreleased and keep the movie open; drain them per song.
                // Songs already in the library had their media verified on import; declarations still hashes every file.
                loaded = try autoreleasepool {
                    try loadPack(sources[pid] ?? root, choice: choice, bindings: refs?.costumes ?? [:], checkMedia: sources[pid] != nil)
                }
            } catch {
                let reason = (error as? ModKitError)?.message ?? error.localizedDescription
                throw ModKitError("歌曲 \(pid) 校验失败，\(reason)")
            }
            var row = loaded.catalog
            let identity = try SongIdentity(row)
            if let other = known[identity.revision] { throw ModKitError("\(pid) 与 \(other) 的谱面完全重复") }
            known[identity.revision] = identity.key
            try require(loaded.resources.keys.allSatisfy { additions.media[$0] == nil }, "\(pid) 资源重名")
            let parsed = try parsePV(loaded.part, pid)
            let song = parsed.songs[identity.slot]!
            if let refs {
                row = try row.merging(["moduleBindings": refs])
                for (key, ref) in try refs.pairs {
                    let actor = key[..<key.lastIndex(of: ".")!] + ".chara"
                    try require(song[key] == ref["costume"].pythonString && song[String(actor)] == ref["character"].text,
                                "\(pid) 衣装回读不符 \(key)")
                    if ref.get("package") != nil {
                        try available[ref["character"].text, default: []].insert(ref["costume"].integer)
                    }
                }
            }
            for field in parsed.rows where field.key.hasSuffix(".pv_costume") {
                let role = song[String(field.key.dropLast("pv_costume".count)) + "chara"] ?? "None"
                guard let number = decimalCostume(field.value), available[role]?.contains(number) == true else {
                    throw ModKitError("\(labels[pid]!) 缺少角色衣装 \(role) COS \(field.value)，请核对 \(field.key)")
                }
            }
            product.songs.append(row)
            additions.append(loaded, song: song, identity: identity)
        }
        return additions
    }

    func mergedTables(_ product: Product, _ additions: Additions, write: (String, Data) throws -> Void,
                      step: (String, Int, Int) throws -> Void = { _,_,_ in }) throws -> [String:Data] {
        let rom = product.rom, fields = additions.fields
        let current = try Data(contentsOf: rom.appendingPathComponent(databasePath))
        let gm = try Data(contentsOf: rom.appendingPathComponent(listPath))
        var patch = [String:Data]()
        if additions.art.isEmpty {
            patch[spritePath] = try Data(contentsOf: sprites)
            patch[albumPath] = try farcPack("spr_sel_pvtmb.bin", jpAtlas(jp))
        } else {
            let images = try mergeArt(sprites, additions.art, jp: jp, write: write, step: step)
            for (name, data) in images { patch[name] = data }
        }
        let db = additions.parts.isEmpty ? current : try extendPV(current, additions.parts)
        if !fields.isEmpty { try verifyPV(current, db, fields) }
        let listed = fields.filter { listedSlots.contains($0.key) }
        var list = gm
        if !listed.isEmpty {
            list = try appendList(gm, listed)
            let (matched, _) = try checkMenu(gm, list, additions: Set(listed.keys))
            for song in product.songs.suffix(additions.identities.count) {
                let slot = try song["slot"].integer
                if let row = listed[slot] { try checkChartRows(row, matched[slot]!, song) }
            }
        }
        patch[databasePath] = db
        patch[listPath] = list
        return patch
    }
}
