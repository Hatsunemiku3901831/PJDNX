import Foundation

public struct GameScan {
    public enum State: String { case installed, found, missing, wrong }
    public enum Keys: String { case fine, none, missing, wrong }

    public struct Row {
        public let name: String, bytes: Int
        public internal(set) var state: State, source = "", note: GameNote? = nil
    }

    public internal(set) var rows = [Row]()
    public internal(set) var originals = [URL]()
    public internal(set) var refused = [(source: String, note: GameNote)]()
    public internal(set) var keys = Keys.fine, missingKeys = [String]()
}

public struct GameProgress {
    public let name: String, index: Int, count: Int, bytes: Int, total: Int
}

public struct GameResult {
    public let name: String, note: GameNote?
    public var ok: Bool { note == nil }
}

public struct GameImport {
    public let records: [GameRecord]
    private let home: DeviceHome, others: [GameRecord]

    public init(_ home: DeviceHome) {
        let others = tablesJSON.keys.filter { $0 != gamePackage }.flatMap(gameRecords)
        self.init(home, gameRecords(gamePackage), others: others)
    }

    init(_ home: DeviceHome, _ records: [GameRecord], others: [GameRecord]) {
        (self.home, self.records, self.others) = (home, records, others)
    }

    public var hasKeys: Bool { exists(home.keys) }

    public func storeKeys(_ source: URL) throws {
        let keys = try GameKeys(Data(contentsOf: source))
        try require(keys.usable, GameText.noHeaderKey(source.lastPathComponent))
        let folder = home.keys.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try keepOutOfBackups(folder)
        try Data(keys.text.utf8).write(to: home.keys, options: [.atomic, .completeFileProtection])
    }

    /// One usable file is enough. Key tools often leave title.keys beside prod.keys.
    public func storeKeys(_ sources: [URL]) throws {
        let results = sources.map { source in Result { try storeKeys(source) } }
        if !results.contains(where: { (try? $0.get()) != nil }) { try results.first?.get() }
    }

    public func removeKeys() throws { try FileManager.default.removeItem(at: home.keys) }

    public func scan(_ sources: [URL], keys: URL? = nil, again: Set<String> = []) throws -> GameScan {
        try survey(sources, keys, again: again).scan
    }

    struct Found {
        let image: GameImage, source: String, parts: [GameEntry], folder: URL?
        var sources = Set<URL>()
        var volumes = [URL: [URL]]()
    }

    func survey(_ sources: [URL], _ given: URL?, again: Set<String>) throws
        -> (scan: GameScan, found: [String: Found], kept: Set<URL>) {
        var pile = GamePile(records: records, others: others), scan = GameScan(), found = [String: Found]()
        for source in sources {
            let before = pile.count
            do { try pile.add(source) } catch { pile.refuse(source.lastPathComponent, GameText.gone) }
            if pile.count == before {
                pile.refuse(source.lastPathComponent, GameText.nothing)
            }
        }
        let file = pile.entries.isEmpty ? nil : given ?? (hasKeys ? home.keys : nil)
        let keys = try GameKeys(file.map { try Data(contentsOf: $0) } ?? Data())
        let shelf = try GameShelf(&pile, keys), content = GameContent(home, records)
        var kept = shelf.unread

        for record in records {
            var row = GameScan.Row(name: record.name, bytes: record.bytes, state: .missing)
            if content.installed.contains(record.name) && !again.contains(record.name) {
                row.state = .installed
            } else {
                do {
                    if let (image, parts, sources) = try shelf.image(record) {
                        let names = Set(parts.map { $0.package.url.lastPathComponent })
                            .sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.joined(separator: "、")
                        found[record.name] = Found(image: image, source: names, parts: parts, folder: nil,
                                                   sources: sources, volumes: pile.volumes)
                    } else if let (image, folder) = try pile.take(record) {
                        let source = GamePile.name(folder)
                        found[record.name] = Found(image: image, source: source, parts: [], folder: folder)
                    } else if let broken = content.wrong.first(where: { $0.name == record.name }) {
                        throw ModKitError(broken.reason + GameText.repair)
                    }
                } catch {
                    (row.state, row.note) = (.wrong, GameNote(GameText.reading(error)))
                    kept.formUnion(shelf.packages(record))
                }
                if let hit = found[record.name] { (row.state, row.source) = (.found, hit.source) }
            }
            scan.rows.append(row)
        }
        for stray in content.wrong where !records.contains(where: { $0.name == stray.name }) {
            let note = GameNote(stray.reason + GameText.discard)
            scan.rows.append(GameScan.Row(name: stray.name, bytes: 0, state: .wrong, note: note))
        }
        scan.originals = pile.originals
        // A half-copied package fails at each of its titles.
        for item in pile.refused where !scan.refused.contains(where: { $0 == item }) { scan.refused.append(item) }
        scan.missingKeys = keys.missing.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        if !keys.wrong.isEmpty { scan.keys = .wrong }
        if !keys.missing.isEmpty { scan.keys = file == nil ? .none : .missing }
        return (scan, found, kept)
    }

