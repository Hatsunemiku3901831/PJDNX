import Foundation
import PJDModKit

let pjdGameHz = "PJDGameHz"
let pjdStageHz = "PJDStageHz"
let pjdHome = DeviceHome(URL(fileURLWithPath: NSHomeDirectory()))
// Decided once, before UIApplicationMain. What changes in the data directory later counts at the next start.
private(set) var pjdBoot: DeviceBoot!

@_cdecl("pjd_device_boot")
public func pjdDeviceBoot() -> Bool {
    let start = ProcessInfo.processInfo.systemUptime
    pjdBoot = DeviceBoot(pjdHome)
    for (key, value) in pjdBoot.environment {
        setenv(key, value, 1)
    }
    let rate = { UserDefaults.standard.object(forKey: $0) as? Int ?? 120 }
    let game = rate(pjdGameHz), stage = min(game, rate(pjdStageHz))
    if game == 60 {
        setenv("DM_PRESENT_LINK", "1", 1)
        setenv("DM_PRESENT_HZ", "60", 1)
    }
    if stage == 60 { setenv("PJD_STAGE_HZ", "60", 1) }
    let layers = pjdBoot.mounted.joined(separator: " ")
    let seconds = String(format: "%.2f", ProcessInfo.processInfo.systemUptime - start)
    fputs("PJDIOS: device layers \(layers), boot \(pjdBoot.state.rawValue) in \(seconds) s\n", stderr)
    if let message = pjdBoot.message {
        fputs("[RED] devmods: \(message)\n", stderr)
    }
    return pjdBoot.state == .ready
}

// Opens the game page over the empty window. May be called before the scene is active, and more than once.
@_cdecl("pjd_devmods_game")
public func pjdDevModsGame() {
    pjdShowMods()
}
