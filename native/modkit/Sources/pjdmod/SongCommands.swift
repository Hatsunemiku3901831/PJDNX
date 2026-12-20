import Foundation
import PJDModKit

extension JSON {
    var bindings: [String:Int] {
        get throws {
            try Dictionary(uniqueKeysWithValues: self["bindings"].pairs.map { ($0.0, try $0.1["costume"].integer) })
        }
    }

    func urls(_ key: String) throws -> [String:URL] {
        try self[key].fields.mapValues { URL(fileURLWithPath: $0) }
    }

    func conversion() throws -> SongConversion {
        let pv = try self["pv"].integer
        guard let item = try discoverSongs(url("folder")).first(where: { $0.pv == pv }) else {
            throw ModKitError("missing PV \(pv)")
        }
        return try SongConversion(item, slot: self["slot"], root: url("root"), bindings: bindings)
    }
}

private func ordered(_ data: JSON) throws -> JSON {
    try .array(data.pairs.map { .array([.string($0.0),$0.1]) })
}

let songCommands: [String: Operation] = [
    "features-dependency": { request in
        try dependency(request["name"], enabled: Set(request["enabled"].strings))
        return [:]
    },
    "features-dll-message": { request in
        try ["message": .string(dllMessage(request["names"].strings, request["package"].text))]
    },
    "song-import-sources": { request in
        let (config, roots) = try sources(request.url("folder"))
        return ["config": config, "roots": .strings(roots.map(\.path))]
    },
    "song-import-discover": { request in
        let songs = try discoverSongs(request.url("folder"))
        return ["songs": .array(songs.map { ["pid": .string($0.pid), "pv": .int($0.pv), "song": .fields($0.song)] })]
    },
    "song-import-inputs": { request in
        let job = try request.conversion()
        return ["cover": .string(job.cover.path), "audio": .string(job.audio.path), "end_ticks": .int(job.end)]
    },
    "song-import-convert": { request in
        try request.conversion().convert(movie:request.url("movie"), report:request["report"], out:request.output)
    },
    "fixed-safe-file": { try ["role": .string(safeFile($0["path"]))] },
    "fixed-analyze-charts": { request in
        let entries = try request["song"].items.map { item in (try item.items[0].text,try item.items[1].text) }
        let charts = try analyzeCharts(entries, files: request.urls("blobs"), name:request["name"].text,
                                       longLyrics:request["long_lyrics"].boolean, geometry:request["geometry"].boolean,
                                       controls:request["controls"].boolean)
        return try ["charts": ordered(charts)]
    },
    "fixed-audio-info": { request in
        try ["alternates": ordered(audioInfo(request["song"].fields, files:request.urls("files")))]
    },
    "fixed-load-pack": { request in
        let loaded = try loadPack(request.url("root"), choice:request["choice"], bindings:request.bindings)
        try loaded.part.write(to: request.url("partPath"))
        try loaded.art.archive.write(to: request.url("coverPath"))
        try loaded.art.thumbnail.write(to: request.url("thumbsPath"))
        let resources = loaded.resources.map { ($0.key, JSON.strings([$0.value.0.path, $0.value.1])) }
        return ["catalog":loaded.catalog, "resources":.object(resources),
                "pv":.int(loaded.art.source), "slot":.int(loaded.art.target)]
    },
]
