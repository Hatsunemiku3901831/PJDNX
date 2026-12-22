import Foundation

let maxSourcePV = try! featureMods["SongIDPatch"]["maxSourcePV"].integer
private let reservedSlots = Set(try! featureConfig["reservedSlots"].items.map { try $0.integer })
let edenPacks = try! baseTables["EDEN"].items

func folders(_ root: URL) throws -> [URL] {
    try checkPlain(root.path)
    if ["config.toml", "pack.json"].contains(where: {
        (try? root.appendingPathComponent($0).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }) { return [root] }
    var results = [URL]()
    let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
    for name in names.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) where name != "__MACOSX" && !name.hasPrefix(".") {
        let sub = root.appendingPathComponent(name)
        var directory: ObjCBool = false
        if FileManager.default.fileExists(atPath: sub.path, isDirectory: &directory), directory.boolValue {
            results += try folders(sub)
        }
    }
    return results
}

func inspectFolder(_ folder: URL, declaration: JSON? = nil) throws -> [JSON] {
    let names = Set(try inventory(folder.path))
    if !names.contains("pack.json") {
        return try discoverSongs(folder).map { ["pid": .string($0.pid), "pv": .int($0.pv), "song": .fields($0.song)] }
    }
    try require(!names.contains("config.toml"), "同一目录混放了 DML 和 A1 包")
    let docs = try JSON.object(["pack.json", "songs.json", "files.json"].map {
        if $0 == "pack.json", let declaration { return ($0, declaration) }
        return ($0, try JSON.read(folder.appendingPathComponent($0).path))
    })
    let pack = try docs["pack.json"], rows = try docs["songs.json"].items, pid = try pack["id"].text
    try require(pack["format"].text == "a1-song-pack/1" && rows.count == 1
                && pid.wholeMatch(of: #/[a-z][a-z0-9_-]{0,62}/#) != nil, "需要单曲 a1-song-pack/1 格式和有效包名")
    let pv = try rows[0]["original"], database = try rows[0]["resources"]["db"]
    try require(safeFile(database) == "database", "\(pid): invalid database")
    let parsed = try parsePV(Data(contentsOf: folder.appendingPathComponent(database.text)), pid)
    guard let song = try parsed.songs[pv.integer] else { throw ModKitError("\(pid): missing PV\(pv.pythonString)") }
    return try [["pid": .string(pid), "pv": pv, "song": .fields(song), "lock": .string(fingerprint(docs))]]
}

package func discoverPackages(_ entries: [(String,URL)]) throws -> [JSON] {
    var pending = [JSON](), previous = [String:String]()
    for (title, root) in entries {
        let packages = try folders(root)
        if packages.isEmpty {
            let dlls = FileManager.default.enumerator(atPath: root.path)!.compactMap { entry -> String? in
                let name = (entry as! NSString).lastPathComponent
                return name.lowercased().hasSuffix(".dll") ? name : nil
            }
            if !dlls.isEmpty { throw try ModKitError(dllMessage(dlls, title)) }
            throw ModKitError("\(title) 中找不到 config.toml 或 pack.json")
        }
        for folder in packages {
            let label = title + folder.path.dropFirst(root.path.count)
            let songs: [JSON]
            do {
                songs = try inspectFolder(folder)
                try require(!songs.isEmpty, "歌曲包没有可导入的歌曲")
            } catch {
                let reason = (error as? ModKitError)?.message ?? error.localizedDescription
                throw ModKitError("\(label) 无法读取歌曲包，\(reason)")
            }
            for song in songs {
                let pv = try song["pv"], id = try song["pid"].text
                guard case .int(let n) = pv, n > 0 && n <= maxSourcePV else {
                    throw ModKitError("\(label) 封面编号无效 PV\(pv.pythonString)")
                }
                if let first = previous[id] { throw ModKitError("同一歌曲重复放入 \(first) 与 \(label)，PV\(n)") }
                previous[id] = label
                pending.append(try song.merging(["label": .string(String(label)), "folder": .string(folder.path)]))
            }
        }
    }
    return pending
}

package func convertReady(_ folder: URL, pid: String, root: URL, slot: Int, lock: String) throws -> JSON {
    let target = root.appendingPathComponent("ready/songs/" + pid)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    let files = FileManager.default.enumerator(atPath: folder.path)!
    for case let path as String in files {
        let name = (path as NSString).lastPathComponent
        let source = folder.appendingPathComponent(path)
        let directory = try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        if name == ".DS_Store" || name.hasPrefix("._") {
            if directory { files.skipDescendants() }
            continue
        }
        let dest = target.appendingPathComponent(path)
        if directory {
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
        } else {
            try FileManager.default.copyItem(at: source, to: dest)
        }
    }
    return ["id": .string(pid), "slot": .int(slot), "lock": .string(lock)]
}

package func songPlan(_ pending: [(String,JSON)], previous: [JSON], preset: String, occupied: Set<Int>, artSpace: Int)
    throws -> (plan: JSON, notices: [String]) {
    let fromJP = preset == "jp"
    var used = occupied, space = artSpace
    if !fromJP {
        let taken = Set(try edenPacks.map { try $0["id"].text })
        let conflicts = pending.map(\.0).filter(taken.contains).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        try require(conflicts.isEmpty, "与 Eden 预设曲包身份冲突：\(JSON.strings(conflicts).pythonString)")
        used.formUnion(try edenPacks.map { try $0["slot"].integer })
        space = wideCapacity - edenSets
    }
    var bindings = [(String,JSON)](), songs = [String:JSON]()
    for (id, item) in pending {
        let label = try item["label"].text, pv = try item["pv"].integer
        let fields = try item["song"].pairs.map { ($0.0, try $0.1.text) }
        let refs = try costumeBindings(fields, source: "\(label) PV\(pv)")
        if refs.truth { bindings.append((id, refs)) }
        songs[id] = ["id": .string(id), "original": .int(pv), "source": .string(label)]
    }
    let previews = fromJP && !bindings.isEmpty ? previewGroups.count : 0
    let bits = wideSprites(songs.count + previews, fromJP: fromJP) ? 13 : 12
    let (rows, capacity, notices) = try allocate(songs, previous: previous, occupied: used, artSpace: space - previews)
    var plan: JSON = [
        "format": .string("pjdios-mods-plan/3"), "preset": .string(preset),
        "parent": .string(fromJP ? baseHash : edenManifest), "capacity": .int(capacity), "spriteSetBits": .int(bits),
        "songs": .array(rows), "moduleBindings": .object(bindings), "functionMods": featureMods,
    ]
    if songs.isEmpty && fromJP {
        plan = try plan.merging(["customSongs": .int(0), "previousSongs": .array(previous)])
    }
    return (plan, notices)
}

func allocate(_ songs: [String:JSON], previous: [JSON], occupied: Set<Int>, artSpace: Int)
    throws -> ([JSON], Int, [String]) {
    var used = occupied.union(reservedSlots), prior = [String:JSON]()
    for row in previous { prior[try row["id"].text] = try row["slot"] }
    let capacity = min(artSpace, Set(1...999).subtracting(used).count)
    try require(songs.count <= capacity, "本批有 \(songs.count) 首，仅余 \(capacity) 个可分配的位置，已停止整批导入")
    let ids = songs.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    var slots = [String:Int](), notices = [String]()
    for id in ids {
        guard let value = prior[id] else { continue }
        if case .int(let n) = value, reservedSlots.contains(n) {
            notices.append("\(id) 的旧编号 PV\(n) 被原版过滤，将重新分配编号，保留成绩身份。")
            continue
        }
        guard case .int(let n) = value, (1...999).contains(n), used.insert(n).inserted else {
            throw ModKitError("已分配的 PV 号冲突：\(id) → \(value.pythonString)")
        }
        slots[id] = n
    }
    let order = Array(983...999) + (1...982).reversed()
    var available = order.filter { !used.contains($0) }.makeIterator()
    for id in ids where slots[id] == nil {
        guard let slot = available.next() else { throw ModKitError("没有可用的 JP 曲号分配给 \(id)") }
        slots[id] = slot
    }
    let rows = try slots.sorted { $0.value < $1.value }.map { try songs[$0.key]!.merging(["slot": .int($0.value)]) }
    return (rows, capacity, notices)
}
