import Foundation
import PJDModKit

public final class Edits {
    public struct Snapshot {
        private let home: DeviceHome
        private let keys: [String]
        private let mods: URL?
        fileprivate let bytes: Data?
        fileprivate let fields: Data?

        public init(home: DeviceHome, note: Bool = false, profile: Bool = false) throws {
            self.home = home
            let file = home.mods.appendingPathComponent("mods.json")
            mods = note ? nil : file
            bytes = try !note && FileManager.default.fileExists(atPath: file.path) ? Data(contentsOf: file) : nil
            let keys = note ? ["notes"] : profile ? Profiles.keys : []
            self.keys = keys
            fields = try keys.isEmpty ? nil : JSON.object(ManagerFile(home).doc.pairs.filter {
                keys.contains($0.0)
            }).canonical()
        }

        public func write() throws {
            if let fields {
                try ManagerFile(home).replace(keys, with: JSON.parse(fields, name: "manager.json"))
            }
            if let mods {
                if let bytes {
                    try bytes.write(to: mods, options: .atomic)
                } else if FileManager.default.fileExists(atPath: mods.path) {
                    try FileManager.default.removeItem(at: mods)
                }
            }
        }
    }

    public weak var manager: UndoManager?
    private let restore: (Snapshot) -> Void

    public init(restore: @escaping (Snapshot) -> Void) { self.restore = restore }

    public func record(_ title: String, before: Snapshot, after: Snapshot) {
        guard before.bytes != after.bytes || before.fields != after.fields else { return }
        manager?.registerUndo(withTarget: self) { edits in
            edits.record(title, before: after, after: before)
            edits.restore(before)
        }
        manager?.setActionName(title)
    }

    public func clear() { manager?.removeAllActions(withTarget: self) }
}
