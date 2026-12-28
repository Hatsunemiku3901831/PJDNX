import Foundation
import PJDModKit

public final class Edits {
    public struct Snapshot {
        private let file: URL
        fileprivate let bytes: Data?

        public init(home: DeviceHome, note: Bool = false) throws {
            let file = note ? home.mods.deletingLastPathComponent().appendingPathComponent("manager.json")
                : home.mods.appendingPathComponent("mods.json")
            self.file = file
            bytes = FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
        }

        public func write() throws {
            if let bytes {
                try bytes.write(to: file, options: .atomic)
            } else {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    public weak var manager: UndoManager?
    private let restore: (Snapshot) -> Void

    public init(restore: @escaping (Snapshot) -> Void) { self.restore = restore }

    public func record(_ title: String, before: Snapshot, after: Snapshot) {
        guard before.bytes != after.bytes else { return }
        manager?.registerUndo(withTarget: self) { edits in
            edits.record(title, before: after, after: before)
            edits.restore(before)
        }
        manager?.setActionName(title)
    }

    public func clear() { manager?.removeAllActions(withTarget: self) }
}
