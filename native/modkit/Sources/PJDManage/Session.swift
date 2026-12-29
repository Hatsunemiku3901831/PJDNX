import Foundation
import PJDModKit

final class SessionLock {
    private let fd: Int32

    init?(_ file: URL, wait: Bool = false) throws {
        let handle = open(file.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard handle >= 0 else { throw ModKitError(file.path + "\n" + String(cString: strerror(errno))) }
        while flock(handle, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if code != EWOULDBLOCK || !wait {
                close(handle)
                if code == EWOULDBLOCK { return nil }
                throw ModKitError(file.path + "\n" + String(cString: strerror(code)))
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        fd = handle
    }

    deinit { close(fd) }
}

public final class Session {
    public let place: URL
    private let manager: SessionLock
    public private(set) var data: URL
    public private(set) var profiles: Profiles?
    public private(set) var mounted = [String]()
    public private(set) var playing = false
    public var canRemoveDLC: Bool { !playing }

    public static func place(for identifier: String) -> URL {
        let game = identifier.dropLast(".manager".count)
        let path = ProcessInfo.processInfo.environment["PJD_HOME"] ?? NSHomeDirectory()
            + "/Library/Application Support/" + game
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    public init?(place: URL) throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        guard let lock = try SessionLock(place.appendingPathComponent("manager.lock")) else { return nil }
        manager = lock
        self.place = place.resolvingSymlinksInPath()
        data = self.place.appendingPathComponent("Data", isDirectory: true)
    }

    private func locate() throws -> Bool {
        let file = place.appendingPathComponent("location")
        let fm = FileManager.default
        if fm.fileExists(atPath: file.path) {
            let path = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines)
            data = URL(fileURLWithPath: path, isDirectory: true)
            guard fm.isReadableFile(atPath: path) else { return false }
        } else {
            data = place.appendingPathComponent("Data", isDirectory: true)
        }
        do { try fm.createDirectory(at: data.appendingPathComponent("Documents"), withIntermediateDirectories: true) }
        catch { return false }
        return true
    }

    public func start(host: ManageHost) throws -> (intake: Intake, boot: DeviceBoot.State, mods: ModModel?)? {
        guard try locate() else { return nil }
        let intake = Intake(host: host)
        try withExtendedLifetime(acquire()) { _ in try intake.start() }
        let boot = DeviceBoot(host.home).state
        return (intake, boot, boot == .ready ? ModModel(intake: intake) : nil)
    }

    public func changeData(_ work: () throws -> Void) throws -> Bool {
        try withExtendedLifetime(acquire()) { _ in
            guard !playing else { return false }
            try work()
            return true
        }
    }

    // Only apply and finalization request a foreground task. Queue their lock before the model queues its work.
    public func task(_ job: ManageTask, background: Bool, queue: DispatchQueue,
                     failed: @escaping (Error) -> Void) -> ManageTask {
        if background { return job }
        let task = LockedTask(job)
        queue.async {
            do { task.lock = try self.acquire() }
            catch {
                // The model's write is already queued. It must never run with an unknown list of mounted layers.
                queue.suspend()
                DispatchQueue.main.async {
                    task.finish(success: false)
                    failed(error)
                }
            }
        }
        return task
    }

    func lockForRelocation() throws -> SessionLock {
        let lock = try SessionLock(place.appendingPathComponent("library.lock"), wait: true)!
        let save = data.appendingPathComponent("Documents/save.lock")
        if FileManager.default.fileExists(atPath: save.path) { playing = try SessionLock(save) == nil }
        return lock
    }

    func setLocation(_ target: URL) throws {
        let file = place.appendingPathComponent("location")
        if target.path == place.appendingPathComponent("Data").path {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        } else {
            try target.path.write(to: file, atomically: true, encoding: .utf8)
        }
        data = target
    }

    private func acquire() throws -> SessionLock {
        let lock = try SessionLock(place.appendingPathComponent("library.lock"), wait: true)!
        playing = try SessionLock(data.appendingPathComponent("Documents/save.lock")) == nil
        mounted = playing ? try readJSON(Running.self, place.appendingPathComponent("running.json")).mounted : []
        let saved = try Profiles(home: DeviceHome(data))
        profiles = saved
        for current in saved.histories {
            let parts = [current] + ["scenes", "costumes", "resources"].compactMap(current.get)
            mounted += try parts.compactMap { try $0.get("layer")?.text }
        }
        return lock
    }

    private struct Running: Decodable {
        let package: String, data: String, mounted: [String]
    }

    private struct Event: Decodable {
        let ev: String, outcome: String?
    }

    // A launch notification must not take the library lock: the game only tries it once.
    public func gameChanged(_ running: Bool) { playing = running }

    public func interrupted() throws -> Bool {
        let file = place.appendingPathComponent("events.ndjson")
        guard canRemoveDLC, FileManager.default.fileExists(atPath: file.path) else { return false }
        let lines = try Data(contentsOf: file).split(separator: 10)
        do {
            let events = try lines.map { try JSONDecoder().decode(Event.self, from: $0) }
            return events.last { $0.ev == "end" }?.outcome != "quit"
        } catch { throw ModKitError(file.path + "\n" + error.localizedDescription) }
    }
}

private final class LockedTask: ManageTask {
    let job: ManageTask
    var lock: SessionLock?
    var flag: Progress { job.flag }

    init(_ job: ManageTask) { self.job = job }

    func update(_ subtitle: String, _ amount: (done: Int, total: Int)?) { job.update(subtitle, amount) }

    func finish(success: Bool) {
        lock = nil
        job.finish(success: success)
    }
}
