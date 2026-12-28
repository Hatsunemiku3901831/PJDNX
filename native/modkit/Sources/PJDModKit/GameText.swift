import Foundation

/// Why something is no use: what happened, what to do, what was left alone.
public struct GameNote: Equatable {
    public let what: String, fix: String, kept: String

    /// The kernel's own failures carry the three as lines of one message. Anything else is the system's one sentence.
    public init(_ error: Error) {
        let lines = importReason(error).components(separatedBy: "\n")
        (what, fix, kept) = (lines[0], lines.count == 3 ? lines[1] : "", lines.count == 3 ? lines[2] : "")
    }

    init(_ message: String) { self.init(ModKitError(message)) }
}

/// The game page's sentences. Sizes are decimal, as in the system's storage settings.
public enum GameText {
    public static let reserve = 2_147_483_648        // free space the running game needs for its own files

    public static func size(_ bytes: Int) -> String {
        if bytes >= 1_000_000_000 { return String(format: "%.2f GB", Double(bytes) / 1e9) }
        return bytes >= 1_000_000 ? String(format: "%.0f MB", Double(bytes) / 1e6) : "不到 1 MB"
    }

    public static let title = "游戏内容"
    public static let done = DeviceText.done
    public static let preparing = "正在准备…"
    public static let preparingHint = "几秒就好，装过歌曲包的要久一点。"
    public static let deleted = "删好了，请退出游戏"
    public static let deletedHint = "退出以后才真的腾出地方，再打开就是新的内容。"
    public static let ready = "好了，退出再打开就能玩"
    public static let quit = "退出游戏"
    public static let prepareFailed = "没能准备好"
    public static let retry = "再试一次"
    public static let hasDamage = "有文件坏了"
    public static let damageHint = "标着“坏了”的要重新导入，别的不用动。坏的是 DLC，也可以先删掉它。"
    public static let empty = "还没有游戏内容"

    public static func emptyHint(version: String, package: String) -> String {
        "这个应用不带游戏。把你自己的《初音ミク Project DIVA MEGA39's》选进来："
            + "要有本体和 \(version)（\(package)）更新，DLC 有几份选几份，以后随时能补。"
    }

    public static func content(version: String, base: Bool, dlc: Int) -> String {
        let game = base ? Self.base(version: version) : "没有本体"
        return game + (dlc == 0 ? "，没有 DLC" : "，DLC \(dlc) 份")
    }

    public static func missing(_ count: Int) -> String {
        count == 0 ? "" : missingDLC(count) + "，不影响玩。"
    }

    public static func completed(_ content: String, missing count: Int) -> String {
        "\(content)。\(missing(count))"
    }

    public static func used(_ bytes: Int) -> String { "占 \(size(bytes))。" }

    public static let failed = "没导成的"
    public static let importSection = "导入"
    public static let pickFiles = "选择文件"
    public static let pickFolder = "选择文件夹"
    public static let rescan = "重新查看"
    public static let pickHint = "认 XCI、NSP、NCA 和解开的文件夹，密钥文件 prod.keys 也从这里选。"
        + "游戏要是装在 zip、7z、rar 里，先在电脑上解开。一次可以选很多个，"
        + "外接盘上的直接读，不会先拷一份。放在 iCloud 里的要先下载。选了点“打开”没有反应，就把文件放进“导入”文件夹。"

    public static func inboxHint(_ app: String) -> String {
        "也可以在“文件”App 里把文件放进“\(app)”下面的“导入”文件夹，放好以后点“重新查看”。"
            + "用数据线从电脑拷的，会落在“\(app)”文件夹的最外层，拷完用“选择文件”去选它。电脑上可能看不到进度，15 GB 大约要 9 分钟。"
    }

    public static func received(_ count: Int) -> String { "收到 \(count) 个歌曲包或衣装包。" }
    public static var openMods: String { openMods() }
    public static var openModsLater: String { openModsLater() }
    public static func openMods(_ words: DeviceWords = .current) -> String { "到“\(words.mods)”里导入。" }
    public static func openModsLater(_ words: DeviceWords = .current) -> String {
        "游戏内容装好以后，在“\(words.mods)”里导入。里面要是游戏，\(words.unpack)解开再选。"
    }
    public static let found = "找到的内容"
    public static let scanning = "正在看这些文件…"

