import Foundation

private let plugins = try! tables["features"].items
private let enabledFeatures = try! tables["active"].strings
let enabledMods = Set(try! tables["mods"].strings)

package func dependency(_ value: JSON, enabled: Set<String>) throws {
    guard case .string(let name) = value else { throw ModKitError("无效的 DML 依赖 \(value.pythonString)") }
    for plugin in plugins {
        let key = try plugin["id"].text
        for (provided, version) in try plugin["provides"].fields {
            if name == provided || name == "\(provided) \(version)" {
                try require(enabled.contains(provided), "DML 依赖 \(name) 由未启用的插件 \(key) 提供")
                return
            }
        }
    }
    throw ModKitError("未知 DML 依赖 \(name)，现有插件 \(enabledFeatures.joined(separator: ", "))")
}

package func dllMessage(_ names: [String], _ package: String) throws -> String {
    func token(_ text: String) -> String {
        String(decoding: text.lowercased().utf8.filter { (97...122).contains($0) || (48...57).contains($0) }, as: UTF8.self)
    }
    let candidates = Set((names + [package]).map { token(($0 as NSString).lastPathComponent.deletingSuffix) })
    let start = "\(package) 含 PC 插件 \(JSON.strings(names).pythonString)，"
    for plugin in plugins {
        let aliases = try plugin["replaces"].strings
        if aliases.contains(where: { candidates.contains(token($0)) }) {
            let status = try plugin["enabled"].boolean ? "已启用" : "未启用"
            return try start + "由内置 \(plugin["id"].text) 替代（\(status)），请移出 MODS"
        }
    }
    return start + "没有已登记的原生替代，请移出 MODS"
}

private extension String {
    var deletingSuffix: String {
        guard let dot = lastIndex(of: "."), dot != startIndex, index(after: dot) != endIndex else { return self }
        return String(self[..<dot])
    }
}

func identityLowercase(_ identity: String) -> String {
    // Locale-aware case conversion stops at NUL on macOS. The name/author separator is significant.
    identity.utf8.split(separator: 0, omittingEmptySubsequences: false)
        .map { String(decoding: $0, as: UTF8.self).lowercased(with: Locale(identifier: "en_US_POSIX")) }
        .joined(separator: "\0")
}

func identityPrefix(_ identity: String) -> String {
    let lowercase = identityLowercase(identity)
    var stem = [UInt8](), separator = false
    for c in lowercase.utf8 {
        if (97...122).contains(c) || (48...57).contains(c) {
            if separator && !stem.isEmpty { stem.append(45) }
            stem.append(c)
            separator = false
        } else { separator = true }
    }
    let name = stem.isEmpty ? "pack" : String(decoding: stem.prefix(32), as: UTF8.self)
    return "mods-\(name)-\(sha256(Data(identity.utf8)).prefix(8))"
}

func dllNames(_ folder: URL, _ config: JSON) throws -> [String] {
    let dll = config.get("dll") ?? .array([])
    var names: [String]
    if case .string(let name) = dll { names = [name] } else { names = try dll.strings }
    if let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
        for case let url as URL in files where url.lastPathComponent.lowercased().hasSuffix(".dll") {
            names.append(url.lastPathComponent)
        }
    }
    return names
}

