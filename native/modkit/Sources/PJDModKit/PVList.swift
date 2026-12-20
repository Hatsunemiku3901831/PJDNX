import Foundation

private let listMagic = Data("FArC\0\0\0\u{1f}\0\0\0\u{1}gm_pv_list.bin\0".utf8)
private let lengthKey = Data("pv_list.data_list.length=".utf8)

package func unpackList(_ data: Data) throws -> Data {
    let offset = listMagic.count + 12
    guard data.starts(with: listMagic), data.count >= offset else {
        throw ModKitError("gm_pv_list_tbl.farc: expected single aligned-1 FArC member gm_pv_list.bin")
    }
    func value(_ i: Int) -> Int {
        data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: listMagic.count + i, as: UInt32.self).bigEndian) }
    }
    let plain = value(8)
    guard value(0) == offset, offset + value(4) == data.count, (1...16*1024*1024).contains(plain) else {
        throw ModKitError("gm_pv_list_tbl.farc: inconsistent offset or size")
    }
    do {
        return try farcInflate(data.dropFirst(offset), plain)
    } catch let error as ModKitError {
        if error.message == "invalid FArC gzip stream" { throw ModKitError("gm_pv_list.bin: \(error.message)") }
        throw ModKitError("gm_pv_list.bin: truncated, oversize or trailing gzip data")
    }
}

package func packList(_ raw: Data) throws -> Data {
    let result = try farcPack("gm_pv_list.bin", raw)
    guard try unpackList(result) == raw else { throw ModKitError("gm_pv_list.bin: repack mismatch") }
    return result
}

package func listIDs(_ raw: Data) throws -> Set<Int> {
    guard String(data: raw, encoding: .utf8) != nil else { throw ModKitError("gm_pv_list.bin: invalid UTF-8") }
    var indices = Set<Int>(), slots = Set<Int>(), ids = Set<Int>(), lengths = [Int]()
    for (i, row) in raw.lines().enumerated() where !row.isEmpty && row.first != 35 {
        if row.starts(with: lengthKey), let count = row.dropFirst(lengthKey.count).decimal {
            lengths.append(count)
            continue
        }
        let suffix = row.dropFirst(8)
        guard row.starts(with: "pv_list.".utf8), let dot = suffix.firstIndex(of: 46),
              let slot = suffix[..<dot].decimal, suffix[..<dot].elementsEqual(String(slot).utf8),
              let equal = row.firstIndex(of: 61), equal > dot + 1 else {
            throw ModKitError("gm_pv_list.bin:\(i+1): unknown record")
        }
        slots.insert(slot)
        if row[(dot+1)..<equal].elementsEqual("id".utf8) {
            guard let id = row[(equal+1)...].decimal, indices.insert(slot).inserted, ids.insert(id).inserted else {
                throw ModKitError("gm_pv_list.bin:\(i+1): invalid/duplicate id or slot \(slot)")
            }
        }
    }
    guard lengths == [ids.count], slots == indices, indices == Set(0..<ids.count) else {
        throw ModKitError("gm_pv_list.bin: missing, extra or non-contiguous entries")
    }
    return ids
}

private func listEntry(_ slot: Int, _ number: Int, _ song: SongFields) throws -> [Data] {
    guard let name = song["song_name"] else { throw ModKitError("missing song_name") }
    var record = ["id": String(number), "name": name, "ignore": "0"]
    for (key, year) in [("st", 2029), ("ed", 2000)] {
        for (part, value) in [("day", 1), ("month", 1), ("year", year)] {
            record["adv_demo_\(key)_\(part)"] = String(value)
        }
    }
    for difficulty in ["easy", "normal", "hard", "extreme", "encore"] {
        guard let count = Int(song["difficulty.\(difficulty).length"] ?? "0") else {
            throw ModKitError("invalid difficulty.\(difficulty).length")
        }
        record[difficulty + ".length"] = String(max(1, count))
        for i in 0..<max(1,count) {
            let sub = "\(difficulty).\(i)."
            for (key, value) in [("ed_day",1),("ed_month",1),("ed_year",2029),("st_day",1),("st_month",1),("st_year",2009)] {
                record[sub + key] = count == 0 ? "-1" : String(value)
            }
            for (key, field) in [("edition","edition"),("ver","version")] {
                guard let value = count == 0 ? "-1" : song["difficulty." + sub + field] else {
                    throw ModKitError("missing difficulty.\(sub)\(field)")
                }
                record[sub + key] = value
            }
        }
    }
    return record.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
        .map { Data("pv_list.\(slot).\($0.key)=\($0.value)".utf8) }
}

package func appendList(_ data: Data, _ songs: [Int: SongFields]) throws -> Data {
    let raw = try unpackList(data)
    let existing = try listIDs(raw)
    guard existing.isDisjoint(with: songs.keys) else { throw ModKitError("gm_pv_list.bin: duplicate PV") }
    var additions = [Data]()
    for (i, pair) in songs.sorted(by: { $0.key < $1.key }).enumerated() {
        additions += try listEntry(i + existing.count, pair.key, pair.value)
    }
    additions.sort { $1.lexicographicallyPrecedes($0) }
    var out = Data(), found = false
    let eol = raw.newLine
    for var line in raw.lines(keepingEnds: true) {
        if line.starts(with: "pv_list.".utf8) {
            if found { throw ModKitError("gm_pv_list.bin: length must be the last record") }
            while let last = additions.last, last.lexicographicallyPrecedes(line) {
                out.append(additions.removeLast())
                out.append(eol)
            }
            if line.starts(with: lengthKey) {
                found = true
                let ending = line.suffix(line.last == 13 ? 1 : line.last == 10 ? (line.dropLast().last == 13 ? 2 : 1) : 0)
                line = lengthKey + Data(String(existing.count + songs.count).utf8) + ending
            }
        }
        out.append(line)
    }
    guard additions.isEmpty, try listIDs(out) == existing.union(songs.keys) else {
        throw ModKitError("gm_pv_list.bin: merged slot verification failed")
    }
    return try packList(out)
}
