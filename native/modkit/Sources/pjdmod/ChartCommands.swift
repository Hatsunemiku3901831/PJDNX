import Foundation
import PJDModKit

extension DSCReport {
    func response(imported: Bool) -> JSON {
        var fields: [(String, JSON)] = [
            ("header", .int(header)), ("declared_format", declaredFormat.map(JSON.int) ?? .null),
            ("targets", .int(targets)), ("end_ticks", .int(end)), ("music_ticks", .int(music)),
            ("movie_ticks", .array(movies.map(JSON.int))), ("ticks_per_second", .int(100000)),
            ("lyric_ids", .array(lyrics.map(JSON.int))),
            ("opcodes", .array(counts.sorted { $0.key < $1.key }.map { .array([.int($0.key), .int($0.value)]) })),
            ("review", .array(review.map(JSON.string))),
        ]
        if imported { fields.append(("approved_reviews", .array(approved.map(JSON.string)))) }
        return .object(fields)
    }
}

let chartCommands: [String: Operation] = [
    "dsc-inspect-dsc": { request in
        let declared: Int?
        if case .null = try request["declared_format"] { declared = nil }
        else { declared = try request["declared_format"].integer }
        let times = Set(try request["reviewed_time"].items.map { try $0.text })
        return try inspectDSC(request.bytes("data"), declared, source: request["source"].text,
                              movieOnly: request["movie_only"].boolean, reviewedTime: times).response(imported: false)
    },
    "import-charts-inspect-import": { request in
        try inspectImport(request.bytes("data"), request["declared"].integer,
                          source: request["source"].text).response(imported: true)
    },
    "import-charts-revise-charts": { request in
        var files = try request["files"].fields.mapValues { URL(fileURLWithPath: $0) }
        let edits = try reviseCharts(&files, folder: request.url("folder"))
        return ["changes": .array(edits)]
    },
]
