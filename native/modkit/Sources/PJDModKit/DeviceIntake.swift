import Foundation

struct PCBatch {
    let folder: URL
    let packs: [(URL, PCOrder)]
    var keys = [URL]()
    var hasGame = false
}

package struct PCOrder: Codable, Equatable {
    var group: String
    let rank: Int
    let enabled: Bool
}

// What the player handed over, sorted by what it is.
public struct DeviceIntake {
    public private(set) var mods = [URL](), keys = [URL](), game = [URL]()

    private(set) var orders = [URL: PCOrder]()

    public init(_ picked: [URL]) throws {
        var paired = Set<URL>()
        for file in picked where file.lastPathComponent.lowercased() == "config.toml" {
            if let batch = try pcList(file, picked: picked) {
                paired.insert(file)
                paired.insert(batch.folder)
                add(batch)
            }
        }
        for url in picked where !paired.contains(url) {
            if try collect(url) { game.append(url) }
        }
    }

    private mutating func add(_ batch: PCBatch) {
        for (pack, order) in batch.packs {
            mods.append(pack)
            orders[pack] = order
        }
    }

    static func entries(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent.utf8.lexicographicallyPrecedes($1.lastPathComponent.utf8) }
    }

    // Game import needs the original folder, even when only a descendant has game files.
    private mutating func collect(_ url: URL) throws -> Bool {
        if try !url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory! {
            switch url.pathExtension.lowercased() {
            case "zip", "7z", "rar": mods.append(url)
            case "keys": keys.append(url)
            default: return true
            }
            return false
        }

        if let batch = try pcList(url, receiving: true) {
            add(batch)
            keys += batch.keys
            return batch.hasGame
        }
        let children = try Self.entries(in: url)
        if try children.contains(where: { child in
            guard ["config.toml", "pack.json"].contains(child.lastPathComponent.lowercased()) else { return false }
            return try !child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory!
        }) {
            mods.append(url)
            return false
        }
        var hasGame = false
        for child in children {
            if try collect(child) { hasGame = true }
        }
        return hasGame
    }
}
