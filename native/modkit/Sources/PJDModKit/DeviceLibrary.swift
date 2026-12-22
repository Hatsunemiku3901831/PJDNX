import Foundation

public struct DeviceLibrary {
    let root: URL
    let base: DeviceBase
    let catalog: DeviceCatalog
}

extension DeviceLibrary {
    public init(mods: URL, base: URL, mod: URL) throws {
        let tables = try DeviceBase(base)
        try self.init(root: mods, base: tables, catalog: DeviceCatalog(tables, mod: mod))
    }

    public static func removeUnusedLayers(mods: URL, mounted: String) throws {
        let layers = mods.appendingPathComponent("Layers")
        guard !exists(mods.appendingPathComponent("boot-error.txt")), exists(layers) else { return }
        let current = mods.appendingPathComponent("current")
        let selected = try exists(current) ? JSON.read(current.path)["layer"].text : ""
        let fm = FileManager.default
        for name in try fm.contentsOfDirectory(atPath: layers.path) where name != mounted && name != selected {
            try fm.removeItem(at: layers.appendingPathComponent(name))
        }
    }

    package func list() throws -> JSON {
        let packs = try packages()
        let selected = try DeviceSelection(enabledSongs(packs))
        let current = root.appendingPathComponent("current")
        let error = root.appendingPathComponent("boot-error.txt")
        // After a boot error no layer is mounted, and current may be the very file the host could not read.
        let previous = try exists(current) && !exists(error) ? JSON.read(current.path)["selection"].text : fingerprint(.array([]))
        return try ["packs": .array(packs), "pending": .bool(fingerprint(.array(selected.choices)) != previous),
                    "bootError": exists(error) ? .string(String(contentsOf: error, encoding: .utf8)) : .null]
    }

    public func setEnabled(_ id: String, enabled: Bool) throws {
        var disabled = try disabledIDs()
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
        try edit { try $0.saveDisabled(disabled) }
    }

    public func delete(_ id: String) throws {
        let pack = try JSON.read(root.appendingPathComponent("Packs/\(id)/pack.json").path)
        try edit { update in
            try update.removePack(pack)
            try update.saveDisabled(disabledIDs().subtracting([id]))
        }
    }

    public func apply(mounted: String) throws {
        let selected = try DeviceSelection(enabledSongs(packages()))
        let layers = root.appendingPathComponent("Layers")
        let names = try exists(layers) ? FileManager.default.contentsOfDirectory(atPath: layers.path) : []
        try edit { update in
            var keep = [mounted]
            if selected.choices.isEmpty {
                try update.remove("current")
            } else {
                let next = String((names.compactMap(Int.init).max() ?? 0) + 1)
                let output = update.work.appendingPathComponent("layer")
                let hash = try catalog.compose(root, out: output, choices: selected.choices,
                                               bindings: selected.bindings, labels: selected.labels)
                try update.move(output, to: "Layers/" + next)
                try update.save(["layer": .string(next), "manifest": .string(hash),
                                 "selection": .string(fingerprint(.array(selected.choices)))], as: "current")
                keep.append(next)
            }
            for name in names where !keep.contains(name) { try update.remove("Layers/" + name) }
            try update.remove("boot-error.txt")
        }
    }

    func packages() throws -> [JSON] {
        let packs = root.appendingPathComponent("Packs")
        if !exists(packs) { return [] }
        let disabled = try disabledIDs()
        let names = try FileManager.default.contentsOfDirectory(atPath: packs.path)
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

    func ledger() throws -> [JSON] {
        let path = root.appendingPathComponent("ledger.json")
        return try exists(path) ? JSON.read(path.path)["songs"].items : base.doc["ledger"].items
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
    var bindings: JSON = [:]
    var labels = [String:String]()

    init(_ songs: [JSON]) throws {
        let valid = try songs.filter { try $0["status"].text == "ok" }
        var refs = [(String,JSON)]()
        for song in try valid.sorted(by: { try $0["slot"].integer < $1["slot"].integer }) {
            let id = try song["id"].text, costumes = try song["bindings"]
            choices.append(try ["id": .string(id), "slot": song["slot"], "lock": song["lock"]])
            if costumes.truth { refs.append((id, costumes)) }
            labels[id] = try "\(id) PV\(song["original"].integer)"
        }
        bindings = .object(refs)
    }
}

func exists(_ file: URL) -> Bool {
    FileManager.default.fileExists(atPath: file.path)
}

// Keep replaced entries in the operation's temporary directory until all renames succeed.
struct DeviceUpdate {
    let root: URL, work: URL
    var changes = [(URL,URL)]()

    mutating func saveDisabled(_ ids: Set<String>) throws {
        let sorted = ids.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        try save(["format": .string("pjdios-device-mods/1"), "disabled": .strings(sorted)], as: "mods.json")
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
        try remove("Packs/" + pack["id"].text)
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
