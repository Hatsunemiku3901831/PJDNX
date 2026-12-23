import Foundation

struct Product {
    let parent: URL?, rom: URL, assets: [String:Data]
    var doc: JSON, rules: JSON, songs: [JSON]
    var fromJP: Bool { parent == nil }
    var previews: Int { assets.isEmpty ? 0 : previewGroups.count }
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
    package func prepare(_ root: URL, selection: JSON, choices: [JSON], labels: [String:String]) throws -> JSON {
        let preset = try selection["preset"].text, bindings = try selection["moduleBindings"]
        var lock: JSON = try [
            "format": .string("pjdios-mods-selection/3"), "preset": .string(preset),
            "parent": .string(preset == "jp" ? baseHash : edenManifest),
            "features": .string(fingerprint(featureConfig)), "packs": .array(choices), "moduleBindings": bindings,
        ]
        if bindings.truth { lock = try lock.merging(["moduleAssets": .string(moduleLock)]) }
        var changes = [(String,JSON)]()
        for choice in choices {
            let id = try choice["id"].text
            let pack = try JSON.read(root.appendingPathComponent("ready/songs/\(id)/pack.json").path)
            let notes = try pack.pairs.filter { ["fieldChanges", "chartChanges"].contains($0.0) && $0.1.truth }
            if !notes.isEmpty { changes.append((id, .object(notes))) }
        }
        let frozen = root.appendingPathComponent("selection.json").path
        try lock.merging(["changes": .object(changes)]).save(frozen)
        if choices.isEmpty && preset == "eden144" { return [:] }
        return try merge(root, selection: JSON.read(frozen), labels: labels)
    }

    private func merge(_ root: URL, selection: JSON, labels: [String:String]) throws -> JSON {
        let choices = try selection["packs"].items, bindings = try selection["moduleBindings"]
        var product = try baseProduct(selection, bindings: bindings, labels: labels)
        // Every song in a Mac build is new to it, so collect still decodes all of their media.
        var sources = [String:URL]()
        for choice in choices { sources[try choice["id"].text] = root }
        let additions = try collect(root, product: &product, choices: choices, bindings: bindings, labels: labels,
                                    sources: sources)
        let wide = wideSprites(choices.count + product.previews, fromJP: product.fromJP)
        let patch = try mergedTables(product, additions, wide: wide)
        let mod = root.appendingPathComponent("MOD")
        try writeContent(mod, product: product, patch: patch, media: additions.media)
        try finishProduct(mod, product: &product, selection: selection, patch: patch, wide: wide)
        let manifest = try digest(mod.appendingPathComponent("manifest.json").path)
        _ = try validateOutput(mod, expected: manifest, profile: profile)
        _ = try checkExtension(mod.appendingPathComponent("romfs"), slots: additions.identities.map(\.slot),
                               wide: wide, fromJP: product.fromJP, previews: product.previews)
        return ["manifest": .string(manifest), "additions": .array(additions.identities.map(\.array)),
                "from_jp": .bool(product.fromJP), "previews": .int(product.previews)]
    }

