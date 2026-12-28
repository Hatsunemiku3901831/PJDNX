import Foundation
import PJDModKit

enum ManagerText {
    static let suffix = " 管理器"
    static let profiles = "配置"
    static let create = "新建…"
    static let copy = "复制…"
    static let rename = "改名…"
    static let cannotChange = "不能改配置"
    static let createTitle = "新建配置"
    static let renameAction = "改配置名"
    static func copyTitle(_ name: String) -> String { "复制“\(name)”" }
    static func renameTitle(_ name: String) -> String { "给“\(name)”改名" }
    static func copyName(_ name: String) -> String { "\(name) 副本" }
    static func duplicate(_ name: String) -> String { "已经有“\(name)”了。" }
    static func deleteProfile(_ name: String) -> String { "删除“\(name)”" }
    static func switchAction(_ name: String) -> String { "换到“\(name)”" }
    static func createAction(_ name: String) -> String { "新建配置“\(name)”" }
    static func copyAction(_ name: String) -> String { "复制配置“\(name)”" }
    static func deleteAction(_ name: String) -> String { "删除配置“\(name)”" }
    static let search = "名字、作者、歌名"
    static let switchGame = "切到游戏"
    static let applyPlay = "应用并开始"
    static let interrupted = "上次游戏意外退出了。"
    static let log = "查看日志"
    static let play = "开始游戏"
    static let gameReady = "好了，可以开始游戏。"
    static let gameNext = "好了，下次开游戏就有。"
    static let deleted = "删好了。"
    static let quitFirst = "先退出游戏"
    static let pickHint = "认 XCI、NSP、NCA 和解开的文件夹，密钥文件 prod.keys 也从这里选，也可以直接拖进窗口。"
        + "游戏要是装在 zip、7z、rar 里，先解开。一次可以选很多个，外接盘上的直接读，不会先拷一份。放在 iCloud 里的要先下载。"
    static let needKeysHint = "这些文件是加密的，要用从你自己的主机导出的 prod.keys 才能读。"
        + "用“选择文件”选它，或者拖进窗口。它只留在这台 Mac 上，不进时间机器，随时能删。"
    static let consumeHint = "删掉就没有了，中途停下也要重新拷。先确认别处还有一份。"
    static let songSeparator = "、"
    static let needGame = "先导入游戏内容。"
    static let unfinished = "还没做完，退出就停在这里。"
    static let resume = "继续做"
    static let quit = "退出"
    static let retry = "再试一次"
    static let general = "通用"
    static let fullscreen = "全屏启动"
    static let screenshots = "截图放在"
    static let choose = "选择…"
    static let metalfx = "MetalFX 放大"
    static let display120 = "全屏时把屏幕切到 120 Hz"
    static let switchNote = "切换时屏幕会黑一下。"

    static func missing(_ path: String) -> String { "游戏数据在“\(path)”，现在读不到。" }

    static func summary(_ page: DeviceManagement?) -> String {
        let packs = page?.packs ?? []
        let counts = "\(packs.count) 个，停用 \(packs.filter { !$0.enabled }.count) 个"
        return page?.canApply == true ? counts + "，还没应用" : counts
    }
}

extension ManagerText {
    static let all = "全部"
    static let category = "类别"
    static let status = "状态"
    static let enabled = "启用"
    static let disabled = "停用"
    static let problems = "有问题"
    static let name = "名字"
    static let author = "作者"
    static let version = "版本"
    static let imported = "导入时间"
    static let content = "内容"
    static let situation = "情况"
    static let note = "备注"
    static let leave = "可以去做别的事，别退出管理器。"
    static let applied = "应用好了，下次开游戏生效。"
    static let empty = "还没有导入 MOD。\n把歌曲包、衣装包或者资源包拖进来，或者点“导入”。"
        + "zip、7z、rar 和文件夹都可以，PC 上整个 mods 文件夹也行。"

    static func kind(_ kind: PackKind) -> String {
        switch kind {
        case .songs: DeviceText.songs
        case .costumes: DeviceText.costumes
        case .resources: DeviceText.resources
        }
    }

    static let noResults = "没有符合的 MOD。"
    static let pickMod = "选中一个 MOD，这里写详情。"
    static let applyFailure = "应用失败"