    public static func base(version: String) -> String { "本体 \(version)" }
    public static func source(bytes: Int, file: String) -> String { "\(size(bytes)) · \(file)" }
    public static func dlc(id: String, songs: Int, bytes: Int) -> String {
        "DLC \(id) · \(songs) 首 · \(size(bytes))"
    }

    public static func unlocks(_ count: Int) -> String { "没有歌的 DLC \(count) 份" }
    public static let unlocksHint = "只有解锁标记，几乎不占地方，找到就一起导。"
    public static let unusable = "用不上的文件"
    public static let needKeys = "还要密钥文件"
    public static let needKeysHint = "这些文件是加密的，要用从你自己的主机导出的 prod.keys 才能读。"
        + "用上面的“选择文件”选它，或者放进“导入”文件夹。它只留在这台设备上，不进备份，随时能删。"
    public static let oldKeys = "密钥文件太旧"
    public static func missingKeys(_ keys: [String]) -> String {
        "少了 \(keys.joined(separator: "、"))。从主机重新导出一份，再选进来。"
    }
    public static let wrongKeys = "密钥文件不对"
    public static let wrongKeysHint = "它打不开这些文件。从主机重新导出一份 prod.keys，再选进来。"
    public static let consume = "一边导一边删掉原文件"
    public static let consumeHint = "删掉就没有了，中途停下也要重新拷。先确认电脑上还有一份。"
    public static let start = "开始导入"
    public static let discardSelection = "不要这些"

    public static func fits(need: Int, available: Int) -> Bool { need + reserve <= available }

    public static func space(write: Int, need: Int, available: Int, words: DeviceWords = .current) -> String {
        if fits(need: need, available: available) {
            let tail = fits(need: write, available: available) ? "" : "边导边删，放得下。"
            return "要写 \(size(write))，\(words.storage)还能放 \(size(available))。\(tail)"
        }
        return "放不下。要写 \(size(write))，还要给游戏留 2.15 GB，\(words.storage)只剩 \(size(available))，"
            + "还差 \(size(need + reserve - available))。可以少选几份 DLC，或者先腾出地方。"
    }

    public static let installed = "已装好"
    public static let bad = "坏了"
    public static func missingDLC(_ count: Int) -> String { "还缺 \(count) 份 DLC" }
    public static let verify = "检查全部文件"
    public static func verifyHint(_ bytes: Int) -> String { "读一遍全部 \(size(bytes))，看有没有坏的，要几分钟。" }
    public static func verified(_ count: Int) -> String { "\(count) 份都是好的。" }

    public static let storage = "占用空间"
    public static let mods = "歌曲包和衣装"
    public static let originals = "“导入”文件夹里的原文件"
    public static let keys = "密钥文件"
    public static var available: String { available() }
    public static func available(_ words: DeviceWords = .current) -> String { "\(words.storage)还能放" }
    public static let delete = DeviceText.delete
    public static let erase = "删掉"
    public static let cancel = DeviceText.cancel
    public static func deleteDLC(_ name: String) -> String { "删除“\(name)”？" }
    public static func deleteDLCHint(songs: Int, bytes: Int) -> String {
        "里面的 \(songs) 首歌会从选曲里消失，以后可以再导回来。能腾出 \(size(bytes))。"
    }

    public static let deleteOriginals = "删掉“导入”文件夹里的原文件？"
    public static func deleteOriginalsHint(_ bytes: Int) -> String {
        "认出来的游戏包都删，没导过的也算；歌曲包、密钥和别的文件留着。已经导好的内容不受影响，能腾出 \(size(bytes))。"
    }
    public static let deleteKeys = "删除密钥文件？"
    public static let deleteKeysHint = "以后补 DLC 要再选一次。“导入”文件夹里的也一起删。"
    public static let licenses = "第三方许可"

    public static let importing = DeviceText.importing
    public static let checking = "正在检查"
    public static let preparingTitle = "正在准备"
    public static let write = "写"
    public static let read = "读"
    public static func item(_ name: String, index: Int, count: Int) -> String {
        "\(name)（第 \(index) 份，共 \(count) 份）"
    }

    public static func progress(verb: String, done: Int, total: Int, seconds: Double) -> String {
        let line = "已\(verb) \(size(done))，共 \(size(total))"
        if seconds < 5 { return line }
        let speed = Double(done) / seconds, left = Double(total - done) / speed
        let estimate = left < 60 ? "不到 1 分钟" : "大约还要 \(Int(ceil(left / 60))) 分钟"
        return "\(line) · 每秒 \(size(Int(speed))) · \(estimate)"
    }

