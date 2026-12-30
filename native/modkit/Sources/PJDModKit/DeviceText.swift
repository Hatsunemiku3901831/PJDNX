import Foundation

public struct DeviceLine {
    public let title: String
    public let subtitle: String
}

public struct DeviceWords {
    let storage: String, unpack: String, mods: String
    public static let iPad = DeviceWords(storage: "这台设备", unpack: "先在电脑上", mods: "MOD 管理")
    public static let mac = DeviceWords(storage: "这块盘", unpack: "先", mods: "MOD")
    public static var current = iPad
}

public enum DeviceText {
    public static var title: String { DeviceWords.current.mods }
    static let damagedConfig = "这个包的配置被 PC 上的管理器改坏了，请重新下载原包。"
    static let reading = "读歌"
    static let covers = "做封面"
    static let writing = "最后写文件、核对"
    public static let receive = "导入"
    public static let pickFiles = "选择文件"
    public static let pickFolder = "选择文件夹"
    public static let skipMovies = "不要影片"
    public static let receiving = "正在收进来…"
    public static let cannotReceive = "没能收进来"
    static let linked = "里面有链接，不是真正的文件。换成真正的文件，再选一次。"
    public static let done = "完成"
    public static let pending = "待导入"
    public static let importAll = "全部导入"
    public static let discard = "放弃"
    public static let songs = "歌曲"
    public static let costumes = "衣装"
    public static let resources = "资源"
    public static let sort = "排序"
    public static let priority = "排在上面的优先"
    public static let items = "发型和配饰"
    public static let files = "替换的文件"
    public static let skipped = "没有采用"
    public static let cannotEnable = "不能启用"
    public static let cannotDisable = "不能停用"
    public static let cannotDelete = "不能删除"
    public static let ok = "好"
    public static let delete = "删除"
    public static let keepScores = "已有的成绩会保留。"
    public static let cancel = "取消"
    public static let apply = "应用更改"
    public static let unchanged = "没有未应用的更改"
    public static let importing = "正在导入"
    public static let leave = "可以切到别的应用或者锁屏，进度在屏幕上方看得到。别在后台把这个应用划掉。"
    public static let stay = "请留在这个页面，屏幕不会自己锁。切走就会停，回来接着导。"
    public static let results = "导入结果"

    public static let empty = "还没有导入 MOD。\n点右上角“导入”，选歌曲包、衣装包或者资源包，zip、7z、rar 和文件夹都可以；也可以把它们放进“导入”文件夹。"

    public static let rates = "帧率"
    public static let gameRate = "音游帧率"
    public static let stageRate = "3D PV 帧率"
    public static let rateNote = "重启游戏后生效。3D PV 选 60 更省电、少发热，音符和判定不受影响。音游选 60，画面和判定都变成每秒 60 次。屏幕只有 60 Hz，或者开着低电量模式时，两项都留在 120。"

    public static func rateRow(_ game: Int, _ stage: Int) -> DeviceLine {
        DeviceLine(title: rates, subtitle: "音游 \(game)，3D PV \(stage)")
    }

    public static func pendingRow(_ item: DevicePending) -> DeviceLine {
        DeviceLine(title: item.name, subtitle: String(format: "%.1f MB", Double(item.bytes) / 1048576))
    }

    public static func source(_ name: String, index: Int, count: Int) -> String {
        "\(name)（第 \(index) 个，共 \(count) 个）"
    }

    public static func progress(_ stage: String, done: Int, total: Int, written: Int, seconds: Double) -> DeviceLine {
        let step = total == 0 ? stage : stage == "解包" ? "解包 \(done * 100 / total)%" : "\(stage) \(done)/\(total)"
        return DeviceLine(title: step, subtitle: String(format: "%.1f MB/s", Double(written) / seconds / 1048576))
    }

    public static func applyProgress(_ stage: String, _ index: Int, _ total: Int) -> String {
        total == 0 ? stage : "\(stage)，第 \(index) 首，共 \(total) 首"
    }

    static func gameInside(_ name: String, words: DeviceWords = .current) -> String {
        "\(name)里面是游戏文件，\(words.unpack)解开，再选进来"
    }

    public static func reason(_ error: Error) -> String {
        importReason(error)
    }
}

private extension JSON {
    func rows(_ key: String, _ status: String? = nil) throws -> [JSON] {
        let rows = try get(key)?.items ?? []
        guard let status else { return rows }
        return try rows.filter { try $0["status"].text == status }
    }

