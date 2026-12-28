import Foundation
import PJDModKit

public final class Intake {
    let host: ManageHost
    private(set) var inbox: DeviceInbox
    private var stable = [DevicePending]()
    private var notified = [DevicePending]()
    // Counts drops: when one is done, the next may still wait on the receive queue.
    public private(set) var waiting = 0
    public var onChange: (() -> Void)?
    public var onUnsettled: (() -> Void)?

    public init(host: ManageHost) {
        self.host = host
        inbox = DeviceInbox(host.home)
    }

    public func start() throws {
        try inbox.start()
        try DeviceLibrary.removeUnusedLayers(mods: inbox.mods, mounted: host.mounted)
    }

    public var pending: [DevicePending] { try! inbox.list() + stable }

    private func notifyPending(received: Bool) {
        let items = pending
        if received || notified != items {
            notified = items
            onChange?()
        }
    }

    public func scan() {
        let scan = (try? inbox.scan(at: Date())) ?? (items: [], unsettled: true)
        stable = scan.items
        notifyPending(received: false)
        if scan.unsettled { onUnsettled?() }
    }

    public func share(_ url: URL) {
        host.receiveQueue.async { [self, inbox] in
            do {
                try inbox.receive(url)
            } catch {
                let reason = error.localizedDescription
                fputs("[RED] devmods: receive failed: \(url.lastPathComponent): \(reason)\n", stderr)
            }
            DispatchQueue.main.async { self.notifyPending(received: true) }
        }
    }

    public func take(_ urls: [URL], game: GameModel, done: @escaping (Bool, [String]) -> Void) {
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        waiting += 1
        host.receiveQueue.async { [self, inbox] in
            var failures = [String]()
            func failed(_ name: String, _ error: Error) {
                let reason = DeviceText.reason(error)
                fputs("[RED] devmods: receive failed: \(name): \(reason)\n", stderr)
                failures.append("\(name)：\(reason)")
            }

            let intake: DeviceIntake
            do {
                intake = try DeviceIntake(urls)
            } catch {
                let path = (error as NSError).userInfo[NSFilePathErrorKey] as? NSString
                failed(path?.lastPathComponent ?? urls.map(\.lastPathComponent).joined(separator: "、"), error)
                intake = try! DeviceIntake([])
            }
            for url in intake.mods {
                do {
                    try inbox.receive(url, intake: intake)
                } catch {
                    failed(url.lastPathComponent, error)
                }
            }
            DispatchQueue.main.async { [failures] in
                self.waiting -= 1
                let showGame = !intake.game.isEmpty || !intake.keys.isEmpty
                if showGame {
                    game.take(intake, scoped: scoped)
                } else {
                    for url in scoped { url.stopAccessingSecurityScopedResource() }
                }
                if !intake.mods.isEmpty { self.notifyPending(received: true) }
                done(showGame, failures)
            }
        }
    }
}