    public func need(_ names: [String], consume: Bool) -> Int {
        Self.need(records.filter { names.contains($0.name) }, consume: consume)
    }

    private static func need(_ jobs: some Sequence<GameRecord>, consume: Bool) -> Int {
        jobs.reduce(0) { consume ? max($0, $1.bytes) : $0 + $1.bytes }
    }

    public func run(_ sources: [URL], keys: URL? = nil, names: [String]? = nil, consume: Bool = false,
                    available: () throws -> Int, progress: (GameProgress) -> Void = { _ in },
                    cancelled: () -> Bool = { false }) throws -> [GameResult] {
        var found: [String: Found], kept: Set<URL>
        do {
            try home.prepare()
            try clearParts()
            (_, found, kept) = try survey(sources, keys, again: Set(names ?? []))
        } catch {
            let installed = GameContent(home, records).installed
            let first = records.first { names?.contains($0.name) ?? !installed.contains($0.name) }
            return first.map { [GameResult(name: $0.name, note: GameNote(error))] } ?? []
        }
        let jobs = records.filter { found[$0.name] != nil && names?.contains($0.name) != false }
        let total = Self.need(jobs, consume: false)
        var bytes = 0, results = [GameResult]()
        for (i, record) in jobs.enumerated() {
            do {
                let need = Self.need(jobs[i...], consume: consume), room = try available()
                try require(GameText.fits(need: need, available: room),
                            GameText.space(write: total - bytes, need: need, available: room))
                let ok = try write(found[record.name]!.image, record) {
                    try require(!cancelled(), "已取消")
                    bytes += $0
                    progress(GameProgress(name: record.name, index: i + 1, count: jobs.count,
                                          bytes: bytes, total: total))
                }
                if ok && consume {
                    // Close unlinked packages before measuring room for the next image.
                    let item = found.removeValue(forKey: record.name)!
                    try release(item, remaining: found, kept: kept)
                }
                results.append(GameResult(name: record.name, note: ok ? nil : GameNote(GameText.mismatch)))
            } catch let error as ModKitError where error.message == "已取消" {
                throw error
            } catch {
                results.append(GameResult(name: record.name, note: GameNote(error)))
                break
            }
        }
        return results
    }

    /// What an import leaves when the app is killed. Never call it while one is running.
    public func clearParts() throws {
        for record in records {
            let part = GameContent.url(home, record.name).appendingPathExtension("part")
            if exists(part) { try FileManager.default.removeItem(at: part) }
        }
    }

    private func write(_ image: GameImage, _ record: GameRecord, step: (Int) throws -> Void) throws -> Bool {
        let target = GameContent.url(home, record.name), part = target.appendingPathExtension("part")
        FileManager.default.createFile(atPath: part.path, contents: nil)
        do {
            let out = try FileHandle(forWritingTo: part)
            let sum = try image.stream {
                try out.write(contentsOf: $0)
                try step($0.count)
            }
            guard sum == record.sha256 else {
                try FileManager.default.removeItem(at: part)
                return false
            }
            // The name must be on disk before a source is given back.
            try require(fcntl(out.fileDescriptor, F_FULLFSYNC) == 0, String(cString: strerror(errno)))
            try require(rename(part.path, target.path) == 0, String(cString: strerror(errno)))
            try require(fcntl(out.fileDescriptor, F_FULLFSYNC) == 0, String(cString: strerror(errno)))
            return true
        } catch {
            if exists(part) { try FileManager.default.removeItem(at: part) }
            throw error
        }
    }

    private func release(_ item: Found, remaining: [String: Found], kept: Set<URL>) throws {
        let fm = FileManager.default
        let inbox = home.inbox.standardizedFileURL.path + "/"
        let resolved = home.inbox.resolvingSymlinksInPath().path + "/"
        func owned(_ url: URL) -> Bool {
            url.standardizedFileURL.path.hasPrefix(inbox) && url.resolvingSymlinksInPath().path.hasPrefix(resolved)
        }
        if let folder = item.folder, owned(folder) { try fm.removeItem(at: folder) }
        for url in item.sources where owned(url) {
            if kept.contains(url) || remaining.values.contains(where: { $0.sources.contains(url) }) {
                // A split package opens its individual volumes for writing.
                if let volumes = item.volumes[url], !volumes.allSatisfy(owned) { continue }
                // A partial header left by an unaligned punch would look like a bad key.
                for part in item.parts where part.package.url == url {
                    try part.package.zero(part.start..<(part.start + 0xC00))
                    try part.package.punch(part.start..<(part.start + part.size))
                }
            } else {
                try fm.removeItem(at: url)
            }
        }
    }

