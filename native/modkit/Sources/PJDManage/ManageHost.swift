import Foundation
import PJDModKit

public protocol ManageHost {
    var home: DeviceHome { get }
    var app: String { get }
    var version: String { get }
    var gameQueue: DispatchQueue { get }
    var mounted: [String] { get }
    var canRemoveDLC: Bool { get }
    func pick(folder: Bool, game: GameModel)
    func task(title: String, background: Bool) -> ManageTask
    func logMemory(_ event: String)
    func quit()
}

public protocol ManageTask {
    var flag: Progress { get }
    func update(_ subtitle: String, _ amount: (done: Int, total: Int)?)
    func finish(success: Bool)
}

extension ManageHost {
    func capacity() throws -> Int {
        let values = try home.mods.resourceValues(forKeys: [.volumeAvailableCapacityKey,
                                                             .volumeAvailableCapacityForImportantUsageKey])
        return max(values.volumeAvailableCapacity!, Int(values.volumeAvailableCapacityForImportantUsage!))
    }

    func library() throws -> DeviceLibrary {
        try DeviceLibrary(mods: home.mods, base: home.base, mod: home.base.appendingPathComponent("MOD"))
    }
}
