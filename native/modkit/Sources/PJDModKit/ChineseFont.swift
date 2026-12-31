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

    func plan() throws -> FontPlan {
        guard let jp = tables[15], tables[17] != nil, let cn = tables[18] else {
            throw ModKitError("missing FMH3 table")
        }
        let offsets = try raw.words(raw.word(12), raw.word(8))
        let headers = try Dictionary(uniqueKeysWithValues: offsets.map { (try raw.word($0), $0) })
        let head = headers[18]!
        let count = try raw.word(head + 20), records = try raw.word(head + 24)
        var source = [Unicode.Scalar:Int]()
        for i in 0..<count {
            let pos = records + 8*i
            source[Unicode.Scalar(try raw.word(pos) & 0xffff)!] = pos
        }
        var slots = [Int](repeating: 0, count: 4), rows = Data(), cells = [[Int]]()
        let need = cn.subtracting(jp)
        for char in need.sorted() {
            let pos = source[char]!, sx = Int(raw[pos+4]), sy = Int(raw[pos+5])
            // Match parity so source and destination use the same BC3 block boundaries.
            let group = sx % 2 + 2 * (sy % 2), columns = 54 - sx % 2
            let dx = sx % 2 + 2 * (slots[group] % columns)
            let dy = 68 + sy % 2 + 2 * (slots[group] / columns)
            slots[group] += 1
            rows.append(raw[pos..<(pos+4)])
            rows.append(contentsOf: [UInt8(dx), UInt8(dy), raw[pos+6], raw[pos+7]])
            cells.append(origin(sx, sy) + origin(dx, dy))
        }
        let fallback = fallbackGlyphs.subtracting(jp).subtracting(cn)
        let extra = fallback.subtracting(["\u{200b}"]).sorted()
        for (i, char) in extra.enumerated() {
            rows.append(Data.words([Int(char.value)]))
            rows.append(contentsOf: [UInt8(i*2), 67, 0, 36])
        }
        rows.append(Data.words([0x1200b]))
        rows.append(contentsOf: [UInt8(extra.count*2), 67, 0, 0])
        let needed = need.union(fallback)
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
        return try FontPlan(files: [fontPath: farcPack("fontmap.bin", output)], cells: cells,
                            extra: extra.map(String.init), tables: after)
    }
}

private func origin(_ x: Int, _ y: Int) -> [Int] {
    let top = 4096 - 38 * (y + 1)
    return [38 * x - 2 * (x % 2), top + top % 4]
}

struct FontPlan {
    let files: [String:Data], cells: [[Int]], extra: [String], tables: [Int:Glyphs]
    static let empty = FontPlan(files: [:], cells: [], extra: [], tables: [:])

    func missing(_ layer: URL, songs: [JSON], imported: Set<String>) throws -> [Unicode.Scalar] {
        let rom = layer.appendingPathComponent("romfs")
        var slots = [Int:Set<Int>]()
        for song in songs {
            let key = try song["key"].text
            guard imported.contains(String(key.prefix { $0 != "/" })) else { continue }
            var ids = Set<Int>()
            for (name, chart) in try song["charts"].pairs {
                let file = try rom.appendingPathComponent(song["resources"][name].text)
                let data = try Data(contentsOf: file), declared = try chart["declared_format"].integer
                let info = key.hasPrefix("mods-") ? try inspectImport(data, declared, source: name)
                    : try inspectDSC(data, declared, source: name)
                ids.formUnion(info.lyrics)
            }
            slots[try song["slot"].integer] = ids
        }
        let db = try Data(contentsOf: rom.appendingPathComponent(databasePath)).withoutBOM
        guard let text = String(data: db, encoding: .utf8) else { throw ModKitError("invalid UTF-8 \(databasePath)") }
        let separators = CharacterSet.newlines.union(CharacterSet(charactersIn: "\u{1c}\u{1d}\u{1e}"))
        var chars = Glyphs(), titles = Set<Int>()
        for line in text.components(separatedBy: separators) where line.hasPrefix("pv_") {
            guard let match = line.wholeMatch(of: selectedTextPattern),
                  let slot = Int(match.1), let ids = slots[slot] else { continue }
            if let lyric = match.3 {
                if !ids.contains(Int(lyric)!) { continue }
            } else {
                titles.insert(slot)
            }
            chars.formUnion(match.4.unicodeScalars)
        }
        try require(titles == Set(slots.keys), "missing selected titles")
        return chars.subtracting(tables[15]!).sorted()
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
