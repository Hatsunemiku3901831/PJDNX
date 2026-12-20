import Foundation

extension SongConversion {
    package func convert(media: URL, movies: URL, out: URL) throws -> JSON {
        let directory = media.appendingPathComponent(item.pid)
        let movie = directory.appendingPathComponent("movie.mp4")
        let cached = directory.appendingPathComponent("report.json")
        if (try? cached.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let report = try JSON.read(cached.path)
            if try report.get("end_ticks")?.matches(.int(end)) == true,
               try report.get("cover_sha256")?.matches(.string(digest(cover.path))) == true,
               try report.get("ogg_sha256")?.matches(.string(digest(audio.path))) == true,
               (try? movie.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
               try report.get("movie_sha256")?.matches(.string(digest(movie.path))) == true {
                return try convert(movie: movie, report: report, out: out)
            }
        }
        let fresh = movies.appendingPathComponent(item.pid)
        let report = try prepareMovie(cover, ogg: audio, endTicks: end, out: fresh, repeatStill: true)
        return try convert(movie: fresh.appendingPathComponent("movie.mp4"), report: report, out: out)
    }
}

extension MergeInputs {
    package func prepare(_ root: URL, selection: JSON, pending: JSON, media: URL, movies: URL) throws -> JSON {
        let (choices, labels) = try Self.convertSelection(root, selection: selection, pending: pending, media: media, movies: movies)
        return try prepare(root, selection: selection, choices: choices, labels: labels)
    }

    package static func convertSelection(_ root: URL, selection: JSON, pending: JSON, media: URL, movies: URL)
        throws -> ([JSON], [String:String]) {
        var choices = [JSON](), labels = [String:String]()
        var folders = [Data:[Int:DMLSong]]()
        for row in try selection["songs"].items {
            let pid = try row["id"].text, pv = try row["original"].integer, slot = try row["slot"]
            let source = try row["source"].text, input = try pending[pid]
            labels[pid] = "\(source) PV\(pv)"
            let folder = try URL(fileURLWithPath: input["folder"].text)
            do {
                let choice = try autoreleasepool { () throws -> JSON in
                    if let lock = input.get("lock") {
                        return try convertReady(folder, pid: pid, root: root, slot: slot.integer, lock: lock.text)
                    }
                    let path = Data(folder.path.utf8)
                    if folders[path] == nil {
                        folders[path] = try Dictionary(uniqueKeysWithValues: discoverSongs(folder).map { ($0.pv, $0) })
                    }
                    guard let item = folders[path]?[pv] else { throw ModKitError("missing PV \(pv)") }
                    let bindings = try selection["moduleBindings"].get(pid)?.costumes ?? [:]
                    let job = try SongConversion(item, slot: slot, root: root, bindings: bindings)
                    return try job.convert(media: media, movies: movies, out: root.appendingPathComponent("ready/songs/" + pid))
                }
                choices.append(choice)
            } catch {
                let reason = (error as? ModKitError)?.message ?? error.localizedDescription
                throw ModKitError("\(source) / PV\(pv) 转制失败，\(reason)")
            }
        }
        return (choices, labels)
    }
}
