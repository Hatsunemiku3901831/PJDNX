import PJDManage
import PJDModKit
import SwiftUI
import UIKit

private var focusGame: (@convention(c) (Int32) -> Void)!
private var quitGame: (@convention(c) () -> Void)!
private var presented: UIViewController?
var controller: UIHostingController<PJDPage>? { presented as? UIHostingController<PJDPage> }
private var awaitingScene = false

@_cdecl("pjd_devmods_hooks")
public func pjdDevModsHooks(_ focus: @escaping @convention(c) (Int32) -> Void,
                            _ quit: @escaping @convention(c) () -> Void) {
    focusGame = focus
    quitGame = quit
}

@_cdecl("pjd_devmods_launch")
public func pjdDevModsLaunch() {
    let center = NotificationCenter.default
    center.addObserver(forName: pjdPendingChanged, object: nil, queue: .main) { _ in
        pendingChanged()
    }
    center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { _ in
        if awaitingScene { pjdShowMods() }
    }
    PJDLongTask.register()
}

@_cdecl("pjd_devmods_showing")
public func pjdDevModsShowing() -> Bool { presented != nil }

private func pendingChanged() {
    let items = pjdPending()
    if let page = controller?.rootView {
        page.mods?.pending = items
        page.game.received = items.count
    } else if pjdBoot.state == .ready && !items.isEmpty {
        pjdShowMods()
    }
}

func pjdShowMods() {
    showPage(mods: true) {
        let mods = pjdBoot.state == .ready ? ModModel(intake: pjdIntake) : nil
        let game = PJDGameManager()
        game.onBase = { mods?.reload() }
        return UIHostingController(rootView: PJDPage(mods: mods, game: game))
    }
}

func pjdShowKeys() {
    showPage(mods: false) { UIHostingController(rootView: PJDKeysView(close: closePage)) }
}

private func showPage(mods: Bool, make: () -> UIViewController) {
    guard presented == nil else { return }
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    guard let scene = scenes.first(where: { $0.session.role == .windowApplication && $0.activationState == .foregroundActive }) else {
        // A cold share can finish before the scene has delivered the game's focus events.
        awaitingScene = mods
        return
    }
    let root = scene.keyWindow!.rootViewController!
    let view = make()
    view.modalPresentationStyle = .fullScreen
    root.present(view, animated: false)
    guard root.presentedViewController === view else {
        awaitingScene = mods
        return
    }
    awaitingScene = false
    presented = view
    dm_rotation_set(nil)
    focusGame(0)
    focusGame(1)
    if mods { pjdLogMemory("modui open") }
}

func pjdQuit() {
    controller!.rootView.game.releaseSources()
    quitGame()
    exit(0)
}

typealias PJDModManager = ModModel

extension PJDHost {
    private static let mods = DispatchQueue(label: "pjd.devmods.library")
    private static let receive = DispatchQueue(label: "pjd.devmods.receive")
    var modQueue: DispatchQueue { Self.mods }
    var receiveQueue: DispatchQueue { Self.receive }
}

private func closePage() {
    presented!.dismiss(animated: false) {
        let mods = controller
        mods?.rootView.game.releaseSources()
        presented = nil
        dm_rotation_set(nil)
        if mods != nil { pjdLogMemory("modui close") }
        focusGame(2)
        focusGame(3)
        if mods == nil { pendingChanged() }
    }
}

extension ModModel {
    func close() { closePage() }

    func pick(folder: Bool, game: PJDGameManager) {
        PJDPicker.show(folder: folder, from: controller!) { urls in self.take(urls, game: game) }
    }
}
