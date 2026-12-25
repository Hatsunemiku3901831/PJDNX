import Foundation

package let fontPath = "romfs/" + switchRoot + "fontmap.farc"
private let fontHash = try! baseTables["FONT_SHA"].text
private let fallbackGlyphs = Set(try! baseTables["EXTRA"].text.unicodeScalars)
private let selectedTextPattern = #/pv_([0-9]+)\.(song_name|lyric\.([0-9]+))=(.*)/#.matchingSemantics(.unicodeScalar)

package typealias Glyphs = Set<Unicode.Scalar>

package func fontTables(_ raw: Data) throws -> [Int:Glyphs] {
    try require(raw.starts(with: "FMH3".utf8), "unknown font map")
    let count = try raw.word(8), start = try raw.word(12)
    var tables = [Int:Glyphs]()
    for offset in try raw.words(start, count) {
        let index = try raw.word(offset), n = try raw.word(offset + 20), pos = try raw.word(offset + 24)
        var chars = Glyphs()
        for i in 0..<n {
            let value = try raw.word(pos + i * 8) & 0xffff
            guard let char = Unicode.Scalar(value) else { throw ModKitError("invalid FMH3 codepoint \(value)") }
            chars.insert(char)
        }
        try require(tables[index] == nil && chars.count == n, "ambiguous FMH3 records")
        tables[index] = chars
    }
    return tables
}

package func fontCoverage(_ text: [Int:Glyphs], tables: [Int:Glyphs]) throws -> JSON {
    let needed = Glyphs(text.values.joined())
    guard let a = tables[15], let b = tables[17], let c = tables[18] else { throw ModKitError("missing FMH3 table") }
    var fields: [(String,JSON)] = [("songs", .int(text.count)), ("unique", .int(needed.count))]
    for (key, chars) in [("15",a), ("17",b), ("18",c), ("15+18",a.union(c)), ("all",Glyphs(tables.values.joined()))] {
        let missing = needed.subtracting(chars)
        let affected = text.keys.filter { !text[$0]!.isDisjoint(with: missing) }.sorted()
        fields.append((key, ["count": .int(missing.count), "missing": .string(String(String.UnicodeScalarView(missing.sorted()))),
                             "affected": .array(affected.map(JSON.int))]))
    }
    return .object(fields)
}

private func selectedText(_ mod: URL, catalog: [JSON]?, chartURL: ((String) -> URL)?) throws -> [String:[Int:Glyphs]] {
    let rom = mod.appendingPathComponent("romfs")
    var slots = [Int:Set<Int>]()
    for song in try catalog ?? JSON.read(mod.appendingPathComponent("catalog/songs.json").path).items {
        let key = try song["key"].text
        let rewind = try policy[String(key.prefix { $0 != "/" })] == reviewed["REWIND"].text
        var ids = Set<Int>()
        for (name, chart) in try song["charts"].pairs {
            let path = try song["resources"][name].text
            let file = chartURL?(path) ?? rom.appendingPathComponent(path)
            let data = try Data(contentsOf: file), declared = try chart["declared_format"].integer
            let info = key.hasPrefix("mods-") ? try inspectImport(data, declared, source: name)
                : try inspectDSC(data, declared, source: name, reviewedTime: rewind ? timePins : [])
            ids.formUnion(info.lyrics)
        }
        slots[try song["slot"].integer] = ids
    }
    var fields: [String:[Int:Glyphs]] = ["song_name": [:], "lyric": [:]]
    let db = try Data(contentsOf: rom.appendingPathComponent(databasePath)).withoutBOM
    guard let text = String(data: db, encoding: .utf8) else { throw ModKitError("invalid UTF-8 \(databasePath)") }
    let separators = CharacterSet.newlines.union(CharacterSet(charactersIn: "\u{1c}\u{1d}\u{1e}"))
    for line in text.components(separatedBy: separators) where line.hasPrefix("pv_") {
        guard let match = line.wholeMatch(of: selectedTextPattern),
              let slot = Int(match.1), let ids = slots[slot] else { continue }
        if let lyric = match.3, !ids.contains(Int(lyric)!) { continue }
        let key = match.3 == nil ? "song_name" : "lyric"
        fields[key]![slot, default: []].formUnion(match.4.unicodeScalars)
    }
    try require(Set(slots.keys) == Set(fields["song_name"]!.keys), "missing selected titles")
    return fields
}

