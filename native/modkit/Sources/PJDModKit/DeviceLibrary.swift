import Foundation

private final class SceneCache {
    var official: Set<String>?
}

public struct DeviceLibrary {
    let root: URL
    let base: DeviceBase
    let catalog: DeviceCatalog
    private let sceneCache = SceneCache()
}

extension DeviceLibrary {
    public init(mods: URL, base: URL, mod: URL) throws {
        let tables = try DeviceBase(base)
        try self.init(root: mods, base: tables, catalog: DeviceCatalog(tables, mod: mod))
    }

    static func layerRecords(_ mods: URL) throws -> [JSON?] {
        let file = mods.appendingPathComponent("current")
        // A boot failure may have been caused by current itself.
        guard !exists(mods.appendingPathComponent("boot-error.txt")), exists(file) else { return [nil, nil, nil, nil] }
        return try records(JSON.read(file.path))
    }

    private static func records(_ current: JSON) throws -> [JSON?] {
        let songs: JSON? = try current.get("layer") == nil ? nil
            : .object(current.pairs.filter { $0.0 != "scenes" && $0.0 != "costumes" && $0.0 != "resources" })
        return [songs, current.get("scenes"), current.get("costumes"), current.get("resources")]
    }

    public static func removeUnusedLayers(mods: URL, mounted: [String]) throws {
        let layers = mods.appendingPathComponent("Layers")
        guard !exists(mods.appendingPathComponent("boot-error.txt")), exists(layers) else { return }
        let keep = try mounted + layerRecords(mods).compactMap { try $0?["layer"].text }
        let fm = FileManager.default
        for name in try fm.contentsOfDirectory(atPath: layers.path) where !keep.contains(name) {
            try fm.removeItem(at: layers.appendingPathComponent(name))
        }
    }

    package func list() throws -> JSON {
        let packs = try orderedPackages()
        let selected = try selections(packs)
        let previous = try Self.layerRecords(root)
        let pending = try zip(selected.choices, previous).contains { rows, record in
            try rows.isEmpty ? record != nil : record?.get("selection")?.text != selection(rows)
        }
        let error = root.appendingPathComponent("boot-error.txt")
        return try ["packs": .array(packs), "pending": .bool(pending),
                    "pv": backgrounds(selected.tracks, selected.scenes),
                    "bootError": exists(error) ? .string(String(contentsOf: error, encoding: .utf8)) : .null]
    }

    // Songs imported before this was recorded have no entry.
    private func backgrounds(_ songs: [JSON], _ plan: SceneLayerPlan) throws -> JSON {
        try .object(songs.compactMap { song in
            guard try song["status"].text == "ok", let pv = song.get("pv") else { return nil }
            let id = try song["id"].text
            let state = plan.states[id], shown = state?.shown == true
            var notes = try (state?.notes ?? []) + pv["charts"].strings
            if !shown { notes += try pv["movie"].strings }
            notes += try song.get("notes")?.strings ?? []
            return try (id, ["shown": shown ? .string("3d") : pv["base"], "notes": .strings(notes)])
        })
    }

    public func setEnabled(_ id: String, enabled: Bool) throws {
        var disabled = try disabledIDs()
        if enabled {
            disabled.remove(id)
        } else {
            disabled.insert(id)
        }
        try edit { try $0.saveMods(disabled: disabled, order: order()) }
    }

    public func delete(_ id: String) throws {
        let pack = try JSON.read(root.appendingPathComponent("Packs/\(id)/pack.json").path)
        try edit { update in
            try update.removePack(pack)
            let remaining = try order().filter { !$0.utf8.elementsEqual(id.utf8) }
            try update.saveMods(disabled: disabledIDs().subtracting([id]), order: remaining)
        }
    }

    public func setOrder(_ ids: [String]) throws {
        let resources = try packages().filter { try packKind($0) == .resources }.map { Data(try $0["id"].text.utf8) }
        try require(ids.count == resources.count && Set(ids.map { Data($0.utf8) }) == Set(resources),
                    "排序要正好包含全部资源包")
        try edit { try $0.saveMods(disabled: disabledIDs(), order: ids) }
    }

    package func replaceMods(disabled: [String], order: [String]) throws {
        try edit { try $0.saveMods(disabled: Set(disabled), order: order) }
    }

