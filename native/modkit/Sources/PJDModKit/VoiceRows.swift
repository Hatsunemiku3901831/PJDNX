import Foundation

package func oneVoiceSong(_ db: Data, pv: Int) throws -> Properties {
    let number = String(format: "%03d", pv)
    let prefix = "pv_\(number).".utf8
    var part = Data()
    for row in db.lines(keepingEnds: true) where row.starts(with: prefix) { part.append(row) }
    let parsed = try parsePV(part, "PV" + number)
    return uniqueKeys(parsed.rows).map { ($0, parsed.songs[pv]![$0]!) }
}

package typealias VoiceRows = [(Data,Data)]

package func checkVoiceRows(_ result: Data, before: Data, added: VoiceRows) throws {
    var original = Data(), keys = [Data](), seen = [Data:Data]()
    let expected = Dictionary(uniqueKeysWithValues: added)
    for line in result.lines(keepingEnds: true) {
        let key = line.prefix { $0 != 61 }
        if key.starts(with: "pv_".utf8) { keys.append(key) }
        if expected[key] != nil {
            try require(seen[key] == nil, "duplicate alternate row")
            var value = line.dropFirst(key.count + 1)
            while value.last == 10 || value.last == 13 { value = value.dropLast() }
            seen[key] = value
        } else { original.append(line) }
    }
    try require(original == before && seen == expected, "changed JP rows or incomplete alternate group")
    for (key, _) in added {
        try require(lookupPVKey(keys, key), "alternate lookup failed for \(repr(key))")
    }
}
