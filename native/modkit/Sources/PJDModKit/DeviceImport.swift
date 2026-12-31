import Foundation

package typealias DeviceProgress = (String, Int, Int, Int) -> Void

extension DeviceLibrary {
    package func importSource(_ source: URL, available: Int, media: URL, imported: String, movies: Bool = true,
                              pc: PCOrder? = nil, progress: DeviceProgress = { _,_,_,_ in },
                              cancelled: () -> Bool = { false }) throws -> JSON {
        let work = try temporary()
        defer { try? FileManager.default.removeItem(at: work) }
        let name = source.lastPathComponent
        let output = work.appendingPathComponent(source.deletingPathExtension().lastPathComponent)
        var written = 0, reports = [JSON]()
        let directory: Bool, packages: [DevicePackage], origin: JSON
        do {
            directory = try checkPlain(source.path)
            let size: Int
            if directory {
                let batch = try pc == nil ? pcList(source) : nil
                let folders = try batch?.packs.map { ($0.0, Optional($0.1)) }
                    ?? deviceFolders(source, name: name).map { ($0, pc) }
                if folders.isEmpty { try noMods([], name: name) }
                packages = try folders.map { folder, order in
                    let names = try inventory(folder.path)
                    var pack = DevicePackage(folder, ready: names.contains("pack.json"))
                    pack.pc = order
                    for path in names where pack.uses(path, movies: movies) {
                        pack.bytes += try deviceSize(folder.appendingPathComponent(path), directory: false)
                    }
                    return pack
                }
                size = packages.reduce(0) { $0 + $1.bytes }
            } else {
                size = try deviceSize(source, directory: false)
                packages = try archivePackages(source, size: size, to: output, movies: movies, pc: pc,
                                               written: &written, cancelled: cancelled)
            }
            let needed = directory ? size : packages.reduce(0) { $0 + $1.bytes } + packages.map(\.bytes).max()!
            let unit = 1 << 20
            try require(available >= needed,
                        "剩余空间不足：需要 \((needed + unit - 1) / unit) MB，可用 \(available / unit) MB")
            origin = ["name": .string(name), "bytes": .int(size)]
        } catch let error as ModKitError where error.message == "已取消" {
            throw error
        } catch {
            return ["source": .string(name), "rejected": .string(importReason(error)), "packs": .array([])]
        }
        var facts: DeviceFacts?
        for var pack in packages {
            defer { if !directory { try? FileManager.default.removeItem(at: output) } }
            do {
                if !directory {
                    let bytes = pack.bytes, start = written
                    for path in pack.directories.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
                        try FileManager.default.createDirectory(at: output.appendingPathComponent(path),
                                                                withIntermediateDirectories: true)
                    }
                    try readArchive(source, to: output, want: pack.members.contains) { count in
                        written = start + count
                        if bytes > 0 { progress("解包", count, bytes, written) }
                        try require(!cancelled(), "已取消")
                    }
                }
                let songs = try pack.read(movies: movies)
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
        var revisions = [String:String](), owners = [String:String]()
        for other in others {
            for song in try other["songs"].items where try song["status"].text == "ok" {
                owners[try song["id"].text] = try displayName(other)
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
        let wardrobe = try wardrobe(others + [pack.report.merging(["enabled": .bool(true)])])
        for (index, song) in songs.enumerated() {
            progress("转制", index, songs.count, written)
            try require(!cancelled(), "已取消")
            let row = song.row(slots[song.id]!)
            do {
                if let owner = owners[song.id] {
                    throw ModKitError("《\(owner)》里已经有这一首。想换成这一份，先删掉那个包")
                }
                let entry: JSON
                do {
                    (entry, pack.prepared[song.id]) = try autoreleasepool {
                        try song.convert(row, folder: pack.folder, files: pack.files, work: work, media: media)
                    }
                } catch {
                    written += try conversionBytes(song.id, work: work)
                    throw error
                }
                written += try conversionBytes(song.id, work: work)
                let revision = try entry["revision"].text
                if let other = revisions[revision] { throw ModKitError("\(song.id) 与 \(other) 的谱面完全重复") }
                // A batch with duplicates fails the merge. Only a successful individual trial may claim a revision.
                sources[song.id] = work
                pack.rows.append(entry)
            } catch {
                pack.rows.append(try song.rejected(slots[song.id]!, error))
            }
        }
        try require(!cancelled(), "已取消")
        if !sources.isEmpty {
            progress("试合并", songs.count, songs.count, written)
            do {
                try trialPack()
            } catch let error as ModKitError where error.message == "已取消" {
                throw error
            } catch {
                try isolateFailures()
                if !sources.isEmpty { try trialPack() }
            }
        }
        if let files = pack.files, !pack.prepared.isEmpty {
            let scenes = try pack.sceneSongs(files)
            if scenes.contains(where: \.isScene) {
                let data = try facts ?? DeviceFacts(base.files)
                facts = data
                try saveScenes(files, songs: scenes, facts: data)
            }
        }
        if songs.isEmpty && pack.files == nil {
            let out = work.appendingPathComponent("core")
            let (counts, notes) = try convertCore(pack.folder, to: out)
            pack.core = counts
            pack.notes += notes.map(JSON.string)
            parts.append(("core", .string(try digest(out.appendingPathComponent("part.json").path))))
        }
        if sources.isEmpty && parts.isEmpty {
            if pack.files?.costumes == true { throw ModKitError("没有合格的衣装") }
            throw ModKitError(songs.isEmpty ? "没有可以使用的文件" : "没有合格的歌曲")
        }
        try require(!cancelled(), "已取消")
        let accepted = try pack.rows.filter { try $0["status"].text == "ok" }
        let retained = try previous.filter { try sources[$0["id"].text] == nil }
        let ledger: JSON = try ["format": .string("pjdios-device-ledger/1"), "songs": ledgerRows(retained + accepted)]
        var doc = try pack.report.merging(["format": .string("pjdios-device-pack/1"), "source": origin,
                                           "kit": base.doc["kit"], "imported": .string(imported)])
        if !parts.isEmpty { doc = try doc.merging(["parts": .object(parts)]) }
        try edit { update in
            try store(doc, replacing: old, ledger: ledger, costumes: costumes, work: work, update: &update,
                      preference: (pack.enabled, pack.pc != nil))
            for name in ["ledger.json", "mods.json", "Packs/" + pack.id + "/pack.json"] {
                written += try deviceSize(root.appendingPathComponent(name), directory: false)
            }
        }
        let count = pack.rows.count + pack.costumes.count + pack.items.count + pack.resources.count
            + pack.scenes.reduce(0) { $0 + $1.1 }
        progress("入库", count, count, written)
        return old == nil ? "imported" : "updated"

        func trialPack() throws {
            let tracks = try dress(pack.rows, owner: pack.id, wardrobe: wardrobe)
            let done = written
            var missing = [Unicode.Scalar]()
            try trial(tracks, work: work, sources: sources, written: &written,
                      progress: { progress($0, $1, $2, done) }, cancelled: cancelled) { missing = $0 }
            if !missing.isEmpty {
                let chars = String(String.UnicodeScalarView(missing.prefix(30)))
                let more = missing.count > 30 ? "…等 \(missing.count) 个" : ""
                pack.notes.append(.string("这些字字库里没有，会显示成方框：\(chars)\(more)"))
            }
        }

        func isolateFailures() throws {
            for (index, song) in songs.enumerated() where sources[song.id] != nil {
                progress("试合并", index, songs.count, written)
                try require(!cancelled(), "已取消")
                do {
                    let revision = try pack.rows[index]["revision"].text
                    if let other = revisions[revision] { throw ModKitError("\(song.id) 与 \(other) 的谱面完全重复") }
                    let track = try dress([pack.rows[index]], owner: pack.id, wardrobe: wardrobe)
                    try trial(track, work: work, sources: [song.id: work], written: &written, cancelled: cancelled)
                    revisions[revision] = "\(song.id)/pv-\(song.original)"
                } catch let error as ModKitError where error.message == "已取消" {
                    throw error
                } catch {
                    sources[song.id] = nil
                    pack.rows[index] = try song.rejected(slots[song.id]!, error)
                }
            }
        }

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
                                                      costumes: files.costumes, complete: allImagesMounted(base.doc),
                                                      step: step)
            pack.resources = try answer["resources"].items
            pack.skipped = try answer["skipped"].items
            pack.notes += try answer["notes"].items
            if let part { try save(part, to: out) }
        }
        return (parts, costumes)
    }

    func store(_ doc: JSON, replacing old: JSON?, ledger: JSON, costumes: JSON?, work: URL,
               update: inout DeviceUpdate, preference: (enabled: Bool, append: Bool) = (true, false)) throws {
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
        for key in ["costumes", "resources", "scenes", "core"] where doc.get("parts")?.get(key) != nil {
            try update.move(work.appendingPathComponent(key), to: "ready/\(key)/\(id)")
        }
        var ids = try order()
        if try packKind(doc) == .resources {
            if !ids.contains(where: { $0.utf8.elementsEqual(id.utf8) }) {
                ids.insert(id, at: preference.append ? ids.count : 0)
            }
        } else {
            ids.removeAll { $0.utf8.elementsEqual(id.utf8) }
        }
        var disabled = try disabledIDs()
        if preference.enabled { disabled.remove(id) } else { disabled.insert(id) }
        try update.saveMods(disabled: disabled, order: ids)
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
                       progress: (String, Int, Int) -> Void = { _,_,_ in }, cancelled: () -> Bool = { false },
                       missing: (([Unicode.Scalar]) -> Void)? = nil) throws {
        let output = work.appendingPathComponent("trial")
        defer { try? FileManager.default.removeItem(at: output) }
        try autoreleasepool {
            do {
                let selection = try DeviceSelection(songs)
                _ = try catalog.compose(root, out: output, choices: selection.choices, bindings: selection.bindings,
                                        labels: selection.labels, sources: sources, progress: progress,
                                        cancelled: cancelled, missing: missing)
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
    if found.isEmpty { try noMods(inventory(root.path), name: name) }
    return found.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
}

private func noMods(_ names: [String], name: String, archiveSize: Int? = nil) throws -> Never {
    if let archiveSize, archiveSize <= 1024 {
        throw ModKitError("\(name)是作者放的占位文件，里面没有 MOD，真正的文件要到作者写的地方下载")
    }
    let game = ["nsp", "xci", "nca", "nsz", "xcz"]
    if names.contains(where: { game.contains(($0 as NSString).pathExtension.lowercased()) }) {
        throw ModKitError(DeviceText.gameInside(name))
    }
    let dlls = names.filter { $0.lowercased().hasSuffix(".dll") }.map { ($0 as NSString).lastPathComponent }
    if !dlls.isEmpty { throw try ModKitError(dllMessage(dlls, name)) }
    throw ModKitError("\(name) 中找不到 config.toml 或 pack.json")
}

private func archivePackages(_ source: URL, size: Int, to output: URL, movies: Bool, pc: PCOrder?,
                             written: inout Int, cancelled: () -> Bool) throws -> [DevicePackage] {
    func check(_ count: Int) throws { try require(!cancelled(), "已取消") }
    let files = try readArchive(source, to: nil, want: { _ in true }, member: check)
    let names = files.map(\.name), roots = modRoots(names)
    if roots.isEmpty { try noMods(names, name: source.lastPathComponent, archiveSize: size) }
    let configs = Set(names.filter { name in
        let leaf = (name as NSString).lastPathComponent
        return leaf == "config.toml" || (leaf == "pack.json" && (roots.count > 1 || name != roots[0] + leaf))
    })
    let extracted = try readArchive(source, to: output, want: configs.contains, member: check)
    written = extracted.reduce(0) { $0 + $1.bytes }
    defer { if !extracted.isEmpty { try? FileManager.default.removeItem(at: output) } }
    var entries = [(String, PCOrder?)]()
    var seen = Set<String>()
    for prefix in roots {
        let folder = output.appendingPathComponent(prefix)
        let parent = folder.deletingLastPathComponent()
        if seen.contains(parent.path) { continue }
        let batch = try pcList(folder, single: true)
            ?? (parent.path == output.path || prefix.isEmpty ? nil : pcList(parent, single: roots.count == 1))
        if let batch {
            seen.insert(batch.folder.path)
            for (pack, order) in batch.packs {
                let path = pack.path.dropFirst(output.path.count + 1)
                entries.append((String(path) + "/", order))
            }
        } else {
            entries.append((prefix, nil))
        }
    }
    if entries.isEmpty { try noMods([], name: source.lastPathComponent) }
    return entries.map { prefix, order in
        let folder = output.appendingPathComponent(prefix)
        var pack = DevicePackage(folder, ready: names.contains(prefix + "pack.json"))
        pack.pc = order ?? pc
        for file in files where file.name.hasPrefix(prefix) {
            pack.directories.insert((file.name as NSString).deletingLastPathComponent)
            if pack.uses(String(file.name.dropFirst(prefix.count)), movies: movies) {
                pack.members.insert(file.name)
                pack.bytes += file.bytes
            }
        }
        return pack
    }
}

private struct DevicePackage {
    let folder: URL
    let config: Result<JSON, Error>?
    let corePack: Bool
    var members = Set<String>(), directories = Set<String>(), bytes = 0
    var pc: PCOrder?
    var enabled: Bool { pc?.enabled != false && (config == nil || (fields.get("enabled")?.truth ?? true)) }
    var id = ""
    var fields: JSON = [:]
    var files: DevicePackFiles?
    var rows = [JSON](), costumes = [JSON](), items = [JSON]()
    var resources = [JSON](), skipped = [JSON](), notes = [JSON]()
    var scenes = [(SceneKind, Int)]()
    var core: JSON?
    var prepared = [String: (song: DeviceSong, movie: Bool)]()
    var inspected = false

    init(_ folder: URL, ready: Bool) {
        self.folder = folder
        // A malformed config must reject only its own MOD.
        config = ready ? nil : Result { try toml(Data(contentsOf: folder.appendingPathComponent("config.toml"))) }
        if case .success(let fields) = config { corePack = isCore(fields) } else { corePack = false }
    }

    func uses(_ path: String, movies: Bool) -> Bool {
        if config == nil { return true }
        return corePack ? coreUses(path) : !unused(path, movies: movies)
    }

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
        if let core { info.append(("core", core)) }
        for (key, lines) in [("costumes", costumes), ("items", items), ("resources", resources),
                             ("skipped", skipped), ("notes", notes)] where !lines.isEmpty {
            info.append((key, .array(lines)))
        }
        if !scenes.isEmpty {
            info.append(("scenes", .object(scenes.map { ($0.0.rawValue, .int($0.1)) })))
        }
        return .object(info)
    }

    mutating func read(movies: Bool) throws -> [DeviceTrack] {
        let declaration = folder.appendingPathComponent("pack.json")
        var songs = [DeviceTrack]()
        if config == nil {
            fields = try JSON.read(declaration.path)
            id = fields.get("id")?.pythonString ?? ""
            let dlls = try inventory(folder.path).filter { $0.lowercased().hasSuffix(".dll") }.map { ($0 as NSString).lastPathComponent }
            if !dlls.isEmpty { throw try ModKitError(dllMessage(dlls, fields.get("name")?.pythonString ?? folder.lastPathComponent)) }
            let row = try inspectFolder(folder, declaration: fields)[0]
            songs = try [DeviceTrack(id: id, original: row["pv"].integer, fields: row["song"].fields, source: .ready(row["lock"].text))]
        } else {
            fields = try config!.get()
            id = packagePrefix(folder, config: fields)
            let (_, roots) = try sources(folder, config: fields, device: true)
            if case .array(let items) = fields.get("include"), items.count == 1, case .string(".") = items[0],
               !exists(folder.appendingPathComponent("rom")),
               try DeviceIntake.entries(in: folder).contains(where: { child in
                   let rom = child.appendingPathComponent("rom")
                   return try checkPlain(child.path) && exists(rom) && checkPlain(rom.path)
               }) {
                throw ModKitError(DeviceText.damagedConfig)
            }
            notes = try packNotes(folder, fields).map(JSON.string)
            if corePack {
                inspected = true
                return []
            }
            let pack = try DevicePackFiles(folder, config: fields, roots: roots, movies: movies)
            files = pack
            if try !existingFile(roots, "rom/mod_pv_db.txt").isEmpty {
                let tracks = try discoverSongs(folder, metadata: (fields,id), device: true) {
                    notes.append(.string($0))
                }
                try require(!tracks.isEmpty, "歌曲包没有可导入的歌曲")
                for var item in tracks {
                    if let id = edenID(item, pack) { item.pid = id }
                    songs.append(DeviceTrack(id: item.pid, original: item.pv, fields: item.song, source: .dml(item)))
                }
            }
            // A motion pack may bring a song table only to adjust an official song.
            let charted = songs.contains { $0.fields.keys.contains { $0.hasSuffix(".script_file_name") } }
            if !songs.isEmpty && !charted, try isPublic(pack) {
                songs = []
                notes.append(.string("歌曲表里没有谱面，里面的改动没有用上"))
            }
            fields = try fields.merging(["name": .string(pack.title)])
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

    func row(_ slot: JSON) -> JSON {
        ["id": .string(id), "original": .int(original), "slot": slot, "title": .string(fields["song_name"] ?? "")]
    }

    func rejected(_ slot: JSON, _ error: Error) throws -> JSON {
        var reason = [importReason(error)]
        if case .dml(let item) = source { reason += item.notes }
        return try row(slot).merging(["status": .string("rejected"), "reason": .string(reason.joined(separator: "；"))])
    }

    func convert(_ row: JSON, folder: URL, files: DevicePackFiles?, work: URL, media: URL) throws
        -> (JSON, (song: DeviceSong, movie: Bool)?) {
        let slot = try row["slot"]
        let (refs, sources) = originalCostumes()
        let choice: JSON, charts: JSON
        var background = [(String, JSON)](), scene: (song: DeviceSong, movie: Bool)?
        switch source {
        case .dml(let item):
            let files = files!, movies = work.appendingPathComponent("movies")
            let out = work.appendingPathComponent("ready/songs/" + id)
            var movie: (file: URL, info: JSON)?, notes = [String]()
            if files.movies {
                (movie, notes) = try deviceBackground(item, files: files, out: movies.appendingPathComponent(id))
            }
            // These two are converted as they always were, so that their scores carry over.
            let song = [dingzhen, doatz].contains(item.sourceHash) ? nil
                : try DeviceSong(item, files: files, movie: movie != nil,
                                 out: work.appendingPathComponent("converted/\(id)/pack"))
            let job = try SongConversion(song?.item ?? item, slot: slot, root: work, bindings: sources,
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

    private func originalCostumes() -> (JSON, [String: Int]) {
        var refs = [(String, JSON)](), sources = [String: Int]()
        for (key, value) in fields.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) })
            where key.hasSuffix(".costume") || key.hasSuffix(".pv_costume") {
            let actor = String(key[..<key.lastIndex(of: ".")!])
            let role = fields[actor + ".chara"] ?? "None"
            let source = decimalCostume(fields[actor + ".pv_costume"] ?? value) ?? 0
            refs.append((key, ["character": .string(role), "source": .int(source)]))
            sources[key] = source
        }
        return (.object(refs), sources)
    }
}
