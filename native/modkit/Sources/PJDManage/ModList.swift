import Foundation
import PJDModKit

public struct ModList {
    public enum Status { case all, enabled, disabled, problems }
    public var kind: PackKind?
    public var status = Status.all
    public var order = [KeyPathComparator<DevicePack>]()
    public var canMove: Bool { kind == .resources && order.isEmpty }

    public init() {}

    public func rows(_ packs: [DevicePack], search: String) -> [DevicePack] {
        let filtered = packs.filter { row in
            if let kind, row.kind != kind { return false }
            switch status {
            case .enabled where !row.enabled, .disabled where row.enabled: return false
            case .problems where row.problem.isEmpty: return false
            default: break
            }
            return search.isEmpty || row.title.localizedStandardContains(search)
                || row.author.localizedStandardContains(search)
                || row.songs.contains { $0.title.localizedStandardContains(search) }
        }
        return order.isEmpty ? filtered : filtered.sorted(using: order)
    }

    // The table reports a gap in the filtered list, while the library orders all resources.
    public func move(_ ids: Set<String>, to target: Int, visible: [DevicePack],
                     resources: [DevicePack]) -> (offsets: IndexSet, destination: Int)? {
        guard !ids.isEmpty, ids.isSubset(of: visible.map(\.id)) else { return nil }
        let offsets = IndexSet(resources.indices.filter { ids.contains(resources[$0].id) })
        let after = target == visible.count
        let anchor = visible[after ? target - 1 : target].id
        let index = resources.firstIndex { $0.id == anchor }!
        return (offsets, index + (after ? 1 : 0))
    }
}
