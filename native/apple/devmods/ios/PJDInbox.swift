import UIKit
import PJDModKit

var pjdInbox = DeviceInbox(pjdHome)
let pjdPendingChanged = Notification.Name("PJDDevModsPendingChanged")
private let receiveQueue = DispatchQueue(label: "pjd.devmods.receive")
private var stable = [DevicePending]()
private var notified = [DevicePending]()

func pjdPending() -> [DevicePending] {
    try! pjdInbox.list() + stable
}

private func notifyPending(received: Bool) {
    let items = pjdPending()
    if received || notified != items {
        notified = items
        NotificationCenter.default.post(name: pjdPendingChanged, object: nil)
    }
}

@_cdecl("pjd_devmods_start")
public func pjdDevModsStart() {
    try! pjdInbox.start()
    try! DeviceLibrary.removeUnusedLayers(mods: pjdInbox.mods, mounted: pjdBoot.mounted)
}

@_cdecl("pjd_devmods_open")
public func pjdDevModsOpen(_ contexts: NSSet) {
    for context in contexts as! Set<UIOpenURLContext> {
        let url = context.url
        receiveQueue.async { [inbox = pjdInbox] in
            do {
                try inbox.receive(url)
            } catch {
                fputs("[RED] devmods: receive failed: \(url.lastPathComponent): \(error.localizedDescription)\n", stderr)
            }
            DispatchQueue.main.async { notifyPending(received: true) }
        }
    }
}

func pjdTake(_ urls: [URL], game: PJDGameManager, done: @escaping (Bool, [String]) -> Void) {
    let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
    receiveQueue.async { [inbox = pjdInbox] in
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
                try inbox.receive(url)
            } catch {
                failed(url.lastPathComponent, error)
            }
        }
        DispatchQueue.main.async { [failures] in
            let showGame = !intake.game.isEmpty || !intake.keys.isEmpty
            if showGame {
                game.take(intake, scoped: scoped)
            } else {
                for url in scoped { url.stopAccessingSecurityScopedResource() }
            }
            if !intake.mods.isEmpty { notifyPending(received: true) }
            done(showGame, failures)
        }
    }
}

@_cdecl("pjd_devmods_active")
public func pjdDevModsActive() {
    let scan = (try? pjdInbox.scan(at: Date())) ?? (items: [], unsettled: true)
    stable = scan.items
    notifyPending(received: false)
    if scan.unsettled {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if UIApplication.shared.applicationState == .active { pjdDevModsActive() }
        }
    }
}