    var joinedNotes: String {
        get throws { try self["notes"].strings.joined(separator: "；") }
    }
}

public struct DeviceSection {
    public let title: String
    public let packs: [DevicePack]
    public let sortable: Bool
}

public struct DeviceManagement {
    public let bootError: String?
    public let packs: [DevicePack]
    public let sections: [DeviceSection]
    public let resources: [DevicePack]
    public let canApply: Bool

    init(_ list: JSON) throws {
        let error = try list["bootError"]
        bootError = try error.truth ? "上次开游戏没带 MOD：\(error.text)\n点“应用更改”重新生成。" : nil
        canApply = try list["pending"].boolean || error.truth
        let rows = try list["packs"].items, covered = try coveredFiles(rows)
        let pv = try Dictionary(uniqueKeysWithValues: list["pv"].pairs)
        let all = try rows.map { row in
            try DevicePack(row, covered: covered[row["id"].text] ?? [:], pv: pv)
        }
        func members(_ kind: PackKind) -> [DevicePack] { all.filter { $0.kind == kind } }
        packs = all
        resources = members(.resources)
        sections = [
            DeviceSection(title: DeviceText.songs, packs: members(.songs), sortable: false),
            DeviceSection(title: DeviceText.costumes, packs: members(.costumes), sortable: false),
            DeviceSection(title: DeviceText.resources, packs: resources, sortable: resources.count > 1),
        ].filter { !$0.packs.isEmpty }
    }
}

private func coveredFiles(_ packs: [JSON]) throws -> [String: [String: String]] {
    var owners = [String: String](), covered = [String: [String: String]]()
    for pack in packs where try pack["enabled"].boolean {
        let id = try pack["id"].text, name = try displayName(pack)
        for file in try pack.rows("resources") {
            let path = try file["path"].text
            if let owner = owners[path] {
                covered[id, default: [:]][path] = owner
            } else {
                owners[path] = name
            }
        }
    }
    return covered
}

public enum PackKind { case songs, costumes, resources }

// Only successful rows count, with songs taking precedence over costumes and accessories.
func packKind(_ pack: JSON) throws -> PackKind {
    func passed(_ key: String) throws -> Bool {
        try (pack.get(key)?.items ?? []).contains { try $0["status"].text == "ok" }
    }
    if try pack.get("core") != nil || passed("songs") { return .songs }
    return try passed("costumes") || passed("items") ? .costumes : .resources
}

func displayName(_ pack: JSON) throws -> String {
    let name = try pack["name"].text
    return try name.isEmpty ? pack["id"].text : name
}

private struct PackCount {
    let accepted: String
    let rejected: Int
    let unit: String
    let songHeading: String

    init(_ pack: JSON) throws {
        let songs = try pack.rows("songs", "ok").count, badSongs = try pack.rows("songs", "rejected").count
        let items = try pack.rows("items", "ok")
        let hair = try items.filter { try $0["parts"].text == "KAMI" }.count
        var counts = try [
            (pack.get("core")?["lyrics"].integer ?? 0, "首歌的歌词"),
            (pack.get("core")?.get("voices")?.integer ?? 0, "条另唱"),
            (songs, "首"), (pack.rows("costumes", "ok").count, "套衣装"), (hair, "个发型"),
            (items.count - hair, "件配饰"), (pack.rows("resources").count, "个文件"),
        ]
        if let scenes = pack.get("scenes") {
            for (key, label) in [("motion", "个动作"), ("stage", "个舞台"), ("aet", "个特效"),
                                 ("item", "个手持道具"), ("back", "张背景图")] {
                if let n = try scenes.get(key)?.integer { counts.append((n, label)) }
            }
        }
        accepted = counts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: "、")
        rejected = try badSongs + pack.rows("costumes", "rejected").count + pack.rows("items", "rejected").count
        unit = ["costumes", "items", "resources"].allSatisfy { pack.get($0) == nil } ? "首" : "项"
        let failed = badSongs == 0 ? "" : "，\(badSongs) 首未通过"
        songHeading = "\(DeviceText.songs)（\(songs) 首\(failed)）"
    }
}

public struct DeviceGroup {
    public let title: String
    public let lines: [DeviceLine]
}

public struct DevicePack {
    public let author: String, version: String, imported: String
    public let kind: PackKind
    public let content: String, problem: String
    public var hasProblem: Bool { !problem.isEmpty }
    public let id: String
    public let title: String
    public let enabled: Bool
    public let subtitle: String
    public let confirm: String
    public let info: [String]
    public let heading: String
    public let songs: [DeviceLine]
    public let passedSongs: [String]
    public let groups: [DeviceGroup]