    func baseProduct(_ selection: JSON, bindings: JSON, labels: [String:String]) throws -> Product {
        if try selection["preset"].text != "jp" {
            let doc = try validateOutput(preset, expected: edenManifest, profile: profile)
            return try Product(parent: preset, rom: preset.appendingPathComponent("romfs"), assets: [:], doc: doc,
                               rules: JSON.read(preset.appendingPathComponent("rules/active.json").path),
                               songs: JSON.read(preset.appendingPathComponent("catalog/songs.json").path).items)
        }
        var doc: JSON = try [
            "format": .string("a1-fixed/1"), "target": jpTarget, "dlc": .strings(dlcIDs),
            "profile": .string(digest(profile.path)), "base": .string(baseHash),
            "purpose": .string("jp-custom-songs"), "packs": .array([]), "files": [:],
        ]
        var assets = [String:Data]()
        if bindings.truth {
            let declaration = modules.appendingPathComponent("pack.json")
            if (try? declaration.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true {
                let (pid, refs) = try bindings.pairs[0], (key, ref) = try refs.pairs[0]
                throw try ModKitError("\(labels[pid]!) \(key) \(ref["character"].text) COS \(ref["source"].integer) 缺少 \(declaration.path)")
            }
            doc = try doc.merging(["moduleAssets": selection["moduleAssets"]])
            assets = try moduleAssets(modules, current: Data(contentsOf: rom.appendingPathComponent(spritePath)),
                                      expected: doc["moduleAssets"].text)
        }
        return try Product(parent: nil, rom: rom, assets: assets, doc: doc,
                           rules: packRules["RULES"].merging(["offlineTestOnly": .bool(true)]), songs: [])
    }

    func collect(_ root: URL, product: inout Product, choices: [JSON], bindings: JSON, labels: [String:String],
                 sources: [String:URL] = [:]) throws -> Additions {
        var known = [String:String](), additions = Additions()
        for row in product.songs {
            let identity = try SongIdentity(row)
            known[identity.revision] = identity.key
        }
        var available = try costumes(product.rom, assets: product.assets)
        for choice in choices {
            let pid = try choice["id"].text, refs = bindings.get(pid)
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
            if try row.get("requires")?.strings.contains(moduleFeature) == true {
                try require(refs != nil, "\(pid) 缺少绑定的衣装")
            }
            let identity = try SongIdentity(row)
            if let other = known[identity.revision] { throw ModKitError("\(pid) 与 \(other) 的谱面完全重复") }
            known[identity.revision] = identity.key
            try require(Set(additions.media.keys).isDisjoint(with: loaded.resources.keys), "\(pid) 资源重名")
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

    func mergedTables(_ product: Product, _ additions: Additions, wide: Bool) throws -> [String:Data] {
        let rom = product.rom, fields = additions.fields
        let current = try Data(contentsOf: rom.appendingPathComponent(databasePath))
        let gm = try Data(contentsOf: rom.appendingPathComponent(listPath))
        var patch = product.assets
        if additions.art.isEmpty {
            patch[spritePath] = try Data(contentsOf: rom.appendingPathComponent(spritePath))
            patch[albumPath] = try farcPack("spr_sel_pvtmb.bin", jpAtlas(jp))
        } else {
            let images = product.fromJP
                ? try mergeArt(rom, additions.art, jp: jp, wide: wide, spriteDB: product.assets[spritePath])
                : try extendArt(rom, additions.art, wide: wide)
            for (name, data) in images { patch[name] = data }
        }
        let db = additions.parts.isEmpty ? current : try extendPV(current, additions.parts)
        let list = fields.isEmpty ? gm : try appendList(gm, fields)
        let (matched, _) = try checkMenu(gm, list, additions: Set(fields.keys))
        if !fields.isEmpty { try verifyPV(current, db, fields) }
        for song in product.songs.suffix(additions.identities.count) {
            let slot = try song["slot"].integer
            try checkChartRows(fields[slot]!, matched[slot]!, song)
        }
        patch[databasePath] = db
        patch[listPath] = list
        return patch
    }

    func writeContent(_ mod: URL, product: Product, patch: [String:Data], media: [String:(URL,String)]) throws {
        let fm = FileManager.default
        if let parent = product.parent { try fm.copyItem(at: parent, to: mod) }
        let output = mod.appendingPathComponent("romfs")
        for (name, data) in patch { try data.writeFile(output.appendingPathComponent(name)) }
        for (name, (source, expected)) in media {
            let target = output.appendingPathComponent(name)
            try require(!fm.fileExists(atPath: target.path) && !fm.fileExists(atPath: rom.appendingPathComponent(name).path),
                        "文件冲突 \(name)")
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: target)
            try require(digest(target.path) == expected, "文件回读不符 \(name)")
        }
    }

    func finishProduct(_ mod: URL, product: inout Product, selection: JSON, patch: [String:Data], wide: Bool) throws {
        let choices = try selection["packs"]
        let ext: JSON = try ["base": selection["preset"], "parent": selection["parent"],
                             "selection": .string(fingerprint(choices)), "spriteSetBits": .int(wide ? 13 : 12),
                             "modulePreviews": .int(product.previews)]
        if product.fromJP {
            let required = Set(try product.songs.flatMap { try $0.get("requires")?.strings ?? [] })
            product.rules = try product.rules.merging(["requires": .strings(required.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })])
        }
        let manifest = mod.appendingPathComponent("manifest.json").path
        let active = mod.appendingPathComponent("rules/active.json").path
        try product.rules.save(active)
        try JSON.array(product.songs).save(mod.appendingPathComponent("catalog/songs.json").path)
        let files = try payloadFiles(mod.path)
        let mutable = Set(["catalog/songs.json"] + patch.keys.map { "romfs/" + $0 })
        let records = try Dictionary(uniqueKeysWithValues: files.pairs)
        for (name, original) in try product.doc["files"].pairs where !mutable.contains(name) {
            try require(records[name]?.matches(original) == true, "母版文件被意外修改 \(name)")
        }
        let doc = try product.doc.merging([
            "packs": .array(product.doc["packs"].items + choices.items), "extension": ext,
            "rules": .string(fingerprint(product.rules)), "files": files,
        ])
        try doc.save(manifest)
        let font = try chineseFont().plan(mod).files()
        let overlay = try localized("ensemble", source: doc, active: product.rules, parent: digest(manifest), font: font)
        try applySprites(mod, wide: wide, fromJP: product.fromJP)
        try applyFont(font, to: mod)
        try overlay.rules.save(active)
        try overlay.doc.save(manifest)
    }
}
