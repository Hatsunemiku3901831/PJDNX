import Foundation

package struct LoadedPack {
    package let part: Data
    package let catalog: JSON
    package let resources: [String: (URL, String)]
    package let art: CoverInput
}

package func loadPack(_ root: URL, choice: JSON, bindings: [String:Int] = [:], checkMedia: Bool = true) throws -> LoadedPack {
    let pid = try choice["id"].text
    try require(pid.wholeMatch(of: #/[a-z][a-z0-9_-]{0,62}/#) != nil && Set(choice.pairs.map(\.0)) == ["id","slot","lock"],
                "invalid selection \(pid)")
    let folder = root.appendingPathComponent("ready/songs/\(pid)")
    let (pack, item, files, resources) = try declarations(root, folder, pid, choice["lock"].text)
    var blobs = [String: URL]()
    for (ref, name) in resources { blobs[ref] = folder.appendingPathComponent(name) }
    let pv = try item["original"].integer, requested = try choice["slot"]
    guard case .int(let slot) = requested, (1...999).contains(slot) else {
        throw ModKitError("\(pid): experimental JP slot \(requested.pythonString)")
    }
    guard let database = blobs["db"] else { throw ModKitError("\(pid): missing database") }
    let data = try Data(contentsOf: database)
    let (part, refs) = try extractSong(data, pv, slot, source: pid, bindings: bindings)
    let parsed = try parsePV(data, pid)
    try require(Set(parsed.songs.keys) == [pv], "\(pid): unrelated database content")
    let song = parsed.songs[pv]!
    guard case .array(let requestedFeatures) = try pack["requires"] else {
        throw ModKitError("\(pid): unimplemented capability")
    }
    let extra = [relaxedDSC, sourceMovie].filter(requestedFeatures.compactMap { try? $0.text }.contains)
    let relaxed = extra.contains(relaxedDSC)
    let fixed = Set(song.keys.filter { $0.hasSuffix(".costume") })
    let module = try !relaxed && byPack[pid] == reviewed["MODULE"].text
    try require(module ? !fixed.isEmpty : fixed.isSubset(of: bindings.keys), "\(pid): missing module binding")
    let alts = try alternateFiles(song)
    let wide = needsLongLyrics(song)
    let marker = try reviewed["GEOMETRY"].text
    let geometry = requestedFeatures.contains {
        if case .string(let name) = $0 { return name == marker }
        return false
    }
    let special = try specialRequirements(pack, pid, pv, blobs, wide, geometry, relaxed)
    let required = capabilities + (alts.isEmpty ? [] : ["another-song"]) + special + extra
    try require(pack["requires"].canonical() == JSON.strings(required).canonical(), "\(pid): unimplemented capability")
    try require(Set(resources.map { Data($0.0.utf8) }) == Set((Array(refs.keys) + ["db","cover","thumbs"]).map { Data($0.utf8) }),
               "\(pid): missing or extra reference")
    let audio = song["song_file_name"]!, movie = song["movie_file_name"]!
    var roles = ["db":"database","cover":"art","thumbs":"art",audio:"audio",movie:"movie"]
    for ref in alts { roles[ref] = "audio" }
    for (ref, name) in resources {
        try require(safeFile(.string(name)) == (roles[ref] ?? "charts"), "\(pid): file role conflict")
    }
    let alternates = item.get("alternates") ?? [:]
    try require(alternates.canonical() == audioInfo(song,files:blobs).canonical(), "\(pid): alternate fingerprint")
    let controls = try !relaxed && [reviewed["HEADER"].text,reviewed["MODE"].text].contains(policy[pid] ?? "")
    let ordered = uniqueKeys(parsed.rows).map { ($0,song[$0]!) }
    let charts = try analyzeCharts(ordered, files: blobs, name: pid, longLyrics: wide, geometry: geometry,
                                   controls: controls, relaxed: relaxed)
    let declared = try item["charts"]
    let plain = try JSON.object(declared.pairs.map { ($0.0, .object(try $0.1.pairs.filter { $0.0 != "source" })) })
    try require(charts.canonical() == plain.canonical() &&
                item["title"].text.utf8.elementsEqual(song["song_name"]!.utf8), "\(pid): chart metadata")
    if checkMedia && !extra.contains(sourceMovie) {
        let report = try verifyMedia(blobs[movie]!,blobs[audio]!,chartEnd(charts))
        try require(item["media"].canonical() == report.canonical(), "\(pid): media fingerprint changed")
    }
    let logical = refs.mapValues { "rom_switch/" + $0 }
    var catalog: [(String,JSON)] = [
        ("key",.string("\(pid)/pv-\(pv)")), ("title",.string(song["song_name"]!)),
        ("slot",.int(slot)), ("charts",declared), ("resources",.fields(logical)),
        ("background",.string("static-cover-test")),
    ]
    if !alts.isEmpty { catalog.append(("alternates",alternates)) }
    if !special.isEmpty { catalog.append(("requires",.strings(special))) }
    var mapped = [String:(URL,String)]()
    for (ref, name) in resources {
        if let dst = logical[ref] { mapped[dst] = try (blobs[ref]!,files[name]!["sha256"].text) }
    }
    // Mapped for the same reason as in verifyMedia; the covers stay alive until they are merged.
    let art = try (pv,slot,Data(contentsOf:blobs["cover"]!, options: .alwaysMapped),Data(contentsOf:blobs["thumbs"]!, options: .alwaysMapped))
    return LoadedPack(part:part,catalog:.object(catalog),resources:mapped,art:art)
}

private func declarations(_ root: URL, _ path: URL, _ pid: String, _ lock: String) throws -> (JSON, JSON, [String:JSON], Properties) {
    for dir in [root, root.appendingPathComponent("ready"), root.appendingPathComponent("ready/songs")] {
        try checkPlain(dir.path)
    }
    let found = Set(try inventory(path.path))
    let meta = ["pack.json","songs.json","files.json"]
    func size(_ name: String) throws -> Int {
        try path.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize!
    }
    try require(found.isSuperset(of: meta) && meta.allSatisfy { try size($0) <= 1 << 20 },
                "\(pid): missing or oversized declaration")
    let docs = try JSON.object(meta.map { ($0, try JSON.read(path.appendingPathComponent($0).path)) })
    try require(fingerprint(docs) == lock, "\(pid): content declaration differs from selection")
    let pack = try docs["pack.json"], rows = try docs["songs.json"].items, files = try docs["files.json"].pairs
    try require(pack["format"].text == "a1-song-pack/1" && pack["target"].canonical() == packTarget.canonical()
                && pack["id"].text == pid && pack["version"].truth
                && pack["sourceSha256"].text.wholeMatch(of: #/[0-9a-f]{64}/#) != nil
                && pack["dependencies"].canonical() == JSON.array([]).canonical() && pack["purpose"].text == "static-cover-test",
                "\(pid): incompatible package or dependencies")
    try require(rows.count == 1, "\(pid): expected one song in this version of the packer")
    let item = rows[0], resources = try item["resources"].pairs.map { ($0.0, try $0.1.text) }
    let names = Set(files.map(\.0))
    try require(found == names.union(meta) && names == Set(resources.map(\.1)) && files.count == resources.count,
                "\(pid): file set differs")
    for (name, declaration) in files {
        let role = try safeFile(.string(name)), bytes = try size(name)
        guard (1...allowedFiles[role]!.limit).contains(bytes) else { throw ModKitError("\(pid): bad file \(name)") }
        let expected = try JSON.object([("role",.string(role))] + record(path.appendingPathComponent(name).path).pairs)
        try require(declaration.canonical() == expected.canonical(), "\(pid): bad file \(name)")
    }
    return (pack,item,Dictionary(uniqueKeysWithValues:files),resources)
}

private func specialRequirements(_ pack: JSON, _ pid: String, _ pv: Int, _ blobs: [String:URL],
                                 _ wide: Bool, _ geometry: Bool, _ relaxed: Bool) throws -> [String] {
    var special = wide ? [longLyric] : []
    if geometry { special.append(try reviewed["GEOMETRY"].text) }
    if !relaxed, let value = policy[pid] { special.append(value) }
    if !relaxed, let method = byPack[pid] {
        let extra = try pack["adaptation"]
        try require(extra["method"].text == method && extra["source"].text == pack["sourceSha256"].text &&
                    extra["pv"].integer == pv && digest(blobs["db"]!.path) == extra["part"].text, "bad adaptation proof")
        for (key, sha) in try extra["replacement"].pairs {
            guard let file = blobs[key], try digest(file.path) == sha.text else { throw ModKitError("bad adaptation proof") }
        }
        special.append(method)
    } else {
        try require(pack.get("adaptation") == nil, "unknown source transformation")
    }
    return special
}
