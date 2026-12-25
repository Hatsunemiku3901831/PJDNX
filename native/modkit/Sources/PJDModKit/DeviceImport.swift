import Foundation

package typealias DeviceProgress = (String, Int, Int, Int) -> Void

extension DeviceLibrary {
    package func importSource(_ source: URL, available: Int, media: URL, imported: String,
                              progress: DeviceProgress = { _,_,_,_ in }, cancelled: () -> Bool = { false }) throws -> JSON {
        let work = try temporary()
        defer { try? FileManager.default.removeItem(at: work) }
        let name = source.lastPathComponent
        var written = 0, reports = [JSON]()
        let packages: [URL], origin: JSON
        do {
            let directory = try checkPlain(source.path)
            let size = try deviceSize(source, directory: directory)
            let unit = 1 << 20
            try require(available >= size * 3, "剩余空间不足：需要 \((3 * size + unit - 1) / unit) MB，可用 \(available / unit) MB")
            let folder: URL
            if directory {
                folder = source
            } else {
                folder = work.appendingPathComponent(source.deletingPathExtension().lastPathComponent)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                try extractArchive(source, to: folder, movies: true) { bytes, count in
                    written = count
                    progress("解包", bytes ?? size, size, written)
                    try require(!cancelled(), "已取消")
                }
            }
            packages = try deviceFolders(folder, name: name)
            origin = try ["name": .string(name), "bytes": .int(size),
                          "sha256": directory ? .null : .string(digest(source.path))]
        } catch let error as ModKitError where error.message == "已取消" {
            throw error
        } catch {
            return ["source": .string(name), "rejected": .string(importReason(error)), "packs": .array([])]
        }
        var facts: DeviceFacts?
        for folder in packages {
            var pack = DevicePackage(folder: folder)
            do {
                let songs = try pack.read()
                let result = try receive(songs, pack: &pack, origin: origin, media: media, imported: imported,
                                         facts: &facts, written: &written, progress: progress, cancelled: cancelled)
                reports.append(try pack.report.merging(["result": .string(result)]))
            } catch let error as ModKitError where error.message == "已取消" {
                throw error
            } catch {
                reports.append(try pack.report.merging(["result": .string("rejected"), "reason": .string(importReason(error))]))
            }
        }
        return ["source": .string(name), "rejected": .null, "packs": .array(reports)]
    }

