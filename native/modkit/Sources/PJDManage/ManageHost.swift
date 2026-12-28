import Foundation
import PJDModKit

public protocol ManageHost {
    var home: DeviceHome { get }
    var app: String { get }
    var version: String { get }
    // iPad keeps the original three independent queues. On Mac the game and MOD jobs share
    // one queue for library changes, while new files can still arrive on the receive queue.
    var modQueue: DispatchQueue { get }
    var receiveQueue: DispatchQueue { get }
    var gameQueue: DispatchQueue { get }
    var mounted: [String] { get }
    var profiles: Profiles? { get }
    var canRemoveDLC: Bool { get }
    func changeData(_ work: () throws -> Void) throws -> Bool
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

func freeSpace(at folder: URL) throws -> Int {
    // The long-lived home.mods URL caches resource values across imports.
    let volume = URL(fileURLWithPath: folder.path, isDirectory: true)
    let values = try volume.resourceValues(forKeys: [.volumeAvailableCapacityKey,
                                                     .volumeAvailableCapacityForImportantUsageKey])
    return max(values.volumeAvailableCapacity!, Int(values.volumeAvailableCapacityForImportantUsage!))
}

extension ManageHost {
    func capacity() throws -> Int { try freeSpace(at: home.mods) }

    func apply(_ library: DeviceLibrary, progress: (String, Int, Int) -> Void = { _,_,_ in },
               cancelled: () -> Bool = { false }) throws {
        var saved = profiles
        try library.apply(mounted: mounted, histories: saved?.histories, progress: progress, cancelled: cancelled)
        try saved?.applied(home)
    }

    func library() throws -> DeviceLibrary {
        try DeviceLibrary(mods: home.mods, base: home.base, mod: home.base.appendingPathComponent("MOD"))
    }
}