    init(_ pack: JSON, covered: [String: String], pv: [String:JSON]) throws {
        id = try pack["id"].text
        title = try displayName(pack)
        enabled = try pack["enabled"].boolean
        confirm = "删除“\(title)”？"
        author = try pack["author"].text
        version = try pack["version"].text
        kind = try packKind(pack)
        let count = try PackCount(pack)
        content = kind == .resources ? "替换 " + count.accepted : count.accepted
        let rejected = count.rejected == 0 ? "" : "\(count.rejected) \(count.unit)未通过"
        let summary = count.accepted + (rejected.isEmpty ? "" : "，" + rejected)
        subtitle = [author, version, summary].filter { !$0.isEmpty }.joined(separator: " · ")
        heading = count.songHeading
        imported = try pack["imported"].text
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH:mm"
        let local = imported.isEmpty ? "" : time.string(from: ISO8601DateFormatter().date(from: imported)!)
        let fields = try [("包名", id), ("作者", author), ("版本", version), ("导入时间", local), ("来源", pack["source"]["name"].text)]
        info = try fields.filter { !$0.1.isEmpty }.map { "\($0.0)　\($0.1)" } + (pack.get("notes")?.strings ?? [])
        songs = try pack["songs"].items.map { try Self.song($0, backgrounds: pv) }
        passedSongs = try pack.rows("songs", "ok").map { try $0["title"].text }
        var issue = rejected
        let files = try pack.rows("resources").map { file in
            let path = try file["path"].text
            let note = try covered[path].map { "被《\($0)》盖住" } ?? file.joinedNotes
            if issue.isEmpty, covered[path] != nil { issue = note }
            return DeviceLine(title: path, subtitle: note)
        }
        problem = issue
        let skipped = try pack.rows("skipped").map { row in
            let paths = try row["paths"].strings
            let summary = "\(paths.count) 个：" + paths.prefix(3).joined(separator: "、")
            return try DeviceLine(title: row["reason"].text, subtitle: summary)
        }
        groups = try [
            DeviceGroup(title: DeviceText.costumes, lines: pack.rows("costumes").map(Self.outfit)),
            DeviceGroup(title: DeviceText.items, lines: pack.rows("items").map(Self.outfit)),
            DeviceGroup(title: DeviceText.files, lines: files),
            DeviceGroup(title: DeviceText.skipped, lines: skipped),
        ].filter { !$0.lines.isEmpty }
    }

    private static func outfit(_ row: JSON) throws -> DeviceLine {
        let names = ["KAMI": "发型", "ZUJO": "头部", "FACE": "脸部", "NECK": "颈部", "BACK": "背部"]
        let character = try row["character"].text, part = try row.get("parts").flatMap { try names[$0.text] }
        let note = try row["status"].text == "rejected" ? "未通过：\(row["reason"].text)" : row.joinedNotes
        let fields = [character == "ALL" ? "全部角色" : character, part ?? "", note]
        let subtitle = fields.filter { !$0.isEmpty }.joined(separator: " · ")
        return try DeviceLine(title: row["title"].text, subtitle: subtitle)
    }

    private static func song(_ row: JSON, backgrounds: [String:JSON]) throws -> DeviceLine {
        let title = try row["title"].text, pv = try row["original"].integer
        if try row["status"].text == "rejected" {
            return try DeviceLine(title: title, subtitle: "PV\(pv) · 未通过：\(row["reason"].text)")
        }
        let levels = try row["charts"].pairs.map { _, chart in
            let level = try chart["difficulty"].text
            return try level == "extreme" && chart["edition"].integer == 1 ? "EX EXTREME" : level.uppercased()
        }
        let ordered = ["EASY", "NORMAL", "HARD", "EXTREME", "EX EXTREME"].filter(levels.contains)
        let names = ["3d": "3D", "movie": "影片", "cover": "封面"], background = try backgrounds[row["id"].text]
        let shown = try background.map { try names[$0["shown"].text]! } ?? "", notes = try background?.joinedNotes ?? ""
        let fields = try ["PV\(pv) → PV\(row["slot"].integer)", shown] + ordered + [notes]
        return DeviceLine(title: title, subtitle: fields.filter { !$0.isEmpty }.joined(separator: " · "))
    }
}