    private func receive(_ songs: [DeviceTrack], pack: inout DevicePackage, origin: JSON, media: URL,
                         imported: String, facts: inout DeviceFacts?, written: inout Int,
                         progress: DeviceProgress, cancelled: () -> Bool) throws -> String {
        let work = try temporary()
        defer { try? FileManager.default.removeItem(at: work) }
        let previous = try ledger(), all = try packages()
        let old = try all.first { try $0["id"].text == pack.id }
        let others = try all.filter { try $0["id"].text != pack.id }
        let request: [JSON] = songs.map { ["id": .string($0.id), "original": .int($0.original)] }
        if !songs.isEmpty { progress("检查", 0, songs.count, written) }
        let plan = try base.allocate(ledger: previous, songs: request)
        let slots = try Dictionary(uniqueKeysWithValues: plan["songs"].items.map { (try $0["id"].text, try $0["slot"]) })
        var revisions = [String:String]()
        for other in others {
            for song in try other["songs"].items where try song["status"].text == "ok" {
                revisions[try song["revision"].text] = try "\(song["id"].text)/pv-\(song["original"].integer)"
            }
        }
        if !songs.isEmpty { progress("检查", songs.count, songs.count, written) }
        var parts = [(String, JSON)](), costumes: JSON?
        if let files = pack.files, files.costumes || songs.isEmpty {
            let data = try facts ?? DeviceFacts(base.files)
            facts = data
            if try isPublic(files) {
                try saveScenes(files, songs: [], facts: data)
            }
            if parts.isEmpty {
                (parts, costumes) = try convertParts(files, resources: songs.isEmpty, pack: &pack, others: others,
                                                     facts: data, work: work, written: &written,
                                                     progress: progress, cancelled: cancelled)
            }
        }
        var sources = [String:URL]()
        let japanese = try songs.isEmpty ? [:] : catalog.inputs.costumes(catalog.product.rom, assets: [:])
        for (index, song) in songs.enumerated() {
            progress("转制", index, songs.count, written)
            try require(!cancelled(), "已取消")
            let row: JSON = ["id": .string(song.id), "original": .int(song.original), "slot": slots[song.id]!,
                             "title": .string(song.fields["song_name"] ?? "")]
            do {
                let entry: JSON
                do {
                    (entry, pack.prepared[song.id]) = try autoreleasepool {
                        try song.convert(row, folder: pack.folder, files: pack.files, work: work,
                                         media: media) { role, cos, location in
                            try importedCostume(role, cos, location, title: row["title"].text,
                                                japanese: japanese, pack: pack, others: others)
                        }
                    }
                } catch {
                    written += try conversionBytes(song.id, work: work)
                    throw error
                }
                written += try conversionBytes(song.id, work: work)
                let revision = try entry["revision"].text
                if let other = revisions[revision] { throw ModKitError("\(song.id) 与 \(other) 的谱面完全重复") }
                progress("试合并", index, songs.count, written)
                try trial([entry], work: work, sources: [song.id:work], written: &written)
                revisions[revision] = "\(song.id)/pv-\(song.original)"
                sources[song.id] = work
                pack.rows.append(entry)
            } catch {
                var reason = [importReason(error)]
                if case .dml(let item) = song.source { reason += item.notes }
                pack.rows.append(try row.merging(["status": .string("rejected"),
                                                 "reason": .string(reason.joined(separator: "；"))]))
            }
        }
        try require(!cancelled(), "已取消")
        if let files = pack.files, !pack.prepared.isEmpty {
            let scenes = try pack.sceneSongs(files)
            if scenes.contains(where: \.isScene) {
                let data = try facts ?? DeviceFacts(base.files)
                facts = data
                try saveScenes(files, songs: scenes, facts: data)
            }
        }
        if sources.isEmpty && parts.isEmpty {
            if pack.files?.costumes == true { throw ModKitError("没有合格的衣装") }
            throw ModKitError(songs.isEmpty ? "没有可以使用的文件" : "没有合格的歌曲")
        }
        if !sources.isEmpty {
            progress("试合并", songs.count, songs.count, written)
            try trial(enabledSongs(others) + pack.rows, work: work, sources: sources, written: &written) { missing in
                if !missing.isEmpty {
                    let chars = String(String.UnicodeScalarView(missing.prefix(30)))
                    let more = missing.count > 30 ? "…等 \(missing.count) 个" : ""
                    pack.notes.append(.string("这些字字库里没有或者放不下，会显示成方框：\(chars)\(more)"))
                }
            }
        }
        try require(!cancelled(), "已取消")
        let accepted = try pack.rows.filter { try $0["status"].text == "ok" }
        let retained = try previous.filter { try sources[$0["id"].text] == nil }
        let ledger: JSON = try ["format": .string("pjdios-device-ledger/1"), "songs": ledgerRows(retained + accepted)]
        var doc = try pack.report.merging(["format": .string("pjdios-device-pack/1"), "source": origin,
                                           "kit": base.doc["kit"], "imported": .string(imported)])
        if !parts.isEmpty { doc = try doc.merging(["parts": .object(parts)]) }
        try edit { update in
            try store(doc, replacing: old, ledger: ledger, costumes: costumes, work: work, update: &update)
            for name in ["ledger.json", "mods.json", "Packs/" + pack.id + "/pack.json"] {
                written += try deviceSize(root.appendingPathComponent(name), directory: false)
            }
        }
        let count = pack.rows.count + pack.costumes.count + pack.items.count + pack.resources.count
            + pack.scenes.reduce(0) { $0 + $1.1 }
        progress("入库", count, count, written)
        return old == nil ? "imported" : "updated"

        func saveScenes(_ files: DevicePackFiles, songs: [SceneSong], facts: DeviceFacts) throws {
            let sceneFacts = try SceneFacts(base.files, facts)
            var taken = [JSON]()
            for other in others where other.get("parts")?.get("scenes") != nil {
                let path = try root.appendingPathComponent("ready/scenes/\(other["id"].text)/part.json")
                taken.append(try JSON.read(path.path)["numbers"])
            }
            let out = work.appendingPathComponent("scenes")
            let result = try convertScenes(files, songs: songs, facts: sceneFacts, taken: taken, out: out) {
                stage, done, total, bytes in
                progress(stage, done, total, written + bytes)
                try require(!cancelled(), "已取消")
            }
            if songs.isEmpty {
                guard try result.part["assets"].truth else { return }
                pack.scenes = result.counts.filter { $0.1 > 0 }
            }
            let path = out.appendingPathComponent("part.json").path
            parts.append(("scenes", .string(try digest(path))))
            written += try deviceSize(out, directory: true)
        }
    }

