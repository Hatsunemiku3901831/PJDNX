import Foundation
import PJDModKit

let gameCommands: [String: Operation] = [
    "game-base": { request in
        let home = DeviceHome(try request.url("home"))
        let stale = !DeviceBase.isCurrent(home, installed: GameContent(home).installed)
        if stale { try DeviceBase.build(home) }
        return ["built": .bool(stale)]
    },
]