    public func verify(progress: (GameProgress) -> Void = { _ in },
                       cancelled: () -> Bool = { false }) throws -> [GameResult] {
        let jobs = records.filter { exists(GameContent.url(home, $0.name)) }, total = jobs.reduce(0) { $0 + $1.bytes }
        var read = 0
        return try jobs.enumerated().map { i, record in
            let url = GameContent.url(home, record.name)
            let sum = try gameStream([{ try GamePackage(url) }]) {
                try require(!cancelled(), "已取消")
                read += $0.count
                progress(GameProgress(name: record.name, index: i + 1, count: jobs.count, bytes: read, total: total))
            }
            let same = sum == record.sha256
            return GameResult(name: record.name, note: same ? nil : GameNote(GameText.broken + GameText.repair))
        }
    }

    public func remove(_ names: [String]) throws {
        for name in names { try FileManager.default.removeItem(at: GameContent.url(home, name)) }
    }
}

private struct GamePile {
    let records: [GameRecord], others: [GameRecord]
    private(set) var originals = [URL]()
    private(set) var entries = [GameEntry](), refused = [(source: String, note: GameNote)]()
    private(set) var volumes = [URL: [URL]]()
    private var skipped = 0
    private var folders = [(node: GameNode, size: Int)]()
    private let sizes: Set<Int>

    init(records: [GameRecord], others: [GameRecord]) {
        (self.records, self.others, sizes) = (records, others, Set(records.map(\.bytes)))
    }

    // A skipped MOD also explains the absence of game files.
    var count: Int { entries.count + folders.count + refused.count + skipped }

    mutating func refuse(_ source: String, _ message: String) { refused.append((source, GameNote(message))) }

    mutating func add(_ url: URL) throws {
        if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory! {
            _ = try visit(GameNode.tree(folder: url))
        } else {
            try open(url, [url])
        }
    }

    /// Unpacked folders are mostly called romfs, so the folder above goes with the name.
    static func name(_ folder: URL) -> String { folder.pathComponents.suffix(2).joined(separator: "/") }

    private mutating func visit(_ node: GameNode) throws -> Int {
        if node.children.contains(where: { $0.name.elementsEqual("00".utf8) && $0.open != nil }) {
            let url = node.url!
            guard ["nsp", "xci"].contains(url.pathExtension.lowercased()) else { return 0 }
            let parts = node.children.filter { $0.open != nil }
                .sorted { $0.name.lexicographicallyPrecedes($1.name) }.map { $0.url! }
            volumes[url] = parts
            try open(url, parts)
            return 0
        }
        let names = Set(node.children.map { String(decoding: $0.name, as: UTF8.self).lowercased() })
        if !names.isDisjoint(with: ["config.toml", "pack.json"]) {
            skipped += 1
            return 0
        }
        var total = 0
        for child in node.children {
            total += 24 + child.name.count + child.size
            if child.open == nil { total += try visit(child) } else { try open(child.url!, [child.url!]) }
        }
        let size = total + 56, name = Self.name(node.url!)
        if sizes.contains(size) {
            folders.append((node, size))
            if records.filter({ $0.bytes == size }).count == 1 { originals.append(node.url!) }
        } else if let other = others.first(where: { $0.bytes == size }) {
            // Add-on versions are independent of the game release.
            refuse(name, GameText.otherVersion(other.label, gameVersion(others[0].version),
                                                gameVersion(records[0].version)))
        } else if node.children.contains(where: { $0.name.starts(with: "rom_switch".utf8) && $0.open == nil }) {
            refuse(name, GameText.folder)
        }
        return total
    }

    private mutating func open(_ url: URL, _ parts: [URL]) throws {
        let name = url.lastPathComponent
        switch url.pathExtension.lowercased() {
        case "keys", "zip", "7z", "rar": skipped += 1
        case "nca", "ncz", "tik":
            let file = try GamePackage(url, parts: parts)
            entries.append(GameEntry(name: name, package: file, start: 0, size: file.size))
            originals.append(url)
        case "nsp", "xci", "nsz", "xcz":
            do {
                entries += try gameEntries(GamePackage(url, parts: parts))
                originals += parts
            } catch let error as ModKitError {
                refuse(name, error.message)
            }
        default: break
        }
    }