package struct ChineseFont {
    let raw: Data, tables: [Int:Glyphs]

    init(_ raw: Data) throws {
        self.raw = raw
        tables = try fontTables(raw)
    }

    package init(source: URL) throws {
        let archive = try Data(contentsOf: source)
        try require(sha256(archive) == fontHash, "unknown JP \(try! baseTables["VERSION"].text) fontmap")
        try self.init(farcInflate(archive.dropFirst(60), archive.word(archive.count - 4)))
    }

    package func audit(_ mod: URL, catalog: [JSON]? = nil, chartURL: ((String) -> URL)? = nil) throws -> JSON {
        let entries = JSON.object(tables.map { (String($0.key), .int($0.value.count)) })
        let coverage = try selectedText(mod, catalog: catalog, chartURL: chartURL).map { ($0.key, try fontCoverage($0.value, tables: tables)) }
        return ["fontmap": .string(fontHash), "entries": entries, "coverage": .object(coverage)]
    }

    package func plan(_ mod: URL, catalog: [JSON]? = nil, chartURL: ((String) -> URL)? = nil,
                      lenient: Bool = false, later: Set<Int> = []) throws -> FontPlan {
        var needed = Glyphs(), first = Glyphs()
        for (key, rows) in try selectedText(mod, catalog: catalog, chartURL: chartURL) {
            let coverage = try fontCoverage(rows, tables: tables)
            needed.formUnion(try coverage["15"]["missing"].text.unicodeScalars)
            for (slot, chars) in rows where key != "lyric" || !later.contains(slot) { first.formUnion(chars) }
        }
        if needed.isEmpty { return FontPlan(raw: nil, cells: [], extra: []) }
        let headers = try Dictionary(uniqueKeysWithValues: raw.words(32, 20).map { (try raw.word($0), $0) })
        let head = headers[18]!
        let count = try raw.word(head + 20), records = try raw.word(head + 24)
        var source = [Unicode.Scalar:Int]()
        for i in 0..<count {
            let pos = records + 8*i
            source[Unicode.Scalar(try raw.word(pos) & 0xffff)!] = pos
        }
        var slots = [Int](repeating: 0, count: 4), rows = Data(), cells = [[Int]]()
        var missing = Glyphs()
        let available = needed.intersection(source.keys)
        let ordered = available.intersection(first).sorted() + available.subtracting(first).sorted()
        for char in ordered {
            let pos = source[char]!, sx = Int(raw[pos+4]), sy = Int(raw[pos+5])
            // Equal cell parity keeps the copied BC3 blocks aligned.
            let group = sx % 2 + 2 * (sy % 2)
            let dx = 2 - sx % 2 + slots[group] % 27 * 4, dy = 70 - sy % 2 + slots[group] / 27 * 4
            if dy >= 107 {
                try require(lenient, String(format: "font space exhausted at U+%04X", char.value))
                missing.insert(char)
                continue
            }
            slots[group] += 1
            rows.append(raw[pos..<(pos+4)])
            rows.append(contentsOf: [UInt8(dx), UInt8(dy), raw[pos+6], raw[pos+7]])
            cells.append(origin(sx, sy) + origin(dx, dy))
        }
        var fallback = needed.subtracting(source.keys)
        if lenient {
            missing.formUnion(fallback.subtracting(fallbackGlyphs))
            fallback.formIntersection(fallbackGlyphs)
            needed.subtract(missing)
        } else {
            try require(fallback.isSubset(of: fallbackGlyphs), "unreviewed missing glyphs {"
                        + fallback.sorted().map { repr(String($0)) }.joined(separator: ", ") + "}")
        }
        let extra = fallback.subtracting(["\u{200b}"]).sorted()
        for (i, char) in extra.enumerated() {
            rows.append(Data.words([Int(char.value)]))
            rows.append(contentsOf: [UInt8(i*2), 67, 0, 36])
        }
        if fallback.contains("\u{200b}") {
            rows.append(Data.words([0x1200b]))
            rows.append(contentsOf: [UInt8(extra.count*2), 67, 0, 0])
        }
        var output = raw
        for index in [15,17] {
            let header = headers[index]!, n = try raw.word(header+20), offset = try raw.word(header+24)
            output.put(header+20, [n + needed.count, output.count])
            output.append(raw[offset..<(offset + n*8)])
            output.append(rows)
            output.append(Data(count: (32 - output.count % 32) % 32))
        }
        let after = try fontTables(output)
        for (index, chars) in tables {
            let expected = index == 15 || index == 17 ? chars.union(needed) : chars
            try require(expected == after[index], "font map \(index) changed")
        }
        return FontPlan(raw: output, cells: cells, extra: extra.map(String.init), missing: missing.sorted())
    }
}

private func origin(_ x: Int, _ y: Int) -> [Int] {
    [x * 38 / 4 * 4, (4096 - (y + 1) * 38) & ~3]
}

package struct FontPlan {
    package let raw: Data?, cells: [[Int]], extra: [String]
    package var missing = [Unicode.Scalar]()

    package func files() throws -> [String:Data] {
        guard let raw else { return [:] }
        return try [fontPath: farcPack("fontmap.bin", raw)]
    }
}

@discardableResult
package func applyFont(_ files: [String:Data], to mod: URL) throws -> [String] {
    for (name, payload) in files {
        let target = mod.appendingPathComponent(name)
        try payload.write(to: target, options: .withoutOverwriting)
        try require(Data(contentsOf: target) == payload, "font map readback differs")
    }
    return Array(files.keys)
}