    package func apply(mounted: [String], histories: [JSON]? = nil,
                       progress: (String, Int, Int) -> Void = { _,_,_ in },
                       cancelled: () -> Bool = { false }) throws {
        func check() throws { try require(!cancelled(), "已取消") }
        try check()
        let packs = try orderedPackages()
        let selected = try selections(packs)
        let previous = try [Self.layerRecords(root)] + (histories ?? []).map(Self.records)
        let layers = root.appendingPathComponent("Layers")
        let names = try exists(layers) ? FileManager.default.contentsOfDirectory(atPath: layers.path) : []
        try edit { update in
            var keep = mounted, next = names.compactMap(Int.init).max() ?? 0
            var current: JSON = [:]
            var composedSongs = false
            for (index, key) in ["songs", "scenes", "costumes", "resources"].enumerated() {
                if index == 1 && !composedSongs { progress(DeviceText.writing, 0, 0) }
                try check()
                let choices = selected.choices[index]
                if choices.isEmpty { continue }
                let selection = try selection(choices)
                let record: JSON
                let match = try previous.lazy.compactMap { $0[index] }.first { part in
                    guard try part.get("selection")?.text == selection else { return false }
                    if histories == nil { return true }
                    return (try? checkedLayer(root, part, base: catalog.manifest, prefix: "")) != nil
                }
                if let old = match {
                    record = old
                } else {
                    next += 1
                    // Undo needs a separate destination for each layer already moved into the library.
                    let output = update.work.appendingPathComponent(key)
                    let hash: String
                    if key == "songs" {
                        let core = try selected.core.map { try EdenCore($0.folder, songs: Set($0.songs)) }
                        let songs = selected.songs
                        let covers = (try? previousCovers(previous[0][0], songs.choices)) ?? [:]
                        hash = try catalog.compose(root, out: output, choices: songs.choices,
                                                   bindings: songs.bindings, labels: songs.labels, previous: covers,
                                                   core: core, progress: progress, cancelled: cancelled)
                        composedSongs = true
                    } else if key == "scenes" {
                        let layer = try layers.appendingPathComponent(current["layer"].text)
                        let database = layer.appendingPathComponent("romfs/" + databasePath)
                        let facts = try JSON.read(base.files.appendingPathComponent("scenes.json").path)
                        hash = try sceneLayer(selected.scenes, ready: root.appendingPathComponent("ready"),
                                              songs: sceneSongs(packs), database: database,
                                              bones: facts["bones"].strings, out: output, base: catalog.manifest)
                    } else {
                        let folders = try choices.map {
                            try root.appendingPathComponent("ready/\(key)/\($0["id"].text)")
                        }
                        let compose = key == "costumes" ? costumeLayer : resourceLayer
                        hash = try compose(folders, output, catalog.manifest)
                    }
                    try check()
                    try update.move(output, to: "Layers/\(next)")
                    record = ["layer": .string(String(next)), "manifest": .string(hash),
                              "selection": .string(selection)]
                }
                current = try key == "songs" ? record : current.merging(.object([(key, record)]))
                keep.append(try record["layer"].text)
            }
            try check()
            if current.truth { try update.save(current, as: "current") } else { try update.remove("current") }
            for name in names where !keep.contains(name) { try update.remove("Layers/" + name) }
            try update.remove("boot-error.txt")
            try check()
        }
    }

