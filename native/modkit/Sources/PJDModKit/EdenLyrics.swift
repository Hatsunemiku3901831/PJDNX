import Foundation

func edenLyrics(_ folder: URL) throws -> (songs: [Int: [(tick: Int, text: String)]], unread: [String]) {
    guard exists(folder) else { return ([:], []) }
    var files = [Int: [String: URL]](), songs = [Int: [(Int, String)]](), unread = [String]()
    for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
        guard let match = name.wholeMatch(of: #/([0-9]+)_(cn|jp)\.toml/#), let pv = Int(match.1) else { continue }
        files[pv, default: [:]][String(match.2)] = folder.appendingPathComponent(name)
    }
    for (pv, versions) in files {
        for language in ["cn", "jp"] {
            guard let file = versions[language] else { continue }
            if let lines = try? readLyrics(file) {
                songs[pv] = lines
                break
            }
            unread.append(file.deletingPathExtension().lastPathComponent)
        }
    }
    return (songs, unread.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
}

private func readLyrics(_ file: URL) throws -> [(Int, String)] {
    let doc = try toml(Data(contentsOf: file))
    let offset = try doc.get("offset").map { try lyricTick($0.text) } ?? 0
    var lines = [Int: String](), seen = Set<Data>()
    for line in try doc["lyrics"].items {
        let tick = try lyricTick(line["time"].text) + offset
        var text = try line["text"].text.replacing("\r\n", with: " ").replacing("\n", with: " ")
            .replacing("\r", with: " ")
        while text.last == " " || text.last == "\t" { text.removeLast() }
        try require(text.utf8.count <= 255, "lyric exceeds 255 bytes")
        if !text.isEmpty { seen.insert(Data(text.utf8)) }
        lines[tick] = text
    }
    try require(!lines.isEmpty && seen.count <= 149, "invalid lyric count")
    return lines.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
}

private func lyricTick(_ time: String) throws -> Int {
    guard let m = time.wholeMatch(of: #/([01][0-9]|2[0-3]):([0-5][0-9]):([0-5][0-9])(?:\.([0-9]+))?/#) else {
        throw ModKitError("invalid lyric time")
    }
    let seconds = (Int(m.1)! * 60 + Int(m.2)!) * 60 + Int(m.3)!
    let micros = Int(((m.4 ?? "") + "000000").prefix(6))!
    return (seconds * 1_000_000 + micros + 5) / 10
}

func lyricChart(_ chart: Data, _ lines: [(tick: Int, number: Int)]) throws -> Data {
    var out = try Data(chart.part(0, 4)), pending = lines[...]
    for command in try chartCommands(chart) where command.op != 24 {
        if command.op == 1 {
            let tick = try command.words.word(4)
            while let next = pending.first, next.tick < tick {
                out.append(.words([1, next.tick, 24, next.number, 0xffffffff]))
                pending.removeFirst()
            }
        }
        out.append(command.words)
    }
    return out
}
