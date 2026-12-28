import UIKit
import PJDModKit
import PJDManage

let pjdPendingChanged = Notification.Name("PJDDevModsPendingChanged")
let pjdIntake = Intake(host: PJDHost())

func pjdPending() -> [DevicePending] { pjdIntake.pending }

@_cdecl("pjd_devmods_start")
public func pjdDevModsStart() {
    pjdIntake.onChange = { NotificationCenter.default.post(name: pjdPendingChanged, object: nil) }
    pjdIntake.onUnsettled = {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if UIApplication.shared.applicationState == .active { pjdDevModsActive() }
        }
    }
    try! pjdIntake.start()
}

@_cdecl("pjd_devmods_open")
public func pjdDevModsOpen(_ contexts: NSSet) {
    for context in contexts as! Set<UIOpenURLContext> { pjdIntake.share(context.url) }
}

func pjdTake(_ urls: [URL], game: PJDGameManager, done: @escaping (Bool, [String]) -> Void) {
    pjdIntake.take(urls, game: game, done: done)
}

@_cdecl("pjd_devmods_active")
public func pjdDevModsActive() {
    pjdIntake.scan()
}