    private func importedCostume(_ role: String, _ costume: Int, _ location: String, title: String,
                                 japanese: [String:Set<Int>], pack: DevicePackage, others: [JSON]) throws -> JSON? {
        if costume <= 499 && japanese[role]?.contains(costume) == true { return nil }
        func match(_ rows: [JSON]) throws -> JSON? {
            try rows.first { row in
                try row["status"].text == "ok" && row["character"].text.utf8.prefix(3).elementsEqual(role.utf8)
                    && row["sourceCos"].integer == costume
            }
        }
        func binding(_ row: JSON, package: String) throws -> JSON {
            try ["character": .string(role), "source": .int(costume), "costume": row["cos"],
                 "module": row["id"], "package": .string(package)]
        }
        if let row = try match(pack.costumes) { return try binding(row, package: pack.id) }
        var matches = [(pack: JSON, row: JSON)]()
        for other in others where try other["enabled"].boolean {
            if let row = try match(other.get("costumes")?.items ?? []) { matches.append((other, row)) }
        }
        if matches.count > 1 {
            let names = try matches.map { try displayName($0.pack) }.joined(separator: "、")
            throw ModKitError("\(location) 的衣装在几个包里都有：\(names)")
        }
        if let found = matches.first { return try binding(found.row, package: found.pack["id"].text) }
        for other in others where try !other["enabled"].boolean {
            if try match(other.get("costumes")?.items ?? []) != nil {
                throw try ModKitError("《\(title)》要用《\(displayName(other))》里的衣装，先启用它")
            }
        }
        throw ModKitError("\(location) 没有可用的衣装映射，先导入带这套衣装的包")
    }

    private func convertParts(_ files: DevicePackFiles, resources: Bool, pack: inout DevicePackage, others: [JSON],
                              facts: DeviceFacts, work: URL, written: inout Int,
                              progress: DeviceProgress, cancelled: () -> Bool) throws -> ([(String, JSON)], JSON?) {
        var items = [JSON](), sets = [JSON](), textures = [JSON](), owners = [(String, JSON)]()
        for other in others {
            let id = try other["id"].text
            for key in ["costumes", "resources"] where other.get("parts")?.get(key) != nil {
                let part = try JSON.read(root.appendingPathComponent("ready/\(key)/\(id)/part.json").path)
                let numbers = try part["numbers"]
                textures.append(try numbers["textures"])
                if key == "costumes" {
                    items.append(try numbers["items"])
                    sets.append(try numbers["sets"])
                    let name = try JSON.string(displayName(other))
                    for row in try part["sets"].items {
                        let group = try row.items
                        owners.append((try group[1].text.uppercased(), name))
                        owners.append((try "objset/" + group[4].text.lowercased(), name))
                    }
                }
            }
        }
        var parts = [(String, JSON)](), costumes: JSON?
        func step(_ stage: String, _ done: Int, _ total: Int, _ bytes: Int) throws {
            progress(stage, done, total, written + bytes)
            try require(!cancelled(), "已取消")
        }
        func save(_ part: JSON, to out: URL) throws {
            let path = out.appendingPathComponent("part.json").path
            try part.save(path)
            parts.append((out.lastPathComponent, .string(try digest(path))))
            written += try deviceSize(out, directory: true)
        }
        if files.costumes {
            let path = root.appendingPathComponent("costumes.json")
            let ledger = try exists(path) ? JSON.read(path.path) : .null
            let live = try Set(others.map { try $0["id"].text })
            let taken: JSON = ["items": .array(items), "sets": .array(sets), "textures": .array(textures)]
            let out = work.appendingPathComponent("costumes")
            let (answer, part) = try convertCostumes(files, facts: facts, glyphs: catalog.font.tables[18]!,
                                                     out: out, ledger: ledger, live: live, taken: taken,
                                                     others: .object(owners), step: step)
            pack.costumes = try answer["costumes"].items
            pack.items = try answer["items"].items
            if let part {
                try save(part, to: out)
                costumes = try answer["ledger"]
                textures.append(try part["numbers"]["textures"])
            }
        }
        if resources {
            let out = work.appendingPathComponent("resources")
            let (answer, part) = try convertResources(files, facts: facts, out: out, taken: .array(textures),
                                                      costumes: files.costumes, step: step)
            pack.resources = try answer["resources"].items
            pack.skipped = try answer["skipped"].items
            pack.notes += try answer["notes"].items
            if let part { try save(part, to: out) }
        }
        return (parts, costumes)
    }

