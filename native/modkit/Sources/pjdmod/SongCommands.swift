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
]
