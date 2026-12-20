import Foundation

package func reservedIDs(_ romfs: URL, _ dlc: [URL], display: String) throws -> Set<Int> {
    let fm = FileManager.default
    func directory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
    guard dlc.allSatisfy(directory),
          [databasePath, fieldPath].allSatisfy({ (try? romfs.appendingPathComponent($0).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }) else {
        throw ModKitError("missing JP database, field table or DLC root: \(romfs.path), \(display)")
    }
    var occupied = try listIDs(unpackList(Data(contentsOf: romfs.appendingPathComponent(listPath))))
    for root in [romfs] + dlc {
        let files = fm.enumerator(at: root, includingPropertiesForKeys: nil)!
        for case let path as URL in files {
            let name = path.lastPathComponent.lowercased()
            for m in name.matches(of: #/pv_?([0-9]+)/#) {
                guard let id = Int(m.1) else { throw ModKitError("invalid PV id \(m.1)") }
                occupied.insert(id)
            }
            if ["pv_db.txt", "pv_db_switch.txt", "pv_field.txt"].contains(where: name.hasSuffix) {
                let bytes = try Data(contentsOf: path).withoutBOM
                for line in bytes.split(separator: 10) where line.starts(with: "pv_".utf8) {
                    if let dot = line.firstIndex(of: 46), let id = line[(line.startIndex+3)..<dot].decimal {
                        occupied.insert(id)
                    }
                }
            }
        }
    }
    return occupied
}

package func extendPV(_ base: Data, _ additions: [Data]) throws -> Data {
    var pending = [(key: Data, data: Data)]()
    for part in additions {
        var comments = Data()
        for line in part.withoutBOM.lines(keepingEnds: true) {
            comments.append(line)
            if line.isCommentOrBlank { continue }
            pending.append((line.prefix { $0 != 61 }, comments))
            comments = Data()
        }
        if !comments.isEmpty {
            guard !pending.isEmpty else { throw ModKitError("missing PV row before trailing comments") }
            pending[pending.count - 1].data.append(comments)
        }
    }
    pending.sort { $0.key.lexicographicallyPrecedes($1.key) }
    var result = Data(), index = 0
    let eol = base.newLine
    func emit(_ line: Data) {
        if let last = result.last, last != 10, last != 13 { result.append(eol) }
        result.append(line)
    }
    for line in base.lines(keepingEnds: true) {
        if index < pending.count, line.starts(with: "pv_".utf8) {
            let key = line.prefix { $0 != 61 }
            while index < pending.count, pending[index].key.lexicographicallyPrecedes(key) {
                emit(pending[index].data)
                index += 1
            }
        }
        emit(line)
    }
    for item in pending.dropFirst(index) { emit(item.data) }
    return result
}

package func mergeCatalog(_ romfs: URL, _ dlc: [URL], display: String, db: [Data], fields: [Data] = [],
                          includeList: Bool = false) throws -> [String: Data] {
    if db.isEmpty && fields.isEmpty { return [:] }
    let occupied = try reservedIDs(romfs, dlc, display: display)
    var songs = [Int: SongFields](), added = Set<Int>()
    for (i, data) in db.enumerated() {
        let source = "db_parts[\(i)]"
        let parsed = try parsePV(data, source)
        var seen = Set<Int>()
        for row in parsed.rows where seen.insert(row.number).inserted {
            let pv = try pvName(row.number)
            if row.number > 999 { throw ModKitError("\(source): outside JP normal-mode enumeration \(pv)") }
            if occupied.contains(row.number) || songs[row.number] != nil {
                throw ModKitError("\(source): reserved or duplicate \(pv)")
            }
            let song = parsed.songs[row.number]!
            try validateSong(song, "\(source):\(pv)")
            songs[row.number] = song
        }
        for row in parsed.rows {
            let pv = try pvName(row.number)
            if let dest = try resource(row.key, row.value, pv, pv, "\(source):\(row.line) \(pv).\(row.key)"),
               dest != row.value { throw ModKitError("\(source):\(row.line): unconverted \(row.value)") }
        }
    }
    for (i, data) in fields.enumerated() {
        let source = "field_parts[\(i)]"
        let parsed = try parsePV(data, source)
        var seen = Set<Int>()
        for row in parsed.rows where seen.insert(row.number).inserted {
            let pv = try pvName(row.number)
            guard songs[row.number] != nil, added.insert(row.number).inserted else {
                throw ModKitError("\(source): missing or duplicate song \(pv)")
            }
            if parsed.songs[row.number] != ["field.length": "0"] {
                throw ModKitError("\(source): \(pv) unresolved stage or field dependencies")
            }
        }
    }
    func read(_ path: String) throws -> Data { try Data(contentsOf: romfs.appendingPathComponent(path)) }
    var result = try [databasePath: extendPV(read(databasePath), db)]
    if !added.isEmpty { result[fieldPath] = try extendPV(read(fieldPath), fields) }
    if includeList { result[listPath] = try appendList(read(listPath), songs) }
    return result
}