    func store(_ doc: JSON, replacing old: JSON?, ledger: JSON, costumes: JSON?, work: URL,
               update: inout DeviceUpdate) throws {
        let id = try doc["id"].text
        try update.save(ledger, as: "ledger.json")
        if let costumes { try update.save(costumes, as: "costumes.json") }
        if let old { try update.removePack(old) }
        let directory = work.appendingPathComponent("pack")
        try doc.save(directory.appendingPathComponent("pack.json").path)
        try update.move(directory, to: "Packs/" + id)
        for song in try doc["songs"].items where try song["status"].text == "ok" {
            let path = try "ready/songs/" + song["id"].text
            try update.move(work.appendingPathComponent(path), to: path)
        }
        for key in ["costumes", "resources", "scenes"] where doc.get("parts")?.get(key) != nil {
            try update.move(work.appendingPathComponent(key), to: "ready/\(key)/\(id)")
        }
        var ids = try order()
        if try packKind(doc) == .resources {
            if !ids.contains(where: { $0.utf8.elementsEqual(id.utf8) }) { ids.insert(id, at: 0) }
        } else {
            ids.removeAll { $0.utf8.elementsEqual(id.utf8) }
        }
        try update.saveMods(disabled: disabledIDs().subtracting([id]), order: ids)
    }

    private func conversionBytes(_ id: String, work: URL) throws -> Int {
        var bytes = 0
        for part in ["ready/songs", "converted", "movies"] {
            let output = work.appendingPathComponent(part + "/" + id)
            if exists(output) { bytes += try deviceSize(output, directory: true) }
        }
        return bytes
    }

    private func trial(_ songs: [JSON], work: URL, sources: [String:URL], written: inout Int,
                       missing: ([Unicode.Scalar]) -> Void = { _ in }) throws {
        let output = work.appendingPathComponent("trial")
        defer { try? FileManager.default.removeItem(at: output) }
        try autoreleasepool {
            do {
                let selection = try DeviceSelection(songs)
                _ = try catalog.compose(root, out: output, choices: selection.choices, bindings: selection.bindings,
                                        labels: selection.labels, sources: sources, missing: missing)
            } catch {
                if exists(output) { written += try deviceSize(output, directory: true) }
                throw error
            }
            written += try deviceSize(output, directory: true)
        }
    }
}

func importReason(_ error: Error) -> String {
    (error as? ModKitError)?.message ?? error.localizedDescription
}

private func deviceSize(_ url: URL, directory: Bool) throws -> Int {
    let files = directory ? try inventory(url.path).map { url.appendingPathComponent($0) } : [url]
    return try files.reduce(0) { try $0 + $1.resourceValues(forKeys: [.fileSizeKey]).fileSize! }
}