func pcList(_ root: URL, picked: [URL]? = nil, single: Bool = false,
            receiving: Bool = false) throws -> PCBatch? {
    func key(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.uppercased() }
    // Malformed pack configs are reported by DevicePackage, independently for each child.
    func config(_ file: URL) -> JSON? {
        guard (try? checkPlain(file.path)) == false else { return nil }
        return try? toml(Data(contentsOf: file))
    }

    let file = picked == nil ? root.appendingPathComponent("config.toml") : root
    let settings = config(file)
    let folder: URL, priority: [String]
    if case .string(let name) = settings?.get("mods") {
        let siblings = try picked ?? DeviceIntake.entries(in: root)
        guard let match = siblings.first(where: {
            key($0.lastPathComponent) == key(name) &&
                (picked == nil || $0.deletingLastPathComponent() == file.deletingLastPathComponent())
        }), try checkPlain(match.path) else { return nil }
        folder = picked == nil ? root.appendingPathComponent(match.lastPathComponent, isDirectory: true) : match
        if let list = settings?.get("priority") {
            guard let names = try? list.strings else { return nil }
            priority = names.map(key)
        } else {
            priority = []
        }
    } else {
        guard picked == nil, !single, key(root.lastPathComponent) == "MODS",
              !exists(file), !exists(root.appendingPathComponent("pack.json")) else { return nil }
        folder = root
        priority = []
    }
    let group = UUID().uuidString
    var batch = [(URL, PCOrder)]()
    let children = try DeviceIntake.entries(in: folder).sorted { key($0.lastPathComponent) < key($1.lastPathComponent) }
    if receiving && settings == nil {
        let nested = try DeviceIntake(children)
        for pack in nested.mods {
            let file = pack.appendingPathComponent("config.toml")
            let own = nested.orders[pack]?.enabled ?? config(file)?.get("enabled")?.truth
            batch.append((pack, PCOrder(group: group, rank: batch.count, enabled: own ?? true)))
        }
        return PCBatch(folder: folder, packs: batch, keys: nested.keys, hasGame: !nested.game.isEmpty)
    }
    for pack in children where try checkPlain(pack.path) {
        let declaration = pack.appendingPathComponent("config.toml")
        guard exists(declaration) || exists(pack.appendingPathComponent("pack.json")) else { continue }
        let index = priority.firstIndex(of: key(pack.lastPathComponent))
        let own = config(declaration)?.get("enabled")?.truth ?? true
        let order = PCOrder(group: group, rank: index ?? priority.count + batch.count,
                            enabled: own && (priority.isEmpty || index != nil))
        batch.append((folder.appendingPathComponent(pack.lastPathComponent, isDirectory: true), order))
    }
    if batch.isEmpty && settings == nil { return nil }
    return PCBatch(folder: folder, packs: batch.sorted { $0.1.rank < $1.1.rank })
}

package func sources(_ folder: URL, config parsed: JSON? = nil, device: Bool = false) throws -> (JSON, [URL]) {
    try checkPlain(folder.path)
    let config = try parsed ?? toml(Data(contentsOf: URL(fileURLWithPath: checkedFile(folder.path, "config.toml"))))
    guard case .bool(let enabled) = config.get("enabled") ?? .bool(true), device || enabled else {
        throw ModKitError("\(folder.lastPathComponent) 在 config.toml 中已停用，请移出 MODS 或启用")
    }
    if !device {
        let names = try dllNames(folder, config)
        if !names.isEmpty {
            throw try ModKitError(dllMessage(names, config.get("name")?.pythonString ?? folder.lastPathComponent))
        }
        for key in ["dependencies", "depends", "dependency"] {
            guard let dependencies = config.get(key) else { continue }
            guard case .array(let values) = dependencies else {
                throw ModKitError("\(folder.path): invalid \(key)=\(dependencies.pythonString)")
            }
            for name in values { try dependency(name, enabled: enabledMods) }
        }
    }
    guard case .array(let includes) = config.get("include") ?? .strings(["."]), !includes.isEmpty else {
        throw ModKitError("\(folder.path): invalid include")
    }
    var roots = [URL]()
    for value in includes {
        guard case .string(let item) = value else { throw ModKitError("\(folder.path): invalid include") }
        let path = item == "." ? folder.path : try checkedFile(folder.path, item)
        try require(checkPlain(path) && !roots.contains { $0.path.utf8.elementsEqual(path.utf8) },
                    "\(folder.path): invalid or duplicate include \(item)")
        roots.append(URL(fileURLWithPath: path, isDirectory: true))
    }
    return (config, roots)
}

