import Foundation
import PJDModKit

struct ManagerFile {
    let file: URL
    let doc: JSON

    init(_ home: DeviceHome) throws {
        file = home.mods.deletingLastPathComponent().appendingPathComponent("manager.json")
        do {
            doc = try FileManager.default.fileExists(atPath: file.path) ? .object(JSON.read(file.path).pairs) : [:]
        } catch { throw ModKitError(file.path + "\n" + DeviceText.reason(error)) }
    }

    func replace(_ keys: [String], with fields: JSON) throws {
        let pairs = try doc.pairs.filter { !keys.contains($0.0) } + fields.pairs
        if pairs.isEmpty {
            try FileManager.default.removeItem(at: file)
        } else {
            try JSON.object(pairs).save(file.path)
        }
    }
}

public struct Profiles {
    public enum Change {
        case select(String), create(String), copy(String), rename(String), delete
    }

    private struct Entry {
        var name: String
        var disabled = [String]()
        var order = [String]()
        var applied: JSON?

        var json: JSON {
            var pairs: [(String, JSON)] = [("name", .string(name)), ("disabled", .strings(disabled)),
                                           ("order", .strings(order))]
            if let applied { pairs.append(("applied", applied)) }
            return .object(pairs)
        }
    }

    static let keys = ["profile", "profiles"]
    private var entries = [Entry(name: "默认")]
    private var index = 0
    public var name: String { entries[index].name }
    public var names: [String] { entries.map(\.name) }
    var histories: [JSON] { entries.compactMap(\.applied) }

    public init() {}

    public init(home: DeviceHome) throws {
        let manager = try ManagerFile(home)
        if let profiles = manager.doc.get("profiles") {
            do {
                entries = try profiles.items.map {
                    try Entry(name: $0["name"].text, disabled: $0["disabled"].strings, order: $0["order"].strings,
                              applied: $0.get("applied"))
                }
                let active = try manager.doc["profile"].text
                guard let selected = names.firstIndex(of: active) else { throw ModKitError(active) }
                index = selected
            } catch { throw ModKitError(manager.file.path + "\n" + DeviceText.reason(error)) }
        } else if !FileManager.default.fileExists(atPath: home.mods.appendingPathComponent("boot-error.txt").path) {
            entries[index].applied = try Self.current(home)
        }
        let file = home.mods.appendingPathComponent("mods.json")
        if FileManager.default.fileExists(atPath: file.path) {
            let mods = try JSON.read(file.path)
            entries[index].disabled = try mods["disabled"].strings
            entries[index].order = try mods.get("order")?.strings ?? []
        } else {
            entries[index].disabled = []
            entries[index].order = []
        }
    }

    private static func current(_ home: DeviceHome) throws -> JSON? {
        let file = home.mods.appendingPathComponent("current")
        return try FileManager.default.fileExists(atPath: file.path) ? JSON.read(file.path) : nil
    }

    private func save(_ home: DeviceHome) throws {
        let saved: JSON = ["profile": .string(name), "profiles": .array(entries.map(\.json))]
        try ManagerFile(home).replace(Self.keys, with: saved)
    }

    mutating func applied(_ home: DeviceHome) throws {
        entries[index].applied = try Self.current(home)
        try save(home)
    }

    mutating func remove(_ id: String, home: DeviceHome) throws {
        for i in entries.indices {
            entries[i].disabled.removeAll { $0 == id }
            entries[i].order.removeAll { $0 == id }
        }
        try save(home)
    }

    mutating func change(_ change: Change, home: DeviceHome, library: DeviceLibrary) throws {
        let order = entries[index].order
        switch change {
        case .select(let name): index = names.firstIndex(of: name)!
        case .create(let name), .copy(let name):
            var entry = entries[index]
            entry.name = name
            if case .create = change { entry.disabled = [] }
            index = entries.count
            entries.append(entry)
        case .rename(let name): entries[index].name = name
        case .delete:
            entries.remove(at: index)
            index = 0
        }
        let known = Set(entries[index].order)
        let first = order.firstIndex(where: known.contains) ?? order.endIndex
        let tail = order[first...].filter { !known.contains($0) }
        entries[index].order = Array(order[..<first]) + entries[index].order + tail
        try save(home)
        try library.replaceMods(disabled: entries[index].disabled, order: entries[index].order)
    }
}