private func deviceFolders(_ root: URL, name: String) throws -> [URL] {
    let found = try folders(root)
    if found.isEmpty {
        let dlls = FileManager.default.enumerator(atPath: root.path)!.compactMap { entry -> String? in
            let file = (entry as! NSString).lastPathComponent
            return file.lowercased().hasSuffix(".dll") ? file : nil
        }
        if !dlls.isEmpty { throw try ModKitError(dllMessage(dlls, name)) }
        throw ModKitError("\(name) 中找不到 config.toml 或 pack.json")
    }
    return found.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
}

private struct DevicePackage {
    let folder: URL
    var id = ""
    var fields: JSON = [:]
    var files: DevicePackFiles?
    var rows = [JSON](), costumes = [JSON](), items = [JSON]()
    var resources = [JSON](), skipped = [JSON](), notes = [JSON]()
    var scenes = [(SceneKind, Int)]()
    var prepared = [String: (song: DeviceSong, movie: Bool)]()
    var inspected = false

    func sceneSongs(_ files: DevicePackFiles) throws -> [SceneSong] {
        // The game reads the table without a prefix last, and a song in it replaces the earlier entry.
        let fields = try sceneFields(files.read("mod_pv_field.txt"))
            .merging(sceneFields(files.read("pv_field.txt"))) { _, b in b }
        var songs = [SceneSong]()
        for entry in rows where try entry["status"].text == "ok" {
            let id = try entry["id"].text
            guard let (song, movie) = prepared[id] else { continue }
            let original = song.item.pv, slot = try entry["slot"].integer
            let old = try pvName(original), new = try pvName(slot)
            let charts = song.charts.map { ($0.source, $0.name.replacing(old, with: new, maxReplacements: 1)) }
            songs.append(SceneSong(id: id, original: original, slot: slot, rows: song.item.song, dropped: song.dropped,
                                   field: fields[original, default: [:]], movie: movie, movieOnly: song.movieOnly,
                                   charts: charts))
        }
        return songs
    }

    private func sceneFields(_ bytes: Data) -> [Int: SongFields] {
        var fields = [Int: SongFields]()
        for line in String(decoding: bytes.withoutBOM, as: UTF8.self).split(whereSeparator: \.isNewline) {
            if let m = line.wholeMatch(of: #/pv_(\d+)\.([^=]+)=(.*)/#), let id = Int(m.1) {
                fields[id, default: [:]][String(m.2)] = String(m.3)
            }
        }
        return fields
    }

    var report: JSON {
        var info: [(String,JSON)] = [("id", .string(id))]
        for key in ["name", "author", "version"] { info.append((key,.string(fields.get(key)?.pythonString ?? ""))) }
        if inspected { info.append(("songs",.array(rows))) }
        for (key, lines) in [("costumes", costumes), ("items", items), ("resources", resources),
                             ("skipped", skipped), ("notes", notes)] where !lines.isEmpty {
            info.append((key, .array(lines)))
        }
        if !scenes.isEmpty {
            info.append(("scenes", .object(scenes.map { ($0.0.rawValue, .int($0.1)) })))
        }
        return .object(info)
    }

