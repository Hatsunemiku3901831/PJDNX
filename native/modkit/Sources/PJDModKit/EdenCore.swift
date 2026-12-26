import Foundation

func isCore(_ config: JSON) -> Bool {
    config.get("name")?.pythonString == "Eden Project - Core"
}

typealias CorePin = (pv: Int, file: String, sha256: String)
private let corePins: [CorePin] = try! baseTables["voices"].items[1].items.map {
    let row = try $0.items
    return try (row[0].integer, row[1].text, row[2].text)
}
private let coreAudio = Set(corePins.map { "rom/sound/song/" + $0.file })

func convertCore(_ folder: URL, to out: URL, pins: [CorePin] = corePins) throws -> (counts: JSON, notes: [String]) {
    let (lyrics, unread) = try edenLyrics(folder.appendingPathComponent("lyrics_eden"))
    let (voices, skipped) = try coreVoices(folder, to: out, pins: pins)
    try require(!lyrics.isEmpty || !voices.isEmpty, "没有可以使用的歌词和另唱")
    let rows = lyrics.map { pv, lines in
        (String(pv), JSON.array(lines.map { .array([.int($0.tick), .string($0.text)]) }))
    }
    let part: JSON = ["format": .string("pjdios-device-core/1"), "lyrics": .object(rows), "voices": .array(voices)]
    try part.save(out.appendingPathComponent("part.json").path)
    var counts: JSON = ["lyrics": .int(lyrics.count)]
    if !voices.isEmpty { counts = try counts.merging(["voices": .int(voices.count)]) }
    var notes = [String]()
    if !unread.isEmpty {
        let names = unread.prefix(5).joined(separator: "、") + (unread.count > 5 ? "…" : "")
        notes.append("\(unread.count) 个歌词文件读不了：\(names)")
    }
    if skipped > 0 { notes.append("另有 \(skipped) 条原版歌的另唱没有核对过节奏，没有收") }
    return (counts, notes)
}

private func coreVoices(_ folder: URL, to out: URL, pins: [CorePin]) throws -> ([JSON], Int) {
    let files = try inventory(folder.path)
    guard let db = files.first(where: { $0.lowercased() == "rom/mod_pv_db.txt" }) else { return ([], 0) }
    let data = try Data(contentsOf: folder.appendingPathComponent(db), options: .alwaysMapped)
    guard let songs = try? parsePV(data, db, skip: { _ in }).songs else { return ([], 0) }
    let slots = songs.mapValues { song in
        song.compactMap { key, path -> (Int, String)? in
            guard let match = key.wholeMatch(of: #/another_song\.([1-9][0-9]*)\.song_file_name/#),
                  let index = Int(match.1) else { return nil }
            return (index, path.lowercased())
        }.sorted { $0.0 < $1.0 }
    }
    let allowed = try presetTables["allowed"].strings
    var voices = [JSON]()
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for pin in pins {
        let path = "rom/sound/song/" + pin.file
        guard let (index, _) = slots[pin.pv]?.first(where: { $0.1 == path }),
              let file = files.first(where: { $0.lowercased() == path }) else { continue }
        let source = folder.appendingPathComponent(file)
        guard try digest(source.path) == pin.sha256 else { continue }
        try FileManager.default.copyItem(at: source, to: out.appendingPathComponent(pin.file))
        let prefix = "another_song.\(index)."
        let fields = allowed.compactMap { key in songs[pin.pv]![prefix + key].map { (key, JSON.string($0)) } }
        voices.append(["pv": .int(pin.pv), "file": .string(pin.file), "sha256": .string(pin.sha256),
                       "fields": .object(fields)])
    }
    return (voices, slots.values.reduce(0) { $0 + $1.count } - voices.count)
}

struct EdenCore {
    let lyrics: [Int: [(tick: Int, text: String)]]
    let songs: Set<String>
    let voices: [(pv: Int, file: String, sha256: String, fields: SongFields, source: URL)]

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
        voices = try (part.get("voices")?.items ?? []).map {
            let file = try $0["file"].text
            return try ($0["pv"].integer, file, $0["sha256"].text, $0["fields"].fields,
                        folder.appendingPathComponent(file))
        }
    }

    func addVoices(to db: Data) throws -> Data {
        var added = VoiceRows()
        for (pv, group) in Dictionary(grouping: voices, by: \.pv) {
            let original = try Dictionary(uniqueKeysWithValues: oneVoiceSong(db, pv: pv))
            let prefix = try pvName(pv) + ".another_song."
            func append(_ field: String, _ value: String) {
                added.append((Data((prefix + field).utf8), Data(value.utf8)))
            }
            append("length", String(group.count + 1))
            append("0.name", original["song_name"]!)
            append("0.name_en", original["song_name_en"]!)
            append("0.vocal_chara_num", original["performer.0.chara"]!)
            for (index, voice) in group.enumerated() {
                append("\(index + 1).song_file_name", "rom/sound/song/" + voice.file)
                for (key, value) in voice.fields { append("\(index + 1)." + key, value) }
            }
        }
        let result = try extendPV(db, added.map { $0.0 + Data([61]) + $0.1 + Data([10]) })
        try checkVoiceRows(result, before: db, added: added)
        return result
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
    return name == "config.toml" || name == "rom/mod_pv_db.txt" || coreAudio.contains(name)
        || (name.hasPrefix("lyrics_eden/") && name.hasSuffix(".toml"))
}