    // A base change invalidates the whole layer, but not the song's own cover.
    private func previousCovers(_ record: JSON?, _ choices: [JSON]) throws -> [Int:PreviousCover] {
        guard let record else { return [:] }
        let layer = try root.appendingPathComponent("Layers/" + record["layer"].text)
        let data = try Data(contentsOf: layer.appendingPathComponent("layer.json"))
        guard try sha256(data) == record["manifest"].text else { return [:] }
        let doc = try JSON.parse(data, name: "layer.json")
        guard try doc["format"].text == "pjdios-device-layer/1", let songs = doc.get("songs") else { return [:] }
        let files = try Dictionary(uniqueKeysWithValues: doc["files"].pairs)
        for (path, file) in files {
            var info = stat()
            guard lstat(layer.appendingPathComponent(path).path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  try Int(info.st_size) == file["bytes"].integer else { return [:] }
        }
        let old = try Dictionary(uniqueKeysWithValues: songs.items.map { (try $0["slot"].integer, $0) })
        var covers = [Int:PreviousCover]()
        for song in choices {
            let slot = try song["slot"].integer
            guard let row = old[slot], try row["id"].text == song["id"].text,
                  try row["lock"].text == song["lock"].text else { continue }
            let path = "romfs/" + coverPath(slot)
            guard let file = files[path] else { return [:] }
            covers[slot] = PreviousCover(file: layer.appendingPathComponent(path), record: file)
        }
        return covers
    }

    /// A layer fits only the overlay it was made for, so a new base makes every layer stale.
    private func selection(_ choices: [JSON]) throws -> String {
        try fingerprint(["base": .string(catalog.manifest), "choices": .array(choices)])
    }

    private func orderedPackages() throws -> [JSON] {
        let packs = try packages()
        let ids = try order().map { Data($0.utf8) }
        let byID = try Dictionary(packs.map { (Data(try $0["id"].text.utf8), $0) }, uniquingKeysWith: { a, _ in a })
        let ordered = Set(ids)
        return try ids.compactMap { byID[$0] } + packs.filter { !ordered.contains(Data(try $0["id"].text.utf8)) }
    }

    private typealias CoreSelection = (folder: URL, songs: [String])

    private func selections(_ packs: [JSON]) throws
        -> (songs: DeviceSelection, scenes: SceneLayerPlan, choices: [[JSON]], tracks: [JSON], core: CoreSelection?) {
        let tracks = try dressedSongs(packs, wardrobe: wardrobe(packs))
        let songs = try DeviceSelection(tracks)
        var choices = try songs.choices.map { row in
            guard let bindings = try songs.bindings[row["id"].text] else { return row }
            return try row.merging(["bindings": bindings])
        }
        func parts(_ key: String) throws -> [JSON] {
            try packs.compactMap { pack in
                guard try pack["enabled"].boolean, let part = pack.get("parts")?.get(key) else { return nil }
                return try ["id": pack["id"], "part": part]
            }
        }
        let core = try coreSelection(packs, needsVoices: choices.isEmpty)
        if let core {
            var cores = try parts("core")
            cores[0] = try cores[0].merging(["songs": .strings(core.songs)])
            choices += cores
        }
        let (plan, scenes) = try sceneSelection(packs, songs: choices)
        let costumes = try parts("costumes").sorted {
            try $0["id"].text.utf8.lexicographicallyPrecedes($1["id"].text.utf8)
        }
        return try (songs, plan, [choices, scenes, costumes, parts("resources")], tracks, core)
    }

    private func coreSelection(_ packs: [JSON], needsVoices: Bool) throws -> CoreSelection? {
        guard let pack = try packs.first(where: {
            try $0["enabled"].boolean && $0.get("parts")?.get("core") != nil
        }) else { return nil }
        if needsVoices && pack.get("core")?.get("voices")?.truth != true { return nil }
        let author = try pack["author"].text
        let tracks = try enabledSongs(packs.filter { try $0["author"].text == author })
        let ids = try tracks.filter { try $0["status"].text == "ok" }.map { try $0["id"].text }
        let folder = try root.appendingPathComponent("ready/core/" + pack["id"].text)
        return (folder, ids.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
    }

    private func sceneSelection(_ packs: [JSON], songs: [JSON]) throws -> (SceneLayerPlan, [JSON]) {
        typealias Pack = (id: String, title: String, part: JSON)
        var shared = [Pack](), tracks = [Pack](), parts = [String: JSON]()
        for pack in packs where try pack["enabled"].boolean {
            guard let part = pack.get("parts")?.get("scenes") else { continue }
            let id = try pack["id"].text
            let file = root.appendingPathComponent("ready/scenes/\(id)/part.json")
            guard exists(file) else { continue }
            let entry: Pack = try (id, displayName(pack), JSON.read(file.path))
            if try entry.part["songs"].truth { tracks.append(entry) } else { shared.append(entry) }
            parts[id] = ["id": .string(id), "part": part]
        }
        let ordered = shared + tracks.sorted { $0.id.utf8.lexicographicallyPrecedes($1.id.utf8) }
        if !ordered.isEmpty, sceneCache.official == nil {
            let facts = try SceneFacts(base.files, DeviceFacts(base.files))
            sceneCache.official = Set(facts.names.flatMap { kind, names in names.map(kind.dependency) })
        }
        let plan = try scenePlan(ordered, official: sceneCache.official ?? [])
        if plan.songs.isEmpty { return (plan, []) }
        let used = Set(plan.keys.map(\.pack) + plan.songs.map(\.pack))
        let signature = try fingerprint([
            "songs": .array(plan.songs.map { .strings([$0.pack, $0.song]) }),
            "keys": .array(plan.keys.map { .strings([$0.pack, $0.key]) }),
        ])
        var choices: [JSON] = try [["songs": .string(fingerprint(.array(songs))), "plan": .string(signature)]]
        for pack in ordered where used.contains(pack.id) { choices.append(parts[pack.id]!) }
        return (plan, choices)
    }

    private func sceneSongs(_ packs: [JSON]) throws -> [String: (slot: Int, movie: Bool)] {
        var songs = [String: (Int, Bool)]()
        for song in try enabledSongs(packs) where try song["status"].text == "ok" {
            if let pv = song.get("pv") {
                songs[try song["id"].text] = try (song["slot"].integer, pv["base"].text == "movie")
            }
        }
        return songs
    }

    func wardrobe(_ packs: [JSON]) throws -> [(pack: String, rows: [JSON])] {
        try packs.compactMap { pack -> (pack: String, rows: [JSON])? in
            guard try pack["enabled"].boolean, let rows = pack.get("costumes") else { return nil }
            return try (pack["id"].text, rows.items)
        }.sorted { $0.pack.utf8.lexicographicallyPrecedes($1.pack.utf8) }
    }

    func dressedSongs(_ packs: [JSON], wardrobe: [(pack: String, rows: [JSON])]) throws -> [JSON] {
        try packs.filter { try $0["enabled"].boolean }.flatMap {
            try dress($0["songs"].items, owner: $0["id"].text, wardrobe: wardrobe)
        }
    }

    func dress(_ songs: [JSON], owner: String, wardrobe: [(pack: String, rows: [JSON])]) throws -> [JSON] {
        let official = try base.doc["costumes"]
        let ordered = wardrobe.filter { $0.pack.utf8.elementsEqual(owner.utf8) }
            + wardrobe.filter { !$0.pack.utf8.elementsEqual(owner.utf8) }
        func match(_ role: String, _ source: Int) throws -> (String, JSON)? {
            for (id, rows) in ordered {
                if let row = try rows.first(where: {
                    try $0["status"].text == "ok" && $0["character"].text.utf8.prefix(3).elementsEqual(role.utf8)
                        && $0["sourceCos"].integer == source
                }) {
                    return (id, row)
                }
            }
            return nil
        }
        return try songs.map { song in
            guard try song["status"].text == "ok" else { return song }
            var bindings = [(String, JSON)](), notes = try song.get("notes")?.strings ?? []
            for (key, ref) in try song["bindings"].pairs {
                let role = try ref["character"].text, source = try ref["source"].integer
                guard let numbers = official.get(role) else { continue }
                let choice: JSON
                if try numbers.items.contains(where: { try $0.integer == source }) {
                    if key.hasSuffix(".pv_costume") { continue }
                    choice = ["costume": .int(source)]
                } else if let (id, row) = try match(role, source) {
                    choice = try ["costume": row["cos"], "module": row["id"], "package": .string(id)]
                } else {
                    choice = ["costume": .int(1)]
                    if let part = key.firstMatch(of: #/performer\.(\d+)\./#), let actor = Int(part.1) {
                        let note = "第 \(actor + 1) 个角色的衣装（\(role) \(source) 号）现在没有，先用默认的。"
                            + "装上带它的衣装包或 DLC 以后会自动换回来"
                        if !notes.contains(note) { notes.append(note) }
                    }
                }
                let original: JSON = ["character": .string(role), "source": .int(source)]
                bindings.append((key, try original.merging(choice)))
            }
            return try song.merging(["bindings": .object(bindings), "notes": .strings(notes)])
        }
    }

    func packages() throws -> [JSON] {
        let packs = root.appendingPathComponent("Packs")
        if !exists(packs) { return [] }
        let disabled = try disabledIDs()
        let names = try FileManager.default.contentsOfDirectory(atPath: packs.path).filter { !$0.hasPrefix(".") }
        return try names.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.map { name in
            let pack = try JSON.read(packs.appendingPathComponent(name + "/pack.json").path)
            return try pack.merging(["enabled": .bool(!disabled.contains(name))])
        }
    }

    func enabledSongs(_ packs: [JSON]) throws -> [JSON] {
        try packs.filter { try $0["enabled"].boolean }.flatMap { try $0["songs"].items }
    }

    func disabledIDs() throws -> Set<String> {
        let path = root.appendingPathComponent("mods.json")
        return try exists(path) ? Set(JSON.read(path.path)["disabled"].strings) : []
    }

    func order() throws -> [String] {
        let path = root.appendingPathComponent("mods.json")
        return try exists(path) ? JSON.read(path.path).get("order")?.strings ?? [] : []
    }

    func ledger() throws -> [JSON] {
        let path = root.appendingPathComponent("ledger.json"), reserved = try base.doc["ledger"].items
        guard exists(path) else { return reserved }
        let rows = try JSON.read(path.path)["songs"].items, known = Set(try rows.map { try $0["id"].text })
        return try rows + reserved.filter { try !known.contains($0["id"].text) }
    }

    func temporary() throws -> URL {
        let url = root.appendingPathComponent("tmp/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func edit(_ body: (inout DeviceUpdate) throws -> Void) throws {
        var update = try DeviceUpdate(root: root, work: temporary())
        defer { try? FileManager.default.removeItem(at: update.work) }
        do {
            try body(&update)
        } catch {
            try update.undo()
            throw error
        }
    }
}

struct DeviceSelection {
    var choices = [JSON]()
    var bindings = [String:JSON]()
    var labels = [String:String]()

    init(_ songs: [JSON]) throws {
        let valid = try songs.filter { try $0["status"].text == "ok" }
        for song in try valid.sorted(by: { try $0["slot"].integer < $1["slot"].integer }) {
            let id = try song["id"].text, costumes = try song["bindings"]
            choices.append(try ["id": .string(id), "slot": song["slot"], "lock": song["lock"]])
            if costumes.truth { bindings[id] = costumes }
            labels[id] = try "\(id) PV\(song["original"].integer)"
        }
    }
}

func exists(_ file: URL) -> Bool {
    FileManager.default.fileExists(atPath: file.path)
}

// Keep replaced entries in the operation's temporary directory until all renames succeed.
struct DeviceUpdate {
    let root: URL, work: URL
    var changes = [(URL,URL)]()

    mutating func saveMods(disabled: Set<String>, order: [String]) throws {
        let sorted = disabled.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        var doc: JSON = ["format": .string("pjdios-device-mods/1"), "disabled": .strings(sorted)]
        if !order.isEmpty { doc = try doc.merging(["order": .strings(order)]) }
        try save(doc, as: "mods.json")
    }

    mutating func save(_ doc: JSON, as name: String) throws {
        let staged = work.appendingPathComponent("new/" + name)
        try doc.save(staged.path)
        let destination = root.appendingPathComponent(name)
        if exists(destination) {
            let previous = work.appendingPathComponent(UUID().uuidString)
            try FileManager.default.linkItem(at: destination, to: previous)
            try replace(staged, destination)
            changes.append((previous, destination))
        } else {
            try move(staged, to: name)
        }
    }

    mutating func move(_ item: URL, to name: String) throws {
        let target = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: item, to: target)
        changes.append((target, item))
    }

    mutating func remove(_ name: String) throws {
        let item = root.appendingPathComponent(name)
        if !exists(item) { return }
        let previous = work.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(at: item, to: previous)
        changes.append((previous, item))
    }

    mutating func removePack(_ pack: JSON) throws {
        for song in try pack["songs"].items where try song["status"].text == "ok" {
            try remove("ready/songs/" + song["id"].text)
        }
        let id = try pack["id"].text
        try remove("ready/costumes/" + id)
        try remove("ready/resources/" + id)
        try remove("ready/scenes/" + id)
        try remove("ready/core/" + id)
        try remove("Packs/" + id)
    }

    func undo() throws {
        for (source, target) in changes.reversed() { try replace(source, target) }
    }

    private func replace(_ source: URL, _ target: URL) throws {
        if rename(source.path, target.path) != 0 {
            throw ModKitError("\(target.path): \(String(cString: strerror(errno)))")
        }
    }
}