    public static let finishing = "正在收尾…"
    public static let updating = "正在更新装好的歌曲包…"
    public static func updateFailed(_ reason: String, words: DeviceWords = .current) -> String {
        "游戏内容导好了，装着的歌曲包没能一起更新：\(reason)。到“\(words.mods)”里点一次“应用更改”。"
    }
    public static let external = "外接盘别拔。"
    public static let stopped = "停下了。导好的都在，再点“开始导入”接着导。"

    static let damaged = "文件坏了，或者没拷完。\n请重新拷一份。\n别的照常。"
    // The readers stop at impossible numbers with one line in English. Half-copied files give such numbers.
    static func reading(_ error: Error) -> String {
        let reason = importReason(error)
        return error is ModKitError && !reason.contains("\n") ? damaged : reason
    }
    static let noPackage = "不是 NSP 或 XCI，也可能没拷完。\n请换一份，或者重新拷一份。\n别的照常。"
    static let altered = "这个文件被改过，用不了。\n请换一份没改过的。\n别的照常。"
    static func packed(_ words: DeviceWords = .current) -> String {
        "这是压缩过的包（NSZ、XCZ）。\n请\(words.unpack)用 nsz 还原成 NSP 或 XCI。\n别的照常。"
    }
    static let noTicket = "没有票据（.tik），解不开。\n请换一份带票据的。\n别的照常。"
    static let boundTicket = "票据绑定了原来的主机，解不开。\n请重新转储，在 nxdumptool 里打开“remove console specific data”。\n别的照常。"
    static let noUpdate = "只有本体，没有更新。\n请把更新一起选上。\n没有写入任何内容。"
    static let noBase = "只有更新，没有本体。\n请把本体一起选上。\n没有写入任何内容。"
    static let gone = "读不到这个文件，外接盘拔了或者文件被移走了。\n插回去，或者重新选一次。\n别的照常。"
    static let folder = "像是解开的游戏文件，但大小对不上：少了、多了文件，或者没有合并更新。\n请重新导出这个文件夹。\n别的照常。"
    static let nothing = "里面没有认得的游戏文件。\n请选 XCI、NSP、NCA，或者解开的文件夹。\n别的照常。"
    static let mismatch = "内容和登记的不一样：包坏了，或者被改过。\n请换一份，再导这一份。\n这一份没有装，别的照常。"
    static let broken = "坏了，或者不是这一版的"
    static let stray = "不是这个应用要的 DLC"
    static let repair = "。\n请重新导入这一份，或者删掉它。\n别的不受影响。"
    static let discard = "。\n请删掉它。\n别的不受影响。"

    static func cut(_ whole: Int, _ now: Int) -> String {
        "没拷完：应有 \(size(whole))，现在只有 \(size(now))。\n请重新拷一份。\n别的照常。"
    }

    static func lost(_ id: String) -> String {
        "包里缺 \(id.prefix(8))….nca。\n请换一份完整的；散开的 NCA 要全部选上，包括 .cnmt.nca 和 .tik。\n别的照常。"
    }

    static func noKey(_ name: String) -> String { "少了密钥 \(name)。\n\(newKeys)\n别的照常。" }
    static func wrongKey(_ name: String) -> String { "密钥 \(name) 打不开这个文件。\n\(newKeys)\n别的照常。" }
    private static let newKeys = "请从主机重新导出一份 prod.keys，再选进来。"

    static func noHeaderKey(_ file: String) -> String {
        "“\(file)”里没有 header_key，用不了。\n请选完整的 prod.keys。\n原来存的没有动。"
    }

    static func otherVersion(_ what: String, _ found: String, _ wanted: String) -> String {
        "这份\(what)是 \(found) 的，这个应用要 \(wanted)。\n请换 \(wanted) 的那一份。\n别的照常。"
    }

    static func otherTitles(_ ids: [String]) -> String {
        "里面的 \(ids.joined(separator: "、")) 不是这个应用要的。\n已经跳过，不用处理。\n别的照常。"
    }

    static func interrupted(_ file: String) -> String {
        "“\(file)”读到一半断了。\n外接盘断开了就插回去，再点一次导入，从没做完的那一份接着来。\n已经导好的都留着。"
    }
}
