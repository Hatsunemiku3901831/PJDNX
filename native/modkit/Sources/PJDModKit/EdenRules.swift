import Foundation

struct EdenChart {
    let id: String, notes: String, revision: String
}

let edenRows = try! tables["eden"].items.map { row in
    let fields = try row.items
    let chart = try EdenChart(id: fields[1].text, notes: fields[3].text, revision: fields[4].text)
    return try (slot: fields[0].integer, pv: fields[2].integer, chart: chart)
}

let edenCharts: [Int: [EdenChart]] = Dictionary(grouping: edenRows, by: \.pv).mapValues { $0.map(\.chart) }

func chartFingerprint(_ chart: Data) throws -> String {
    var tick = Data.words([0]), body = Data()
    for (op, words) in try chartCommands(chart) {
        switch op {
        case 1: tick = try words.part(4, 4)
        case 6, 25, 26, 28, 58, 65:
            body.append(tick)
            body.append(words)
        default: break
        }
    }
    return String(sha256(body).prefix(16))
}

func edenID(_ song: DMLSong, _ files: DevicePackFiles, table: [Int: [EdenChart]] = edenCharts) -> String? {
    guard let charts = table[song.pv] else { return nil }
    for (key, given) in song.song where key.hasPrefix("difficulty.") && key.hasSuffix(".script_file_name") {
        let source = String(given.lowercased().trimmingPrefix("rom/"))
        guard files.files[source] != nil, let notes = try? chartFingerprint(files.read(source)) else { continue }
        if let chart = charts.first(where: { $0.notes == notes }) { return chart.id }
    }
    return nil
}