    mutating func read() throws -> [DeviceTrack] {
        let declaration = folder.appendingPathComponent("pack.json")
        var songs = [DeviceTrack]()
        if exists(declaration) {
            fields = try JSON.read(declaration.path)
            id = fields.get("id")?.pythonString ?? ""
            let dlls = try inventory(folder.path).filter { $0.lowercased().hasSuffix(".dll") }.map { ($0 as NSString).lastPathComponent }
            if !dlls.isEmpty { throw try ModKitError(dllMessage(dlls, fields.get("name")?.pythonString ?? folder.lastPathComponent)) }
            let row = try inspectFolder(folder, declaration: fields)[0]
            songs = try [DeviceTrack(id: id, original: row["pv"].integer, fields: row["song"].fields, source: .ready(row["lock"].text))]
        } else {
            fields = try toml(Data(contentsOf: folder.appendingPathComponent("config.toml")))
            id = packagePrefix(folder, config: fields)
            let (_, roots) = try sources(folder, config: fields, device: true)
            notes = try packNotes(folder, fields).map(JSON.string)
            if try !existingFile(roots, "rom/mod_pv_db.txt").isEmpty {
                let tracks = try discoverSongs(folder, metadata: (fields,id), device: true) {
                    notes.append(.string($0))
                }
                try require(!tracks.isEmpty, "歌曲包没有可导入的歌曲")
                songs = tracks.map { DeviceTrack(id: $0.pid, original: $0.pv, fields: $0.song, source: .dml($0)) }
            }
            let pack = try DevicePackFiles(folder, config: fields, roots: roots)
            files = pack
            // A motion pack may bring a song table only to adjust an official song.
            let charted = songs.contains { $0.fields.keys.contains { $0.hasSuffix(".script_file_name") } }
            if !songs.isEmpty && !charted, try isPublic(pack) {
                songs = []
                notes.append(.string("歌曲表里没有谱面，里面的改动没有用上"))
            }
            if songs.isEmpty || pack.costumes { fields = try fields.merging(["name": .string(pack.title)]) }
        }
        inspected = true
        return songs.sorted { $0.original < $1.original }
    }
}

private struct DeviceTrack {
    enum Source {
        case dml(DMLSong)
        case ready(String)
    }
    let id: String, original: Int, fields: SongFields, source: Source

    func convert(_ row: JSON, folder: URL, files: DevicePackFiles?, work: URL, media: URL,
                 imported: (String, Int, String) throws -> JSON?) throws -> (JSON, (song: DeviceSong, movie: Bool)?) {
        let slot = try row["slot"]
        let entries = fields.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
        let refs = try costumeBindings(entries, source: "\(folder.lastPathComponent) PV\(original)", imported: imported)
        let choice: JSON, charts: JSON
        var background = [(String, JSON)](), scene: (song: DeviceSong, movie: Bool)?
        switch source {
        case .dml(let item):
            let files = files!, movies = work.appendingPathComponent("movies")
            let out = work.appendingPathComponent("ready/songs/" + id)
            var (movie, notes) = try deviceBackground(item, files: files, out: movies.appendingPathComponent(id))
            // These two are converted as they always were, so that their scores carry over.
            let song = [dingzhen, doatz].contains(item.sourceHash) ? nil
                : try DeviceSong(item, files: files, movie: movie != nil,
                                 out: work.appendingPathComponent("converted/\(id)/pack"))
            let job = try SongConversion(song?.item ?? item, slot: slot, root: work, bindings: refs.costumes,
                                         relaxed: song?.sources)
            charts = job.charts
            if let movie {
                let duration = try audioDuration(Data(contentsOf: job.audio, options: .alwaysMapped)).description
                let report = try movie.info.merging(["ogg_duration": .string(duration)])
                choice = try job.convert(movie: movie.file, report: report, out: out, source: true)
                notes = try movieNotes(charts, movie.info)
            } else {
                choice = try job.convert(media: media, movies: movies, out: out)
            }
            background = [("pv", ["base": .string(movie == nil ? "cover" : "movie"),
                                  "charts": .strings(song?.notes ?? []), "movie": .strings(notes)])]
            if !item.notes.isEmpty { background.append(("notes", .strings(item.notes))) }
            scene = song.map { ($0, movie != nil) }
        case .ready(let lock):
            choice = try convertReady(folder, pid: id, root: work, slot: slot.integer, lock: lock)
            charts = try JSON.read(folder.appendingPathComponent("songs.json").path).items[0]["charts"]
        }
        let identity = try SongIdentity(["slot": slot, "key": .string("\(id)/pv-\(original)"), "charts": charts])
        let entry = try row.merging(["status": .string("ok"), "lock": choice["lock"],
                                     "revision": .string(identity.revision), "charts": charts, "bindings": refs])
        return try (entry.merging(.object(background)), scene)
    }
}
