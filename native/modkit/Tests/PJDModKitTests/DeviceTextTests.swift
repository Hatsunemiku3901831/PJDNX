import Foundation
import Testing
@testable import PJDModKit

struct DeviceTextTests {
    private let first: JSON = [
        "original": .int(101), "slot": .int(983), "title": .string("晴空"), "status": .string("ok"),
        "charts": [
            "ex.dsc": ["difficulty": .string("extreme"), "edition": .int(1)],
            "hard.dsc": ["difficulty": .string("hard"), "edition": .int(0)],
            "easy.dsc": ["difficulty": .string("easy"), "edition": .int(0)],
            "extreme.dsc": ["difficulty": .string("extreme"), "edition": .int(0)],
            "normal.dsc": ["difficulty": .string("normal"), "edition": .int(0)],
        ],
    ]
    private let second: JSON = [
        "original": .int(102), "slot": .int(984), "title": .string("潮汐"), "status": .string("ok"),
        "charts": ["hard.dsc": ["difficulty": .string("hard"), "edition": .int(0)]],
    ]
    private let rejected: JSON = [
        "original": .int(103), "slot": .int(985), "title": .string("夜航"), "status": .string("rejected"),
        "reason": .string("音频损坏"),
    ]

    private func pack(_ id: String, _ name: String, author: String, version: String, songs: [JSON]) -> JSON {
        ["id": .string(id), "name": .string(name), "author": .string(author), "version": .string(version),
         "songs": .array(songs)]
    }

    @Test func managementText() {
        #expect(DeviceText.title == "MOD 管理")
        #expect(DeviceText.done == "完成")
        #expect(DeviceText.pending == "待导入")
        let item = DevicePending(url: URL(fileURLWithPath: "歌集.zip"), bytes: 1_572_864, inbox: true)
        let row = DeviceText.pendingRow(item)
        #expect(row.title == "歌集.zip")
        #expect(row.subtitle == "1.5 MB")
        #expect(DeviceText.importAll == "全部导入")
        #expect(DeviceText.discard == "放弃")
        #expect(DeviceText.installed == "已导入")
        #expect(DeviceText.delete == "删除")
        #expect(DeviceText.keepScores == "已有的成绩会保留。")
        #expect(DeviceText.cancel == "取消")
        #expect(DeviceText.empty == "还没有导入 MOD。\n在“文件”App 里长按压缩包，选“分享”，再选“歌姬计划”；或者把压缩包放进“MOD 导入”文件夹。")
        #expect(DeviceText.apply == "应用更改")
        #expect(DeviceText.unchanged == "没有未应用的更改")
    }

    @Test func installedPacksAndDetails() throws {
        let local = DateComponents(timeZone: .current, year: 2026, month: 7, day: 5, hour: 14, minute: 3)
        let imported = ISO8601DateFormatter().string(from: Calendar(identifier: .gregorian).date(from: local)!)
        let metadata: JSON = ["enabled": .bool(true), "imported": .string(imported),
                              "source": ["name": .string("歌集.zip")]]
        let packs = try [
            pack("summer", "夏日", author: "青鸟", version: "1.2", songs: [first, second, rejected]),
            pack("autumn", "秋日", author: "", version: "2.0", songs: [first]),
            pack("winter", "冬日", author: "白雪", version: "", songs: [first]),
            pack("spring", "", author: "", version: "", songs: [first]),
        ].map { try $0.merging(metadata) }
        let page = try DeviceManagement(["packs": .array(packs), "pending": .bool(true),
                                         "bootError": .string("current 无法读取")])
        #expect(page.bootError == "上次启动时设备层校验失败，已停用：current 无法读取\n点“应用更改”重新生成。")
        let summer = page.packs[0], spring = page.packs[3]
        #expect(summer.title == "夏日")
        #expect(summer.subtitle == "青鸟 · 1.2 · 2 首，1 首未通过")
        #expect(page.packs[1].subtitle == "2.0 · 1 首")
        #expect(page.packs[2].subtitle == "白雪 · 1 首")
        #expect(spring.title == "spring")
        #expect(spring.subtitle == "1 首")
        #expect(summer.confirm == "删除“夏日”？")
        #expect(summer.info[0] == "包名　summer")
        #expect(summer.info[1] == "作者　青鸟")
        #expect(summer.info[2] == "版本　1.2")
        #expect(summer.info[3] == "导入时间　2026-07-05 14:03")
        #expect(summer.info[4] == "来源　歌集.zip")
        #expect(spring.info == ["包名　spring", "导入时间　2026-07-05 14:03", "来源　歌集.zip"])
        #expect(summer.heading == "歌曲（2 首，1 首未通过）")
        #expect(spring.heading == "歌曲（1 首）")
        #expect(summer.songs[0].title == "晴空")
        #expect(summer.songs[0].subtitle == "PV101 → PV983 · EASY · NORMAL · HARD · EXTREME · EX EXTREME")
        #expect(summer.songs[1].subtitle == "PV102 → PV984 · HARD")
        #expect(summer.songs[2].title == "夜航")
        #expect(summer.songs[2].subtitle == "PV103 · 未通过：音频损坏")
    }

    @Test func importProgress() {
        #expect(DeviceText.importing == "正在导入")
        #expect(DeviceText.source("歌集.zip", index: 2, count: 5) == "歌集.zip（第 2 个，共 5 个）")
        let unpack = DeviceText.progress("解包", done: 2, total: 3, written: 5_242_880, seconds: 2)
        #expect(unpack.title == "解包 66%")
        #expect(unpack.subtitle == "2.5 MB/s")
        let convert = DeviceText.progress("转制", done: 1, total: 4, written: 6_291_456, seconds: 3)
        #expect(convert.title == "转制 1/4")
        #expect(convert.subtitle == "2.0 MB/s")
    }

    @Test func importResults() throws {
        #expect(DeviceText.results == "导入结果")
        let source = try DeviceImportReport(["source": .string("损坏.zip"), "rejected": .string("解包失败"),
                                             "packs": .array([])])
        #expect(source.rows[0].title == "损坏.zip：解包失败")
        let added = try pack("spring", "春日", author: "", version: "", songs: [first])
            .merging(["result": .string("imported")])
        let updated = try pack("summer", "夏日", author: "青鸟", version: "1.2", songs: [first, second, rejected])
            .merging(["result": .string("updated")])
        let complete = try pack("autumn", "秋日", author: "", version: "2.0", songs: [second])
            .merging(["result": .string("updated")])
        let failed: JSON = ["id": .string("winter"), "name": .string("冬日"), "author": .string(""),
                            "version": .string(""), "result": .string("rejected"), "reason": .string("配置错误")]
        let report = try DeviceImportReport(["source": .string("歌集.zip"), "rejected": .null,
                                             "packs": .array([added, updated, complete, failed])])
        #expect(report.rows[0].title == "春日：导入 1 首")
        #expect(report.rows[1].title == "夏日：更新 2 首，未通过 1 首")
        #expect(report.rows[1].details == ["PV103 夜航：音频损坏"])
        #expect(report.rows[2].title == "秋日：更新 1 首")
        #expect(report.rows[3].title == "冬日：未导入，配置错误")
        let cancelled = DeviceImportReport(cancelled: "新歌.7z")
        #expect(cancelled.rows[0].title == "新歌.7z：已取消")
    }
}
