import Foundation

private let buttons = Set(try! tables["dsc"]["_BUTTONS"].items.map { try $0.integer })

func packNotes(_ folder: URL, _ config: JSON) throws -> [String] {
    var seen = Set<String>()
    var notes = try dllNames(folder, config)
        .map { ($0.replacing("\\", with: "/") as NSString).lastPathComponent }
        .sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        .map { name in
            switch name.lowercased() {
            case "editeffect.dll", "editmot.dll", "opdplus.dll", "opdplaygen.dll",
                 "expatch.dll", "leaderboardblocker.dll", "pv701.dll":
                "PC 插件 \(name) 用不上，已忽略"
            case "xsongpack.dll": "PC 插件 XSongPack.dll 不会运行，会少粒子、反射和字幕"
            default: "PC 插件 \(name) 不会运行，靠它的效果会没有"
            }
        }
    for key in ["dependencies", "depends", "dependency"] {
        for value in try config.get(key)?.items ?? [] where (try? dependency(value, enabled: enabledMods)) == nil {
            notes.append("作者写明要先装《\(value.pythonString)》")
        }
    }
    return notes
}

struct DeviceSong {
    let item: DMLSong
    let dropped: SongFields
    let movieOnly: Bool
    let charts: [(source: String, name: String)]
    let sources: [String: String]
    let notes: [String]

    init(_ item: DMLSong, files: DevicePackFiles, movie: Bool, out: URL) throws {
        let name = try pvName(item.pv)
        var kept = SongFields(), dropped = SongFields()
        for (key, var value) in item.song where !key.hasPrefix("difficulty.encore.") && !key.hasPrefix("movie_") {
            if key.hasPrefix("lyric") {
                while value.last == " " || value.last == "\t" { value.removeLast() }
            }
            // resource() also returns nil for accepted fields that need no rewriting.
            let accepted = key != "pre_play_script" && (try? resource(key, value, name, name, "") ?? "") != nil
            if accepted { kept[key] = value } else { dropped[key] = value }
        }
        let picked = try PickedCharts(&kept, song: item.song, name: name, files: files, movie: movie, out: out)
        kept["movie_file_name"] = "rom/movie/\(name).mp4"
        kept["movie_surface"] = "FRONT"
        kept["movie_pv_type"] = "ONLY"
        let art = try deviceArt(item.roots, pv: item.pv)
        try art.cover.writeFile(out.appendingPathComponent("rom/2d/spr_sel_\(name.replacing("_", with: "")).farc"))
        try art.thumbs.writeFile(out.appendingPathComponent("rom/2d/spr_sel_pvtmb.farc"))
        try copyAudio(kept, files: files, out: out)
        let keys = kept.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        let fragment = Data(keys.map { "\(name).\($0)=\(kept[$0]!)\r\n" }.joined().utf8)
        self.item = DMLSong(pid: item.pid, pv: item.pv, song: kept, config: item.config, roots: [out],
                            sourceHash: item.sourceHash, fragment: fragment, keys: keys)
        self.dropped = dropped
        movieOnly = item.song["movie_pv_type"] == "ONLY"
        charts = picked.charts
        sources = picked.sources
        notes = picked.notes
    }
}

private struct PickedCharts {
    var charts = [(source: String, name: String)](), sources = [String: String](), notes = [String]()

