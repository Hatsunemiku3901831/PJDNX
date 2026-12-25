import Foundation

func isCore(_ config: JSON) -> Bool {
    config.get("name")?.pythonString == "Eden Project - Core"
}

func convertCore(_ folder: URL, to out: URL) throws -> (counts: JSON, notes: [String]) {
    let (lyrics, unread) = try edenLyrics(folder.appendingPathComponent("lyrics_eden"))
    try require(!lyrics.isEmpty, "没有可以使用的歌词")
    let rows = lyrics.map { pv, lines in
        (String(pv), JSON.array(lines.map { .array([.int($0.tick), .string($0.text)]) }))
    }
    let part: JSON = ["format": .string("pjdios-device-core/1"), "lyrics": .object(rows)]
    try part.save(out.appendingPathComponent("part.json").path)
    var notes = [String]()
    if !unread.isEmpty {
        let names = unread.prefix(5).joined(separator: "、") + (unread.count > 5 ? "…" : "")
        notes.append("\(unread.count) 个歌词文件读不了：\(names)")
    }
    return (["lyrics": .int(lyrics.count)], notes)
}

struct EdenCore {
    let lyrics: [Int: [(tick: Int, text: String)]]
    let songs: Set<String>

    init(_ folder: URL, songs: Set<String>) throws {
        let part = try JSON.read(folder.appendingPathComponent("part.json").path)
        var lyrics = [Int: [(Int, String)]]()
        for (pv, lines) in try part["lyrics"].pairs {
            lyrics[Int(pv)!] = try lines.items.map {
                let pair = try $0.items
                return try (pair[0].integer, pair[1].text)
            }
        }
        self.lyrics = lyrics
        self.songs = songs
    }

    func addLyrics(to additions: inout Additions) throws -> (charts: [String: Data], slots: Set<Int>) {
        var charts = [String: Data](), slots = Set<Int>()
        for (index, song) in additions.identities.enumerated() {
            let key = song.key.split(separator: "/"), slot = song.slot
            guard songs.contains(String(key[0])), let lines = lyrics[Int(key[1].dropFirst(3))!] else { continue }
            var fields = additions.fields[slot]!
            guard let extreme = fields["difficulty.extreme.0.script_file_name"] else { continue }
            var sources = [String: CoreChart]()
            for (field, name) in fields where field.hasSuffix(".script_file_name") {
                let path = "rom_switch/" + name
                if let (url, _) = additions.media[path] { sources[path] = try CoreChart(url) }
            }
            guard let reference = sources["rom_switch/" + extreme],
                  sources.values.contains(where: { !$0.hasLyrics }) else { continue }
            let numbers = try numberLyrics(lines, slot: slot, fields: &fields, part: &additions.parts[index])
            for (path, source) in sources {
                let shift = source.start - reference.start
                charts[path] = try lyricChart(source.data, numbers.map { (max(0, $0.tick + shift), $0.number) })
                additions.media[path] = nil
            }
            additions.fields[slot] = fields
            slots.insert(slot)
        }
        return (charts, slots)
    }
}

private struct CoreChart {
    let data: Data
    var start = 0, hasLyrics = false

    init(_ file: URL) throws {
        data = try Data(contentsOf: file)
        var time = 0
        for command in try chartCommands(data) {
            switch command.op {
            case 1: time = try command.words.word(4)
            case 24:
                if try Int32(truncatingIfNeeded: command.words.word(4)) > 0 { hasLyrics = true }
            case 25: start = time
            default: break
            }
        }
    }
}

private func numberLyrics(_ lines: [(tick: Int, text: String)], slot: Int, fields: inout SongFields,
                          part: inout Data) throws -> [(tick: Int, number: Int)] {
    let prefix = try pvName(slot) + "."
    fields = fields.filter { !$0.key.hasPrefix("lyric") }
    var result = Data(), seen = [Data: Int]()
    var numbers = [(Int, Int)]()
    for (tick, text) in lines {
        let bytes = Data(text.utf8)
        if !text.isEmpty && seen[bytes] == nil {
            let number = seen.count + 1, key = String(format: "lyric.%03d", number)
            seen[bytes] = number
            fields[key] = text
            result.append(contentsOf: "\(prefix)\(key)=\(text)\r\n".utf8)
        }
        numbers.append((tick, seen[bytes] ?? 0))
    }
    for row in part.lines(keepingEnds: true) where !row.starts(with: (prefix + "lyric").utf8) {
        result.append(row)
    }
    part = result
    return numbers
}

func coreUses(_ path: String) -> Bool {
    let name = path.lowercased()
    return name == "config.toml" || name == "rom/mod_pv_db.txt"
        || (name.hasPrefix("lyrics_eden/") && name.hasSuffix(".toml"))
}
