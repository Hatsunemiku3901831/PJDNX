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

    public static func fits(need: Int, available: Int) -> Bool { need + reserve <= available }

    public static func space(write: Int, need: Int, available: Int) -> String {
        if fits(need: need, available: available) {
            let tail = fits(need: write, available: available) ? "" : "边导边删，放得下。"
            return "要写 \(size(write))，这台设备还能放 \(size(available))。\(tail)"
        }
        return "放不下。要写 \(size(write))，还要给游戏留 2.15 GB，这台设备只剩 \(size(available))，"
            + "还差 \(size(need + reserve - available))。可以少选几份 DLC，或者先腾出地方。"
    }

    static let damaged = "文件坏了，或者没拷完。\n请重新拷一份。\n别的照常。"
    static let noPackage = "不是 NSP 或 XCI，也可能没拷完。\n请换一份，或者重新拷一份。\n别的照常。"
    static let altered = "这个文件被改过，用不了。\n请换一份没改过的。\n别的照常。"
    static let packed = "这是压缩过的包（NSZ、XCZ）。\n请先在电脑上用 nsz 还原成 NSP 或 XCI。\n别的照常。"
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