public struct DeviceResultRow {
    public let title: String
    public let details: [String]
}

public struct DeviceImportReport {
    public let rows: [DeviceResultRow]
    public let failure: String?
    public let cancelled: Bool

    public init(cancelled name: String) {
        rows = [DeviceResultRow(title: "\(name)：已取消", details: [])]
        cancelled = true
        failure = nil
    }

    init(_ report: JSON, pv: JSON = [:]) throws {
        cancelled = false
        let rejected = try report["rejected"]
        if case .string(let reason) = rejected {
            rows = try [DeviceResultRow(title: "\(report["source"].text)：\(reason)", details: [])]
            failure = reason
            return
        }
        var imported = false, reasons = [String](), lines = [DeviceResultRow]()
        for pack in try report["packs"].items {
            let name = try displayName(pack), result = try pack["result"].text
            let skipped = try pack.rows("skipped").map {
                try (reason: $0["reason"].text, count: $0["paths"].items.count)
            }
            let title: String
            if result == "rejected" {
                let reason = try pack["reason"].text
                title = "\(name)：未导入，\(reason)"
                reasons.append(reason)
            } else {
                imported = true
                let action = result == "imported" ? "导入" : "更新", count = try PackCount(pack)
                let unused = skipped.reduce(0) { $0 + $1.count }
                title = "\(name)：\(action) \(count.accepted)"
                    + (count.rejected == 0 ? "" : "，未通过 \(count.rejected) \(count.unit)")
                    + (unused == 0 ? "" : "，没有采用 \(unused) 个")
            }
            var details = try pack.rows("songs", "rejected").map { song in
                let reason = try song["reason"].text
                reasons.append(reason)
                return try "PV\(song["original"].integer) \(song["title"].text)：\(reason)"
            }
            let failed = try pack.rows("costumes", "rejected") + pack.rows("items", "rejected")
            let others = try failed.map { try "\($0["title"].text)：\($0["reason"].text)" }
                + skipped.map { "没有采用：\($0.reason)（\($0.count) 个）" }
            reasons += others
            details += others
            if result != "rejected" {
                for song in try pack.rows("songs", "ok") {
                    let notes = try pv.get(song["id"].text)?.joinedNotes ?? ""
                    if !notes.isEmpty {
                        details.append(try "PV\(song["original"].integer) \(song["title"].text)：\(notes)")
                    }
                }
                let noted = try pack.rows("costumes", "ok") + pack.rows("items", "ok") + pack.rows("resources")
                for row in noted {
                    let notes = try row.joinedNotes
                    if !notes.isEmpty { details.append(try "\((row.get("title") ?? row["path"]).text)：\(notes)") }
                }
                details += try pack.get("notes")?.strings ?? []
            }
            lines.append(DeviceResultRow(title: title, details: details))
        }
        rows = lines
        failure = imported ? nil : reasons.joined(separator: "\n")
    }
}

extension DeviceLibrary {
    public func management() throws -> DeviceManagement {
        try DeviceManagement(list())
    }

    public func importReport(_ source: URL, available: Int, media: URL, imported: String, movies: Bool = true,
                             pending: DevicePending? = nil, progress: (String, Int, Int, Int) -> Void,
                             cancelled: () -> Bool) throws -> DeviceImportReport {
        do {
            let report = try importSource(source, available: available, media: media, imported: imported,
                                          movies: movies, pc: pending?.pc, progress: progress, cancelled: cancelled)
            return try DeviceImportReport(report, pv: list()["pv"])
        } catch let error as ModKitError where error.message == "已取消" {
            return DeviceImportReport(cancelled: source.lastPathComponent)
        }
    }
}

extension DeviceText {
    public static let keyboard = "键盘键位"
    public static let undo = "撤销"
    public static let keyNote = "改了马上生效，不用重开游戏。"
    public static let commandNote = "点别处取消。带 ⌘ 的留给系统。"
    public static let connectKeyboard = "接上键盘才能加键。"
    public static let noKeys = "没有键"
    public static let addKey = "加一个键"
    public static let recording = "按一个键…"
    public static let move = "换过来"
    public static let resetKeys = "恢复默认"
    public static func addKeyTo(_ name: String) -> String { "给“\(name)”加一个键" }
    public static func dropKey(_ name: String) -> String { "去掉“\(name)”" }
    public static func moveKey(_ key: String, _ from: String, _ to: String) -> String {
        "“\(key)”现在是“\(from)”，换给“\(to)”吗？"
    }
}
