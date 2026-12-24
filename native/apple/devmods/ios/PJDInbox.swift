import UIKit
import PJDModKit

var pjdInbox = DeviceInbox(mods: URL.applicationSupportDirectory.appendingPathComponent("Mods"),
                           documents: .documentsDirectory)
let pjdMounted: [String] = ["PJD_DEVICE_LAYER", "PJD_DEVICE_SCENES", "PJD_DEVICE_COSTUMES",
                            "PJD_DEVICE_RESOURCES"].compactMap { key in
    ProcessInfo.processInfo.environment[key].map { URL(fileURLWithPath: $0).lastPathComponent }
}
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
    try! DeviceLibrary.removeUnusedLayers(mods: pjdInbox.mods, mounted: pjdMounted)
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

@_cdecl("pjd_devmods_active")
public func pjdDevModsActive() {
    let scan = try! pjdInbox.scan(at: Date())
    stable = scan.items
    notifyPending(received: false)
    if scan.unsettled {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if UIApplication.shared.applicationState == .active { pjdDevModsActive() }
        }
    }
}
