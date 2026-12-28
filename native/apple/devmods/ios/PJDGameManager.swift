import Foundation
import PJDManage
import PJDModKit

typealias PJDGameManager = GameModel

extension GameModel {
    convenience init() {
        self.init(host: PJDHost(), importer: GameImport(pjdHome), received: pjdPending().count)
    }
}

struct PJDHost: ManageHost {
    let home = pjdHome
    let gameQueue = DispatchQueue(label: "pjd.devmods.game")
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
    let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as! String
    var mounted: [String] { pjdBoot.mounted }
    var profiles: Profiles? { nil }
    let canRemoveDLC = true

    func changeData(_ work: () throws -> Void) throws -> Bool {
        try work()
        return true
    }

    func pick(folder: Bool, game: GameModel) {
        PJDPicker.show(folder: folder, from: controller!) { urls in
            game.receiving = true
            pjdTake(urls, game: game) { _, failures in
                game.receiving = false
                if !failures.isEmpty { game.refused = failures.joined(separator: "\n") }
            }
        }
    }

    func task(title: String, background: Bool) -> ManageTask {
        PJDLongTask(title: title, background: background)
    }

    func logMemory(_ event: String) { pjdLogMemory(event) }
    func quit() { pjdQuit() }
}

extension PJDLongTask: ManageTask {}