func existingFile(_ roots: [URL], _ name: String) throws -> [URL] {
    let parts = try safeRelative(name).components(separatedBy: "/")
    return try roots.compactMap { root in
        var path = root.path, directory: ObjCBool = true
        for part in parts {
            guard directory.boolValue else { return nil }
            let names = try FileManager.default.contentsOfDirectory(atPath: path)
            let match = names.first { $0.utf8.elementsEqual(part.utf8) }
                ?? names.filter { $0.caseInsensitiveCompare(part) == .orderedSame }
                    .min { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            guard let match else { return nil }
            path = try checkedFile(path, match)
            guard FileManager.default.fileExists(atPath: path, isDirectory: &directory) else { return nil }
        }
        return directory.boolValue ? nil : URL(fileURLWithPath: path)
    }
}

func resolve(_ roots: [URL], _ name: String) throws -> URL {
    let found = try existingFile(roots, name)
    guard let first = found.first else { throw ModKitError("missing dependency: \(name)") }
    for file in found { try checkPlain(file.path) }
    if found.count > 1 {
        try require(Set(found.map { try digest($0.path) }).count == 1, "conflicting include resource: \(name)")
    }
    return first
}

package struct DMLSong {
    package var pid: String
    package let pv: Int
    package let song: SongFields
    let config: JSON, roots: [URL], sourceHash: String, fragment: Data, keys: [String]
    var notes = [String]()
}

func packagePrefix(_ folder: URL, config: JSON) -> String {
    func setting(_ key: String, _ fallback: String) -> String {
        guard let value = config.get(key), value.truth else { return fallback }
        return value.pythonString
    }
    let name = setting("name", folder.lastPathComponent.precomposedStringWithCanonicalMapping)
    let identity = setting("id", name + "\0" + setting("author", ""))
    return identityPrefix(identity)
}

package func discoverSongs(_ folder: URL, metadata: (JSON,String)? = nil, device: Bool = false,
                           note: (String) -> Void = { _ in }) throws -> [DMLSong] {
    let (config, roots) = try sources(folder, config: metadata?.0, device: device)
    let prefix = metadata?.1 ?? packagePrefix(folder, config: config)
    let files = try existingFile(roots, "rom/mod_pv_db.txt")
    try require(!files.isEmpty, "missing rom/mod_pv_db.txt")
    var seen = Set<Int>(), result = [DMLSong]()
    for file in files {
        try checkPlain(file.path)
        let data = try Data(contentsOf: file)
        var issues = [PVIssue]()
        let parsed = try parsePV(data, file.path, skip: device ? { issues.append($0) } : nil)
        try require(seen.isDisjoint(with: parsed.songs.keys), "\(file.path): overlapping PV records in include paths")
        seen.formUnion(parsed.songs.keys)
        let hash = sha256(data)
        let rows = Dictionary(grouping: parsed.rows, by: \.number)
        let grouped = Dictionary(grouping: issues) { issue -> Int? in
            guard let number = issue.number, rows[number] != nil else { return nil }
            return number
        }
        pvNotes(grouped[nil] ?? []).forEach(note)
        for pv in parsed.songs.keys.sorted() {
            let pvRows = rows[pv]!, pvName = try pvName(pv)
            var fragment = Data()
            for row in pvRows {
                fragment.append(contentsOf: "\(pvName).\(row.key)=\(row.value)".utf8)
                fragment.append(row.eol)
            }
            result.append(DMLSong(pid: "\(prefix)-\(pv)", pv: pv, song: parsed.songs[pv]!,
                                  config: config, roots: roots, sourceHash: hash, fragment: fragment,
                                  keys: uniqueKeys(pvRows), notes: pvNotes(grouped[pv] ?? [])))
        }
    }
    return result
}

private func pvNotes(_ issues: [PVIssue]) -> [String] {
    var lines = [Int](), duplicates = [String:Int](), notes = [String]()
    for issue in issues {
        if let key = issue.key { duplicates[key] = issue.line }
        else { lines.append(issue.line) }
    }
    if !lines.isEmpty {
        let first = lines.prefix(5).map(String.init).joined(separator: "、")
        let more = lines.count > 5 ? "等" : ""
        notes.append("歌曲表里有 \(lines.count) 行读不懂，已跳过（第 \(first) 行\(more)）")
    }
    for (key, line) in duplicates.sorted(by: { $0.value < $1.value }).prefix(3) {
        notes.append("歌曲表里 \(key) 写了两次，用后一个（第 \(line) 行）")
    }
    if duplicates.count > 3 { notes.append("还有 \(duplicates.count - 3) 个字段也写了两次，都用后一个") }
    return notes
}

func uniqueKeys(_ rows: [PVRow]) -> [String] {
    var seen = Set<String>()
    return rows.compactMap { seen.insert($0.key).inserted ? $0.key : nil }
}
