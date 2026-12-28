import PJDModKit

enum ManagerText {
    static let suffix = " 管理器"
    static let title = "默认"
    static let search = "名字、作者、歌名"
    static let switchGame = "切到游戏"
    static let applyPlay = "应用并开始"
    static let interrupted = "上次游戏意外退出了。"
    static let log = "查看日志"
    static let play = "开始游戏"
    static let needGame = "先导入游戏内容。"
    static let unfinished = "还没做完，退出就停在这里。"
    static let resume = "继续做"
    static let quit = "退出"
    static let retry = "再试一次"
    static let general = "通用"
    static let fullscreen = "全屏启动"
    static let screenshots = "截图放在"
    static let choose = "选择…"
    static let display120 = "全屏时把屏幕切到 120 Hz"
    static let switchNote = "切换时屏幕会黑一下。"

    static func missing(_ path: String) -> String { "游戏数据在“\(path)”，现在读不到。" }

    static func summary(_ page: DeviceManagement?) -> String {
        let packs = page?.packs ?? []
        let counts = "\(packs.count) 个，停用 \(packs.filter { !$0.enabled }.count) 个"
        return page?.canApply == true ? counts + "，还没应用" : counts
    }
}
