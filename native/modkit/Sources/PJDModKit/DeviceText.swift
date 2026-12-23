import Foundation

public struct DeviceLine {
    public let title: String
    public let subtitle: String
}

public enum DeviceText {
    public static let title = "MOD 管理"
    public static let done = "完成"
    public static let pending = "待导入"
    public static let importAll = "全部导入"
    public static let discard = "放弃"
    public static let installed = "已导入"
    public static let delete = "删除"
    public static let keepScores = "已有的成绩会保留。"
    public static let cancel = "取消"
    public static let empty = "还没有导入 MOD。\n在“文件”App 里长按压缩包，选“分享”，再选“歌姬计划”；或者把压缩包放进“MOD 导入”文件夹。"
    public static let apply = "应用更改"
    public static let unchanged = "没有未应用的更改"
    public static let importing = "正在导入"
    public static let results = "导入结果"

    public static func pendingRow(_ item: DevicePending) -> DeviceLine {
        DeviceLine(title: item.name, subtitle: String(format: "%.1f MB", Double(item.bytes) / 1048576))
    }

    public static func source(_ name: String, index: Int, count: Int) -> String {
        "\(name)（第 \(index) 个，共 \(count) 个）"
    }

    public static func progress(_ stage: String, done: Int, total: Int, written: Int, seconds: Double) -> DeviceLine {
        let step = stage == "解包" ? "解包 \(done * 100 / total)%" : "\(stage) \(done)/\(total)"
        return DeviceLine(title: step, subtitle: String(format: "%.1f MB/s", Double(written) / seconds / 1048576))
    }

    public static func reason(_ error: Error) -> String {
        importReason(error)
    }
}

public struct DeviceManagement {
    public let bootError: String?
    public let packs: [DevicePack]
    public let canApply: Bool

    init(_ list: JSON) throws {
        let error = try list["bootError"]
        bootError = try error.truth ? "上次启动时设备层校验失败，已停用：\(error.text)\n点“应用更改”重新生成。" : nil
        canApply = try list["pending"].boolean || error.truth
        packs = try list["packs"].items.map(DevicePack.init)
    }
}

enum PackKind { case songs, costumes, resources }

// Only successful rows count, with songs taking precedence over costumes and accessories.
func packKind(_ pack: JSON) throws -> PackKind {
    func passed(_ key: String) throws -> Bool {
        try (pack.get(key)?.items ?? []).contains { try $0["status"].text == "ok" }
    }
    if try passed("songs") { return .songs }
    return try passed("costumes") || passed("items") ? .costumes : .resources
}

func displayName(_ pack: JSON) throws -> String {
    let name = try pack["name"].text
    return try name.isEmpty ? pack["id"].text : name
}

public struct DevicePack {
    public let id: String
    public let title: String
    public let enabled: Bool
    public let subtitle: String
    public let confirm: String
    public let info: [String]
    public let heading: String
    public let songs: [DeviceLine]

    init(_ pack: JSON) throws {
        id = try pack["id"].text
        title = try displayName(pack)
        enabled = try pack["enabled"].boolean
        confirm = "删除“\(title)”？"
        let author = try pack["author"].text, version = try pack["version"].text
        let rows = try pack["songs"].items
        let ok = try rows.filter { try $0["status"].text == "ok" }.count
        let count = "\(ok) 首" + (ok == rows.count ? "" : "，\(rows.count - ok) 首未通过")
        subtitle = [author, version, count].filter { !$0.isEmpty }.joined(separator: " · ")
        heading = "歌曲（\(count)）"
        let imported = try pack["imported"].text
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH:mm"
        let local = imported.isEmpty ? "" : time.string(from: ISO8601DateFormatter().date(from: imported)!)
        let fields = try [("包名", id), ("作者", author), ("版本", version), ("导入时间", local), ("来源", pack["source"]["name"].text)]
        info = fields.filter { !$0.1.isEmpty }.map { "\($0.0)　\($0.1)" }
        songs = try rows.map(Self.song)
    }

    private static func song(_ row: JSON) throws -> DeviceLine {
        let title = try row["title"].text, pv = try row["original"].integer
        if try row["status"].text == "rejected" {
            return try DeviceLine(title: title, subtitle: "PV\(pv) · 未通过：\(row["reason"].text)")
        }
        let levels = try row["charts"].pairs.map { _, chart in
            let level = try chart["difficulty"].text
            return try level == "extreme" && chart["edition"].integer == 1 ? "EX EXTREME" : level.uppercased()
        }
        let ordered = ["EASY", "NORMAL", "HARD", "EXTREME", "EX EXTREME"].filter(levels.contains)
        return try DeviceLine(title: title, subtitle: "PV\(pv) → PV\(row["slot"].integer) · \(ordered.joined(separator: " · "))")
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

    init(_ report: JSON) throws {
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
            let songs = try pack.get("songs")?.items ?? []
            let bad = try songs.filter { try $0["status"].text == "rejected" }
            let title: String
            if result == "rejected" {
                let reason = try pack["reason"].text
                title = "\(name)：未导入，\(reason)"
                reasons.append(reason)
            } else {
                imported = true
                let action = result == "imported" ? "导入" : "更新"
                title = "\(name)：\(action) \(songs.count - bad.count) 首" + (bad.isEmpty ? "" : "，未通过 \(bad.count) 首")
            }
            let details = try bad.map { song in
                let reason = try song["reason"].text
                reasons.append(reason)
                return try "PV\(song["original"].integer) \(song["title"].text)：\(reason)"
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

    public func importReport(_ source: URL, available: Int, media: URL, imported: String,
                             progress: (String, Int, Int, Int) -> Void, cancelled: () -> Bool) throws -> DeviceImportReport {
        do {
            return try DeviceImportReport(importSource(source, available: available, media: media, imported: imported,
                                                       progress: progress, cancelled: cancelled))
        } catch let error as ModKitError where error.message == "已取消" {
            return DeviceImportReport(cancelled: source.lastPathComponent)
        }
    }
}
