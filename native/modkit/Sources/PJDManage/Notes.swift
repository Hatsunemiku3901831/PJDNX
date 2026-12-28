import Foundation
import PJDModKit

public struct Notes {
    private var notes = [String: String]()

    public init() {}

    public init(home: DeviceHome) throws {
        let manager = try ManagerFile(home)
        do {
            notes = try manager.doc.get("notes")?.fields ?? [:]
        } catch { throw ModKitError(manager.file.path + "\n" + DeviceText.reason(error)) }
    }

    public subscript(id: String) -> String {
        get { notes[id] ?? "" }
        set { notes[id] = newValue.isEmpty ? nil : newValue }
    }

    public func save(home: DeviceHome) throws {
        try ManagerFile(home).replace(["notes"], with: ["notes": .fields(notes)])
    }
}
