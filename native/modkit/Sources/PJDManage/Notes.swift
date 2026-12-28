import Foundation
import PJDModKit

public struct Notes {
    private var notes = [String: String]()
    private var other = [(String, JSON)]()

    public init() {}

    public init(home: DeviceHome) throws {
        let file = Self.file(home)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let doc = try JSON.read(file.path)
            notes = try doc.get("notes")?.fields ?? [:]
            other = try doc.pairs.filter { $0.0 != "notes" }
        } catch { throw ModKitError(file.path + "\n" + DeviceText.reason(error)) }
    }

    public subscript(id: String) -> String {
        get { notes[id] ?? "" }
        set { notes[id] = newValue.isEmpty ? nil : newValue }
    }

    public func save(home: DeviceHome) throws {
        try JSON.object(other + [("notes", .fields(notes))]).save(Self.file(home).path)
    }

    private static func file(_ home: DeviceHome) -> URL {
        home.mods.deletingLastPathComponent().appendingPathComponent("manager.json")
    }
}
