import Foundation

// The five places in features/pv-range let the engine read these numbers. Its flag table still ends at 999,
// and a row in the menu table writes there, so only the listed ones get a row.
let songSlots = 1...4095, listedSlots = 1...999

let maxSourcePV = try! featureMods["SongIDPatch"]["maxSourcePV"].integer
private let reservedSlots = Set(try! featureConfig["reservedSlots"].items.map { try $0.integer })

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

func allocate(_ songs: [String:JSON], previous: [JSON], occupied: Set<Int>, artSpace: Int)
    throws -> ([JSON], Int, [String]) {
    var used = occupied.union(reservedSlots), prior = [String:JSON]()
    for row in previous { prior[try row["id"].text] = try row["slot"] }
    let capacity = min(artSpace, Set(songSlots).subtracting(used).count)
    try require(songs.count <= capacity, "本批有 \(songs.count) 首，仅余 \(capacity) 个可分配的位置，已停止整批导入")
    let ids = songs.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    var slots = [String:Int](), notices = [String]()
    for id in ids {
        guard let value = prior[id] else { continue }
        if case .int(let n) = value, reservedSlots.contains(n) {
            notices.append("\(id) 的旧编号 PV\(n) 被原版过滤，将重新分配编号，保留成绩身份。")
            continue
        }
        guard case .int(let n) = value, songSlots.contains(n), used.insert(n).inserted else {
            throw ModKitError("已分配的 PV 号冲突：\(id) → \(value.pythonString)")
        }
        slots[id] = n
    }
    let order = Array(983...listedSlots.upperBound) + (1...982).reversed()
        + Array((listedSlots.upperBound + 1)...songSlots.upperBound)
    var available = order.filter { !used.contains($0) }.makeIterator()
    for id in ids where slots[id] == nil {
        guard let slot = available.next() else { throw ModKitError("没有可用的 JP 曲号分配给 \(id)") }
        slots[id] = slot
    }
    let rows = try slots.sorted { $0.value < $1.value }.map { try songs[$0.key]!.merging(["slot": .int($0.value)]) }
    return (rows, capacity, notices)
}
