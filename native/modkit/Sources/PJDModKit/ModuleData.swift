import Foundation

package func readFarc(_ blob: Data, members: Set<String>? = nil) throws -> [(String, Data?)] {
    let compressed = blob.starts(with: "FArC".utf8)
    try require(blob.count >= 12 && (compressed || blob.starts(with: "FArc".utf8)), "expected plain classic FArc/FArC")
    func be(_ offset: Int) -> Int {
        blob.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian) }
    }
    let end = be(4) + 8, size = compressed ? 12 : 8
    try require(end > 12 && end <= blob.count && be(8) > 0, "invalid FArc directory bounds")
    var result = [(String, Data?)](), names = Set<String>(), pos = 12
    while pos < end {
        guard let nul = blob[pos..<end].firstIndex(of: 0), pos < nul, nul+1+size <= end else {
            throw ModKitError("truncated FArc member entry")
        }
        guard let name = String(data: blob[pos..<nul], encoding: .ascii) else { throw ModKitError("invalid FArc member name") }
        try require(names.insert(name).inserted, "duplicate FArc member")
        let start = be(nul+1), packed = be(nul+5), logical = compressed ? be(nul+9) : 0
        pos = nul + 1 + size
        try require(end <= start && start + packed <= blob.count, "invalid FArc member bounds")
        if let members, !members.contains(name) {
            result.append((name, nil))
            continue
        }
        var raw = blob.subdata(in: start..<(start+packed))
        if logical != 0 {
            try require(logical <= 128 * 1024 * 1024, "FArC logical size exceeds probe limit")
            do { raw = try farcInflate(raw, logical) }
            catch let e as ModKitError {
                throw ModKitError(e.message == "invalid FArC gzip stream" ? "invalid FArC gzip member" : "FArC member size mismatch")
            }
        }
        result.append((name, raw))
    }
    return result
}

package typealias Properties = [(String, String)]

package func properties(_ blob: Data) throws -> Properties {
    guard let text = String(data: blob.withoutBOM, encoding: .utf8) else { throw ModKitError("invalid UTF-8 properties") }
    var seen = Set<[UInt8]>(), result = Properties()
    let spaces = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{1c}\u{1d}\u{1e}\u{1f}"))
    for input in text.components(separatedBy: .newlines.union(CharacterSet(charactersIn: "\u{1c}\u{1d}\u{1e}"))) {
        let line = input.trimmingCharacters(in: spaces)
        if line.isEmpty || line.hasPrefix("#") { continue }
        let fields = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let key = fields[0].trimmingCharacters(in: spaces)
        try require(fields.count == 2 && !key.isEmpty && seen.insert(Array(key.utf8)).inserted,
                    "invalid or repeated property \(repr(key))")
        result.append((key, fields[1].trimmingCharacters(in: spaces)))
    }
    return result
}

package func propertyRows(_ entries: Properties, _ group: String, _ field: String) -> [(Int, String)] {
    let prefix = (group + ".").utf8, suffix = ("." + field).utf8
    var result = [(Int, String)](), positions = [Int: Int]()
    for (key, value) in entries where key.utf8.starts(with: prefix) && key.utf8.suffix(suffix.count).elementsEqual(suffix) {
        let token = String(decoding: key.utf8.dropFirst(prefix.count).dropLast(suffix.count), as: UTF8.self)
        let digits = token.unicodeScalars.map { $0.properties }
        guard digits.allSatisfy({ $0.numericType == .decimal }),
              let index = Int(digits.map({ String(Int($0.numericValue!)) }).joined()) else { continue }
        if let i = positions[index] { result[i].1 = value }
        else {
            positions[index] = result.count
            result.append((index, value))
        }
    }
    return result
}

package func propertyRecord(_ entries: Properties, _ group: String, _ index: Int) -> Properties {
    let prefix = "\(group).\(index)."
    return entries.compactMap { key, value in
        key.utf8.starts(with: prefix.utf8) ? (String(decoding: key.utf8.dropFirst(prefix.utf8.count), as: UTF8.self), value) : nil
    }
}

package func costumeData(_ entries: Properties, _ id: Int) throws -> [JSON] {
    let indices = propertyRows(entries, "item", "no")
    var sets = [JSON]()
    func number(_ s: String?) throws -> Int {
        guard let s, let n = Int(s) else { throw ModKitError("invalid COS \(id) item number") }
        return n
    }
    for (index, field) in propertyRows(entries, "cos", "id") {
        if try number(field) != id { continue }
        let cos = propertyRecord(entries, "cos", index)
        func item(_ key: String) throws -> Int {
            try number(cos.first { $0.0.utf8.elementsEqual(key.utf8) }?.1)
        }
        let length = try item("item.length")
        let numbers = try (0..<max(0,length)).map { try item("item.\($0)") }
        var items = [JSON]()
        for n in numbers {
            let matches = try indices.filter { try number($0.1) == n }
            try require(matches.count == 1, "COS \(id): missing or ambiguous item \(n)")
            let i = matches[0].0
            let fields = propertyRecord(entries, "item", i)
            items.append(["index": .int(i), "number": .int(n), "fields": .object(fields.map { ($0.0,.string($0.1)) })])
        }
        sets.append(["index": .int(index), "items": .array(items)])
    }
    try require(sets.count < 2, "ambiguous COS \(id)")
    return sets
}
