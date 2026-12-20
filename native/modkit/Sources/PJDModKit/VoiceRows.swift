import Foundation

package func mergeRecord(_ base: Properties, incoming: Properties, allowed: Set<Data> = [], overrides: JSON = [:]) throws -> Properties {
    var result = base
    let positions = Dictionary(uniqueKeysWithValues: base.indices.map { (Data(base[$0].0.utf8), $0) })
    for (key,value) in incoming {
        let name = Data(key.utf8)
        if let index = positions[name] {
            let old = base[index].1
            if !old.utf8.elementsEqual(value.utf8) {
                try require(overrides.get(key)?.matches(.strings([old, value])) == true, "unapproved conflict \(key)")
                result[index] = (key, value)
            }
        } else {
            try require(allowed.contains(name), "unapproved new field \(key)")
            result.append((key,value))
        }
    }
    return result
}

private func allowedVoiceFields(_ length: Int) throws -> Set<Data> {
    var fields: Set<Data> = [Data("another_song.length".utf8)]
    let keys = try presetTables["allowed"].strings
    for i in 0..<length {
        let prefix = "another_song.\(i)."
        for key in keys { fields.insert(Data((prefix + key).utf8)) }
        if i != 0 { fields.insert(Data((prefix + "song_file_name").utf8)) }
    }
    return fields
}

package func oneVoiceSong(_ db: Data, pv: Int) throws -> Properties {
    let number = String(format: "%03d", pv)
    let prefix = "pv_\(number).".utf8
    var part = Data()
    for row in db.lines(keepingEnds: true) where row.starts(with: prefix) { part.append(row) }
    let parsed = try parsePV(part, "PV" + number)
    return uniqueKeys(parsed.rows).map { ($0, parsed.songs[pv]![$0]!) }
}

package struct VoiceGroup {
    let pv: Int, names: [String], fields: Properties

    package init(_ pv: Int, names: [String], fields: Properties) {
        self.pv = pv
        self.names = names
        self.fields = fields
    }

    func check(_ base: Properties) throws {
        let original = JSON.object(base.map { ($0.0, .string($0.1)) })
        let record = JSON.object(fields.map { ($0.0, .string($0.1)) })
        let english = try original["song_name_en"].text, alt = try record["another_song.0.name_en"].text
        try require(!base.contains { $0.0.hasPrefix("another_song.") }, "PV\(pv) has JP alternates")
        let title = try record["another_song.0.name"].text.components(separatedBy: " / ")[0]
        let exception = try presetTables["english"].matches(.array([.int(pv), .string(english), .string(alt)]))
        let number = String(format: "%03d", pv)
        try require(original["song_file_name"].text == "rom/sound/song/pv_\(number).ogg"
                    && title.utf8.elementsEqual(original["song_name"].text.utf8)
                    && (english.utf8.elementsEqual(alt.utf8) || exception)
                    && Int(record["another_song.length"].text) == names.count + 1
                    && names.enumerated().allSatisfy { i, name in
                        let prefix = "another_song.\(i+1)."
                        return try record.get(prefix + "song_file_name")?.text.utf8.elementsEqual(("rom/sound/song/" + name).utf8) == true
                            && record.get(prefix + "name")?.truth == true
                    }, "PV\(pv) alternate identity mismatch")
        let expected = try mergeRecord(base, incoming: fields, allowed: allowedVoiceFields(names.count + 1))
        try require(expected.count == base.count + fields.count, "only new alternate fields are permitted")
    }
}

package typealias VoiceRows = [(Data,Data)]

package func addVoices(_ blob: Data, groups: [VoiceGroup]) throws -> (Data, VoiceRows) {
    var parts = [Data](), added = VoiceRows(), keys = Set<Data>()
    for group in groups {
        try group.check(oneVoiceSong(blob, pv: group.pv))
        let prefix = String(format: "pv_%03d.", group.pv)
        for (name, value) in group.fields {
            let key = Data((prefix + name).utf8), bytes = Data(value.utf8)
            try require(keys.insert(key).inserted, "duplicate voice group")
            added.append((key, bytes))
            parts.append(key + Data([61]) + bytes + Data([10]))
        }
    }
    let result = try extendPV(blob, parts)
    try checkVoiceRows(result, before: blob, added: added)
    return (result, added)
}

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
