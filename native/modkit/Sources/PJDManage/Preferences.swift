import Foundation
import PJDModKit

public enum OverlayItem: String, Codable, CaseIterable {
    case fps, memory, cpu, gpu
}

public struct Preferences: Equatable {
    private struct Values: Codable {
        var fullscreen: Bool?
        var screenshots: String?
        var display120: Bool?
        var metalfx: Bool?
        var gameHz: Int?
        var stageHz: Int?
        var overlay: Bool?
        var overlayItems: [OverlayItem]?
        var keys: [String: [String]]?
    }

    public var fullscreen = false
    public var screenshots: String
    public var display120 = false
    public var metalfx = false
    public var gameHz = 120
    public var stageHz = 120
    public var overlay = false
    public var overlayItems: Set<OverlayItem> = [.fps]
    public var keys: [String: [String]]?
    private let original: String

    public init(app: String) {
        original = NSHomeDirectory() + "/Pictures/" + app
        screenshots = original
    }

    public init(app: String, place: URL) throws {
        self.init(app: app)
        let file = place.appendingPathComponent("settings.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let values = try readJSON(Values.self, file)
        fullscreen = values.fullscreen ?? false
        screenshots = values.screenshots ?? original
        display120 = values.display120 ?? false
        metalfx = values.metalfx ?? false
        gameHz = values.gameHz ?? 120
        stageHz = values.stageHz ?? 120
        overlay = values.overlay ?? false
        overlayItems = Set(values.overlayItems ?? [.fps])
        keys = values.keys
    }

    public func save(to place: URL) throws {
        let values = Values(fullscreen: fullscreen ? true : nil,
                            screenshots: screenshots == original ? nil : screenshots,
                            display120: display120 ? true : nil, metalfx: metalfx ? true : nil,
                            gameHz: gameHz == 120 ? nil : gameHz, stageHz: stageHz == 120 ? nil : stageHz,
                            overlay: overlay ? true : nil,
                            overlayItems: overlayItems == [.fps] ? nil : OverlayItem.allCases.filter(overlayItems.contains),
                            keys: keys)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(values).write(to: place.appendingPathComponent("settings.json"), options: .atomic)
    }
}

func readJSON<T: Decodable>(_ type: T.Type, _ file: URL) throws -> T {
    do { return try JSONDecoder().decode(type, from: Data(contentsOf: file)) }
    catch { throw ModKitError(file.path + "\n" + error.localizedDescription) }
}