    // Several add-ons share a size, and two can even share the same digest.
    mutating func take(_ record: GameRecord) throws -> (GameImage, URL)? {
        let shared = records.filter { $0.bytes == record.bytes }.count > 1
        for folder in folders where folder.size == record.bytes {
            let image = GameImage(folder.node)
            if try shared && image.stream({ _ in }) != record.sha256 { continue }
            folders.removeAll { $0.node.url == folder.node.url }
            return (image, folder.node.url!)
        }
        return nil
    }
}

func gameVersion(_ version: Int) -> String { "1.0.\(version >> 16)" }

private struct GameShelf {
    private let keys: GameKeys, tickets: GameTickets, base: String
    private var ncas = [String: NCA](), packed = Set<String>(), titles = [GameTitle]()
    private(set) var unread = Set<URL>()

    init(_ pile: inout GamePile, _ keys: GameKeys) throws {
        self.keys = keys
        tickets = try GameTickets(pile.entries)
        // An update's id is 0x800 above the application's.
        base = String(format: "%016lX", Int(pile.records[0].title, radix: 16)! - 0x800)
        let known = Set(pile.records.map(\.title) + [base])
        var skipped = [(source: URL, title: String)]()
        for entry in pile.entries where entry.name.hasSuffix(".nca") || entry.name.hasSuffix(".ncz") {
            let source = entry.package.url, id = String(entry.name.prefix(32))
            do {
                guard let nca = try NCA(entry, keys) else { continue }
                if entry.name.hasSuffix(".ncz") { packed.insert(id) } else { ncas[id] = nca }
                guard nca.isMeta else { continue }
                let title = try GameTitle(nca, keys, tickets)
                if known.contains(title.id) { titles.append(title) } else { skipped.append((source, title.id)) }
            } catch let error as ModKitError {
                unread.insert(source)
                if !keys.complaints.contains(error.message) {
                    pile.refuse(source.lastPathComponent, GameText.reading(error))
                }
            }
        }
        let groups = Dictionary(grouping: skipped, by: \.source)
        for source in groups.keys.sorted(by: { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }) {
            pile.refuse(source.lastPathComponent, GameText.otherTitles(groups[source]!.map(\.title)))
        }
    }

    func image(_ record: GameRecord) throws -> (GameImage, [GameEntry], Set<URL>)? {
        let hits = titles.filter { $0.id == record.title }
        let base = record.name == "romfs" ? titles.first { $0.id == self.base } : nil
        guard let title = hits.first(where: { $0.version == record.version }) ?? hits.first else {
            try require(base == nil, GameText.noUpdate)
            return nil
        }
        try require(title.version == record.version, record.name == "romfs"
            ? GameText.otherVersion("更新", gameVersion(title.version), gameVersion(record.version))
            : GameText.otherVersion(" DLC ", "v\(title.version)", "v\(record.version)"))
        try require(record.name != "romfs" || base != nil, GameText.noBase)
        let main = try nca(title), under = try base.map(nca)
        let section = try main.section(NCA.rom, keys, tickets)
        guard let rom = try section.rom(over: under?.section(NCA.rom, keys, tickets)),
              let tree = try GameNode.tree(rom: rom) else {
            throw section.key.map { keys.reject($0.name) } ?? ModKitError(GameText.damaged)
        }
        let image = GameImage(tree)
        try require(image.size == record.bytes, GameText.altered)
        let content = [main] + (under.map { [$0] } ?? [])
        var sources = Set(content.map { $0.entry.package.url })
        sources.insert(title.package.url)
        if let base { sources.insert(base.package.url) }
        try sources.formUnion(content.compactMap(tickets.source))
        return (image, content.map(\.entry), sources)
    }

    /// The packages that still hold content of a record, whether or not it can be imported.
    func packages(_ record: GameRecord) -> Set<URL> {
        let ids = record.name == "romfs" ? [record.title, base] : [record.title]
        return Set(titles.filter { title in
            ids.contains(title.id) && title.main.map { ncas[$0] != nil || packed.contains($0) } == true
        }.map(\.package.url))
    }

    private func nca(_ title: GameTitle) throws -> NCA {
        let id = title.main ?? ""
        guard let nca = ncas[id] else {
            throw ModKitError(packed.contains(id) ? GameText.packed() : GameText.lost(id))
        }
        return nca
    }
}
