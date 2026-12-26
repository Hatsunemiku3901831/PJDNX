import Foundation

typealias DeviceStep = (String, Int, Int, Int) throws -> Void

private let packRoots = [
    "rom_steam_cn/rom/", "rom_switch_cn/rom/", "rom_steam/rom/", "rom_switch/rom/", "rom/",
    "rom_steam_en/rom/", "rom_switch_en/rom/",
]
private let languageRoots = Set(packRoots.map { $0.prefix { $0 != "/" } })

func unused(_ path: String, movies: Bool) -> Bool {
    let name = path.lowercased()
    let directories = name.split(separator: "/").dropLast()
    for dir in directories {
        if dir == "osage_play_data" || dir == "photo_print" || dir == "logs" { return true }
        if dir.hasPrefix("rom_") && !languageRoots.contains(dir) { return true }
        if !movies && dir == "movie" && (name.hasSuffix(".usm") || name.hasSuffix(".mp4")) { return true }
    }
    return false
}

struct DevicePackFiles {
    let id: String, title: String, keys: [String]
    let files: [String: (path: String, url: URL)]
    let movies: Bool

    var costumes: Bool {
        files["mod_gm_module_tbl.farc"] != nil || files["mod_gm_customize_item_tbl.farc"] != nil
    }

    init(_ folder: URL, config: JSON, roots: [URL], movies: Bool = true) throws {
        self.movies = movies
        id = packagePrefix(folder, config: config)
        if let name = config.get("name"), name.truth {
            title = name.pythonString
        } else {
            title = folder.lastPathComponent.precomposedStringWithCanonicalMapping
        }
        var found = [String: (path: String, url: URL)]()
        for root in roots {
            let include = root.path == folder.path ? "" : String(root.path.dropFirst(folder.path.count)) + "/"
            let names = try inventory(root.path).filter { name in
                !unused(include + name, movies: movies)
                    && !name.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "__MACOSX" }
            }
            for prefix in packRoots {
                for name in names where name.lowercased().hasPrefix(prefix) {
                    let path = String(name.dropFirst(prefix.count)), key = path.lowercased()
                    if found[key] == nil { found[key] = (path, root.appendingPathComponent(name)) }
                }
            }
        }
        files = found
        keys = found.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    func read(_ key: String) throws -> Data {
        guard let file = files[key] else { return Data() }
        return try Data(contentsOf: file.url, options: .alwaysMapped)
    }
}

private let nameSpaces = CharacterSet.whitespacesAndNewlines
    .union(CharacterSet(charactersIn: "\u{1c}\u{1d}\u{1e}\u{1f}"))

func packNames(_ table: JSON, _ sections: [String], _ number: Int, _ name: String) -> [String] {
    func names(_ language: JSON?) -> [String] {
        sections.compactMap { language?.get($0)?.get(String(number))?.pythonString }
    }
    let candidates = names(table.get("cn")) + names(table) + [name] + names(table.get("en"))
    return candidates.filter { !$0.trimmingCharacters(in: nameSpaces).isEmpty }
}

func shownName(_ candidates: [String], glyphs: Glyphs, fallback: String) -> String {
    if let whole = candidates.first(where: { $0.unicodeScalars.allSatisfy(glyphs.contains) }) { return whole }
    func clean(_ name: String) -> String {
        String(name.unicodeScalars.filter(glyphs.contains)).trimmingCharacters(in: nameSpaces)
    }
    let first = clean(candidates[0])
    return first.isEmpty ? clean(fallback) : first
}

let firstNumbers = ["items": 20000, "sets": 4000, "textures": 90000]

func firstFit(_ ranges: [[Int]], from start: Int, count: Int) -> Int {
    var next = start
    for range in ranges.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
        if next + count <= range[0] { break }
        next = max(next, range[1])
    }
    return next
}

struct DeviceOutput {
    let root: URL
    private(set) var files: [(String, JSON)] = []

    mutating func put(_ path: String, _ data: Data) throws {
        let file = root.appendingPathComponent("files/" + path)
        try data.writeFile(file)
        files.append((path, try record(file.path)))
    }

    mutating func put(_ path: String, _ members: [(String, [Data])], compressed: Bool = true) throws {
        let file = root.appendingPathComponent("files/" + path)
        try autoreleasepool { try writeArchive(members, to: file, compressed: compressed) }
        files.append((path, try record(file.path)))
    }

    mutating func copy(_ path: String, from source: URL) throws {
        let file = root.appendingPathComponent("files/" + path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: file)
        files.append((path, try record(file.path)))
    }
}