    static func noChange(_ error: String) -> String { error + "\n没有任何改动。" }
    static func selected(_ count: Int) -> String { "选中 \(count) 个" }
    static func confirm(_ packs: [DevicePack]?) -> String {
        guard let packs else { return "" }
        return packs.count == 1 ? packs[0].confirm : "删除 \(packs.count) 个 MOD？"
    }

    static func consequences(_ songs: [String]) -> String {
        let titles = songs.prefix(10).joined(separator: "、")
        let more = songs.count > 10 ? "…等 \(songs.count) 首" : ""
        return "这些歌会没有：\(titles)\(more)。\n" + DeviceText.keepScores
    }
}

extension ManagerText {
    static let update = "检查更新…"
    static let files = "导入文件…"
    static let folder = "导入文件夹…"
    static let find = "查找"
    static let inspector = "显示检查器"
    static let up = "上移"
    static let down = "下移"
    static let remove = "删除…"
    static let inspect = "在检查器里看"
    static let game = "游戏"
    static let direct = "直接开始"
    static let exitGame = "退出游戏"
    static let reveal = "在访达中显示数据"
    static let manual = "说明书"
    static let releases = "https://github.com/Hatsunemiku3901831/PJDNX/releases/latest"
    static let cannotReorder = "不能调整次序"
    static let reorder = "调整次序"
    static func editNote(_ name: String) -> String { "修改“\(name)”的备注" }
    static func toggle(_ packs: [DevicePack], enabled: Bool) -> String {
        let verb = enabled ? Self.enabled : disabled
        return verb + (packs.count == 1 ? "“\(packs[0].title)”" : " \(packs.count) 个 MOD")
    }
    static let waiting = "等这一件做完再看。"
}

extension ManagerText {
    static let keys = "键位"
    static let noKeys = "没有键"
    static let addKey = "加一个键"
    static let recording = "按一个键…"
    static let commandNote = "点别处取消。带 ⌘ 的留给菜单。"
    static let keyNote = "下次开游戏生效。"
    static let move = "换过来"
    static let resetKeys = "恢复默认"
    static let keyAction = "改键位"
    static let resetKeyAction = "恢复默认键位"
    static func addKeyTo(_ name: String) -> String { "给“\(name)”加一个键" }
    static func dropKey(_ name: String) -> String { "去掉“\(name)”" }
    static func moveKey(_ key: String, _ from: String, _ to: String) -> String {
        "“\(key)”现在是“\(from)”，换给“\(to)”吗？"
    }
}

extension ManagerText {
    static let data = "数据"
    static let moveData = "换个位置…"
    static let defaultData = "放回默认的位置"
    static let useData = "用一份现成的…"
    static let showData = "在访达中显示"
    static let fresh = "从空的重新开始…"
    static let useThere = "用那里的"
    static let replace = "用现在这份换掉它"
    static let removeOld = "删掉"
    static let keepOld = "留着"
    static let moveAside = "挪开它，从空的开始"

    static func left(_ path: String) -> String { "旧的那份还在“\(path)”，不要了就自己删。" }
    static func removeOld(_ path: String, _ bytes: Int) -> String {
        "旧的那份还在“\(path)”，占 \(GameText.size(bytes))，要删掉吗？"
    }
    static func startOver(_ path: String) -> String {
        "原来的数据在“\(path)”，读不到。成绩和 MOD 都不会带过来。"
    }

    static let pendingData = "请先导入或放弃收件箱里的包。"
    static let moving = "正在挪数据…"
    static let startEmpty = "从空的开始"

    static func lastPlayed(_ date: Date?) -> String {
        guard let date else { return "还没玩过" }
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        return "最后玩在 \(parts.month!) 月 \(parts.day!) 日"
    }

    static func existing(_ there: Date?, _ here: Date?, _ missing: Bool) -> String {
        let current = missing ? "读不到" : lastPlayed(here)
        return "那里已经有一份，\(lastPlayed(there))。现在这份\(current)。"
    }

    static func useOld(_ date: Date?) -> String {
        "用那里的旧的一份（\(lastPlayed(date))）"
    }

    static func aside(_ path: String) -> String { "旧的那份挪到了“\(path)”。" }
}