    init(_ kept: inout SongFields, song: SongFields, name: String, files: DevicePackFiles, movie: Bool,
         out: URL) throws {
        for level in ["easy", "normal", "hard", "extreme"] {
            let stem = "difficulty.\(level)."
            var rows = [SongFields](), editions = Set<String>()
            let length = kept.removeValue(forKey: stem + "length") ?? "0"
            guard let n = Int(length.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw ModKitError("invalid \(stem)length")
            }
            // An author-supplied negative length must produce an empty sequence.
            for i in stride(from: 0, to: n, by: 1) {
                var row = kept.take("\(stem)\(i).")
                let given = song["\(stem)\(i).script_file_name"] ?? ""
                let source = String(given.lowercased().trimmingPrefix("rom/"))
                if files.files[source] == nil { continue }
                // A row may borrow another difficulty's chart or carry another song's number.
                let path = row["script_file_name"] ?? "rom/script/\(name)_\(level)_row\(i).dsc"
                row["script_file_name"] = path
                let chart = try files.read(source)
                if let reason = try refusal(chart, &row, editions) {
                    if !notes.contains("\(level)：\(reason)") { notes.append("\(level)：\(reason)") }
                    continue
                }
                editions.insert(row["edition"]!)
                row["script_format"] = String(format: "0x%08x", try chart.word(0))
                let background = try backgroundChart(chart, movie: movie)
                try background.writeFile(out.appendingPathComponent(path))
                charts.append((source, path))
                if background != chart { sources[path] = sha256(chart) }
                rows.append(row)
            }
            for (i, row) in rows.enumerated() {
                for (key, value) in row { kept["\(stem)\(i).\(key)"] = value }
            }
            kept[stem + "length"] = String(rows.count)
        }
        if charts.isEmpty { throw ModKitError(notes.isEmpty ? "没有谱面文件" : notes.joined(separator: "；")) }
    }
}

private func refusal(_ chart: Data, _ row: inout SongFields, _ editions: Set<String>) throws -> String? {
    let types = Set(try chartCommands(chart).filter { $0.op == 6 }.map { try $0.words.word(4) })
    if types.isEmpty { return "谱面里没有音符" }
    if !types.isSubset(of: buttons) { return "用了 New Classics 的新音符" }
    guard var edition = row["edition"] else { throw ModKitError("missing edition") }
    if editions.contains(edition), row["attribute.extra"] == "1" {
        edition = "1"
        row["edition"] = edition
    }
    guard let number = Int(edition.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        throw ModKitError("invalid edition")
    }
    return editions.contains(edition) || number > 1 ? "版次 \(edition) 用不上" : nil
}

private func copyAudio(_ song: SongFields, files: DevicePackFiles, out: URL) throws {
    let audio = song.filter { key, _ in
        key == "song_file_name" || (key.hasPrefix("another_song.") && key.hasSuffix(".song_file_name"))
    }
    for path in Set(audio.values) {
        // A missing one is reported by the importer, as for any other pack.
        guard let file = files.files[path.dropFirst(4).lowercased()] else { continue }
        let target = out.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file.url, to: target)
    }
}

func deviceBackground(_ item: DMLSong, files: DevicePackFiles, out: URL) throws
    -> (movie: (file: URL, info: JSON)?, notes: [String]) {
    var candidates = [String]()
    let given = (item.song["movie_file_name"] ?? "").lowercased().trimmingPrefix("rom/")
    if !given.isEmpty {
        let stem = given[..<(given.lastIndex(of: ".") ?? given.endIndex)]
        candidates = [String(given), stem + ".usm", stem + ".mp4"]
    }
    let name = try "movie/" + pvName(item.pv)
    candidates += [name + ".usm", name + ".mp4"]
    var seen = Set<String>(), notes = [String]()
    for key in candidates where seen.insert(key).inserted {
        guard let source = files.files[key]?.url else { continue }
        let movie = out.appendingPathComponent("movie.mp4")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        do {
            return ((movie, try deviceMovie(source, to: movie)), [])
        } catch {
            notes.append("影片放不了：\(importReason(error))")
        }
    }
    return (nil, notes)
}

func movieNotes(_ charts: JSON, _ info: JSON) throws -> [String] {
    let start = try charts.pairs[0].1["movie_ticks"].items[0].integer
    let short = try Double(chartEnd(charts) - start) / 100000 - Double(info["milliseconds"].integer) / 1000
    let shape = try Double(info["width"].integer) / Double(info["height"].integer)
    var notes = [String]()
    if short > 0.5 { notes.append(String(format: "影片比歌短 %.1f 秒，放完以后背景是黑的", short)) }
    if abs(shape - 16 / 9) > 0.02 { notes.append("影片不是 16:9，会被拉宽") }
    return notes
}

private extension SongFields {
    mutating func take(_ prefix: String) -> SongFields {
        var rows = SongFields()
        for key in keys where key.hasPrefix(prefix) {
            rows[String(key.dropFirst(prefix.count))] = removeValue(forKey: key)
        }
        return rows
    }
}
