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
                try extractArchive(source, to: folder) { bytes, count in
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
        for folder in packages {
            var pack = DevicePackage(folder: folder)
            do {
                let songs = try pack.read()
                let result = try receive(songs, pack: &pack, origin: origin, media: media, imported: imported,
                                         written: &written, progress: progress, cancelled: cancelled)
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
                         imported: String, written: inout Int, progress: DeviceProgress, cancelled: () -> Bool) throws -> String {
        let work = try temporary()
        defer { try? FileManager.default.removeItem(at: work) }
        let previous = try ledger(), all = try packages()
        let old = try all.first { try $0["id"].text == pack.id }
        let others = try all.filter { try $0["id"].text != pack.id }
        let request: [JSON] = songs.map { ["id": .string($0.id), "original": .int($0.original)] }
        progress("检查", 0, songs.count, written)
        let plan = try base.allocate(ledger: previous, songs: request)
        let slots = try Dictionary(uniqueKeysWithValues: plan["songs"].items.map { (try $0["id"].text, try $0["slot"]) })
        var revisions = [String:String]()
        for other in others {
            for song in try other["songs"].items where try song["status"].text == "ok" {
                revisions[try song["revision"].text] = try "\(song["id"].text)/pv-\(song["original"].integer)"
            }
        }
        progress("检查", songs.count, songs.count, written)
        var sources = [String:URL]()
        for (index, song) in songs.enumerated() {
            progress("转制", index, songs.count, written)
            try require(!cancelled(), "已取消")
            let row: JSON = ["id": .string(song.id), "original": .int(song.original), "slot": slots[song.id]!,
                             "title": .string(song.fields["song_name"] ?? "")]
            do {
                let entry: JSON
                do {
                    entry = try autoreleasepool {
                        try song.convert(row, folder: pack.folder, work: work, media: media)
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
                pack.rows.append(try row.merging(["status": .string("rejected"), "reason": .string(importReason(error))]))
            }
        }
        try require(!cancelled(), "已取消")
        try require(!sources.isEmpty, "没有合格的歌曲")
        progress("试合并", songs.count, songs.count, written)
        try trial(enabledSongs(others) + pack.rows, work: work, sources: sources, written: &written)
        try require(!cancelled(), "已取消")
        let accepted = try pack.rows.filter { try $0["status"].text == "ok" }
        let retained = try previous.filter { try sources[$0["id"].text] == nil }
        let doc = try pack.report.merging(["format": .string("pjdios-device-pack/1"), "source": origin,
                                           "kit": base.doc["kit"], "imported": .string(imported)])
        try edit { update in
            try update.save(["format": .string("pjdios-device-ledger/1"), "songs": ledgerRows(retained + accepted)],
                            as: "ledger.json")
            if let old { try update.removePack(old) }
            for song in accepted {
                let path = try "ready/songs/" + song["id"].text
                try update.move(work.appendingPathComponent(path), to: path)
            }
            let directory = work.appendingPathComponent("pack")
            try doc.save(directory.appendingPathComponent("pack.json").path)
            try update.move(directory, to: "Packs/" + pack.id)
            try update.saveDisabled(disabledIDs().subtracting([pack.id]))
            for name in ["ledger.json", "mods.json", "Packs/" + pack.id + "/pack.json"] {
                written += try deviceSize(root.appendingPathComponent(name), directory: false)
            }
        }
        progress("入库", songs.count, songs.count, written)
        return old == nil ? "imported" : "updated"
    }

    private func conversionBytes(_ id: String, work: URL) throws -> Int {
        var bytes = 0
        for part in ["ready/songs", "converted", "movies"] {
            let output = work.appendingPathComponent(part + "/" + id)
            if exists(output) { bytes += try deviceSize(output, directory: true) }
        }
        return bytes
    }

    private func trial(_ songs: [JSON], work: URL, sources: [String:URL], written: inout Int) throws {
        let output = work.appendingPathComponent("trial")
        defer { try? FileManager.default.removeItem(at: output) }
        try autoreleasepool {
            do {
                let selection = try DeviceSelection(songs)
                _ = try catalog.compose(root, out: output, choices: selection.choices, bindings: selection.bindings,
                                        labels: selection.labels, sources: sources)
            } catch {
                if exists(output) { written += try deviceSize(output, directory: true) }
                throw error
            }
            written += try deviceSize(output, directory: true)
        }
    }
}

private func importReason(_ error: Error) -> String {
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
    var rows = [JSON]()
    var inspected = false

    var report: JSON {
        var info: [(String,JSON)] = [("id", .string(id))]
        for key in ["name", "author", "version"] { info.append((key,.string(fields.get(key)?.pythonString ?? ""))) }
        if inspected { info.append(("songs",.array(rows))) }
        return .object(info)
    }

    mutating func read() throws -> [DeviceTrack] {
        let declaration = folder.appendingPathComponent("pack.json")
        let songs: [DeviceTrack]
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
            let tracks = try discoverSongs(folder, metadata: (fields,id))
            try require(!tracks.isEmpty, "歌曲包没有可导入的歌曲")
            songs = tracks.map { DeviceTrack(id: $0.pid, original: $0.pv, fields: $0.song, source: .dml($0)) }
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

    func convert(_ row: JSON, folder: URL, work: URL, media: URL) throws -> JSON {
        let slot = try row["slot"]
        let entries = fields.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
        let refs = try costumeBindings(entries, source: "\(folder.lastPathComponent) PV\(original)")
        let choice: JSON, charts: JSON
        switch source {
        case .dml(let item):
            let job = try SongConversion(item, slot: slot, root: work, bindings: refs.costumes)
            choice = try job.convert(media: media, movies: work.appendingPathComponent("movies"),
                                     out: work.appendingPathComponent("ready/songs/" + id))
            charts = job.charts
        case .ready(let lock):
            choice = try convertReady(folder, pid: id, root: work, slot: slot.integer, lock: lock)
            charts = try JSON.read(folder.appendingPathComponent("songs.json").path).items[0]["charts"]
        }
        let identity = try SongIdentity(["slot": slot, "key": .string("\(id)/pv-\(original)"), "charts": charts])
        return try row.merging(["status": .string("ok"), "lock": choice["lock"], "revision": .string(identity.revision),
                                "charts": charts, "bindings": refs])
    }
}
