import Foundation

// What the player handed over, sorted by what it is.
public struct DeviceIntake {
    public private(set) var mods = [URL](), keys = [URL](), game = [URL]()

    public init(_ picked: [URL]) throws {
        for url in picked {
            if try collect(url) { game.append(url) }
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
