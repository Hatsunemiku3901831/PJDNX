import Foundation
import Testing
@testable import PJDModKit

struct DeviceTextTests {
    private let first: JSON = [
        "id": .string("a"), "original": .int(101), "slot": .int(983), "title": .string("晴空"), "status": .string("ok"),
        "charts": [
            "ex.dsc": ["difficulty": .string("extreme"), "edition": .int(1)],
            "hard.dsc": ["difficulty": .string("hard"), "edition": .int(0)],
            "easy.dsc": ["difficulty": .string("easy"), "edition": .int(0)],
            "extreme.dsc": ["difficulty": .string("extreme"), "edition": .int(0)],
            "normal.dsc": ["difficulty": .string("normal"), "edition": .int(0)],
        ],
    ]
    private let second: JSON = [
        "id": .string("b"), "original": .int(102), "slot": .int(984), "title": .string("潮汐"), "status": .string("ok"),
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
        #expect(DeviceText.receive == "导入")
        #expect(DeviceText.pickFiles == "选择文件")
        #expect(DeviceText.pickFolder == "选择文件夹")
        #expect(DeviceText.receiving == "正在收进来…")
        #expect(DeviceText.cannotReceive == "没能收进来")
        #expect(DeviceText.done == "完成")
        #expect(DeviceText.pending == "待导入")
        let item = DevicePending(url: URL(fileURLWithPath: "歌集.zip"), bytes: 1_572_864, inbox: true)
        let row = DeviceText.pendingRow(item)
        #expect(row.title == "歌集.zip")
        #expect(row.subtitle == "1.5 MB")
        #expect(DeviceText.importAll == "全部导入")
        #expect(DeviceText.discard == "放弃")
        #expect(DeviceText.delete == "删除")
        #expect(DeviceText.keepScores == "已有的成绩会保留。")
        #expect(DeviceText.cancel == "取消")
        #expect(DeviceText.empty == "还没有导入 MOD。\n点右上角“导入”，选歌曲包、衣装包或者资源包，zip、7z、rar 和文件夹都可以；也可以把它们放进“导入”文件夹。")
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
        let page = try DeviceManagement(["packs": .array(packs), "pending": .bool(true), "pv": [:],
                                         "bootError": .string("current 无法读取")])
        #expect(page.bootError == "上次开游戏没带 MOD：current 无法读取\n点“应用更改”重新生成。")
        let summer = page.packs[0], spring = page.packs[3]
        #expect(summer.author == "青鸟")
        #expect(summer.version == "1.2")
        #expect(summer.kind == .songs)
        #expect(summer.imported == imported)
        #expect(summer.content == "2 首")
        #expect(summer.hasProblem)
        #expect(summer.problem == "1 首未通过")
        #expect(!spring.hasProblem)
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
        #expect(summer.passedSongs == ["晴空", "潮汐"])
        #expect(summer.songs[0].title == "晴空")
        #expect(summer.songs[0].subtitle == "PV101 → PV983 · EASY · NORMAL · HARD · EXTREME · EX EXTREME")
        #expect(summer.songs[1].subtitle == "PV102 → PV984 · HARD")
        #expect(summer.songs[2].title == "夜航")
        #expect(summer.songs[2].subtitle == "PV103 · 未通过：音频损坏")
    }

    private let backgrounds: JSON = [
        "a": ["shown": .string("movie"), "notes": .array([])],
        "b": ["shown": .string("cover"), "notes": .strings(["影片放不了：不是逐行", "easy：谱面里没有音符"])],
    ]

    @Test func songBackgrounds() throws {
        let packs = try pack("summer", "夏日", author: "", version: "", songs: [first, second, rejected])
            .merging(["enabled": .bool(true), "imported": .string(""), "source": ["name": .string("歌集.zip")]])
        let page = try DeviceManagement(["packs": .array([packs]), "pending": .bool(false),
                                         "pv": backgrounds, "bootError": .null])
        #expect(page.packs[0].songs.map(\.subtitle) == [
            "PV101 → PV983 · 影片 · EASY · NORMAL · HARD · EXTREME · EX EXTREME",
            "PV102 → PV984 · 封面 · HARD · 影片放不了：不是逐行；easy：谱面里没有音符",
            "PV103 · 未通过：音频损坏",
        ])
    }

    @Test func importNotes() throws {
        let costume: JSON = ["title": .string("霜花"), "status": .string("ok"), "notes": .strings(["没有预览图"])]
        let added = try pack("summer", "夏日", author: "", version: "", songs: [first, second, rejected])
            .merging(["result": .string("imported"), "costumes": .array([costume])])
        let report = try DeviceImportReport(["rejected": .null, "packs": .array([added])], pv: backgrounds)
        #expect(report.rows[0].details == [
            "PV103 夜航：音频损坏", "PV102 潮汐：影片放不了：不是逐行；easy：谱面里没有音符", "霜花：没有预览图",
        ])
        #expect(report.failure == nil)
    }

    @Test func importProgress() {
        #expect(DeviceText.importing == "正在导入")
        #expect(DeviceText.leave == "可以切到别的应用或者锁屏，进度在屏幕上方看得到。别在后台把这个应用划掉。")
        #expect(DeviceText.stay == "请留在这个页面，屏幕不会自己锁。切走就会停，回来接着导。")
        #expect(DeviceText.source("歌集.zip", index: 2, count: 5) == "歌集.zip（第 2 个，共 5 个）")
        let unpack = DeviceText.progress("解包", done: 1_048_576, total: 4_194_304, written: 5_242_880, seconds: 2)
        #expect(unpack.title == "解包 25%")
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

    private var samples: [JSON] {
        get throws { try JSON.parse(Data(textPacks.utf8), name: "packs").items }
    }

    private func page(_ packs: [JSON]) throws -> DeviceManagement {
        try DeviceManagement(["packs": .array(packs), "pending": .bool(false), "pv": [:], "bootError": .null])
    }

    @Test func coreLyricCountInSongs() throws {
        let core = try pack("core", "Eden Project - Core", author: "", version: "", songs: [])
            .merging(["enabled": .bool(true), "imported": .string(""), "source": ["name": .string("core")],
                      "core": ["lyrics": .int(347)]])
        let sections = try page([core]).sections
        #expect(sections.map(\.title) == ["歌曲"])
        #expect(sections.first?.packs.first?.subtitle == "347 首歌的歌词")
        let voices = try core.merging(["core": ["lyrics": .int(347), "voices": .int(10)]])
        #expect(try page([voices]).packs[0].subtitle == "347 首歌的歌词、10 条另唱")
    }

    @Test func packSections() throws {
        let packs = try samples, all = try page(packs)
        #expect(all.sections.map(\.title) == ["歌曲", "衣装", "资源"])
        #expect(all.sections.map { $0.packs.map(\.id) } == [["stage", "summer"], ["frost", "snow"], ["neon", "dawn"]])
        #expect(all.sections.map(\.sortable) == [false, false, true])
        #expect(all.resources.map(\.id) == ["neon", "dawn"])
        var one = packs
        one.remove(at: 1)
        let singleResource = try page(one), onlySongs = try page([packs[5]])
        #expect(singleResource.sections[2].sortable == false)
        #expect(onlySongs.sections.map(\.title) == ["歌曲"])
    }

    @Test func packSectionFollowsAcceptedRows() throws {
        let packs = try samples
        let snow = try packs[3].merging(["costumes": .array([packs[2]["costumes"].items[2]])])
        let stage = try packs[4].merging(["songs": .array([rejected])])
        let sections = try page([snow, stage]).sections
        #expect(sections.map(\.title) == ["衣装", "资源"])
        #expect(sections.map { $0.packs.map(\.id) } == [["stage"], ["snow"]])
    }

    @Test func packCounts() throws {
        let all = try page(samples)
        #expect(all.packs.map(\.subtitle) == [
            "2.1 · 3 个文件",
            "小雨 · 2 个文件",
            "白雪 · 1.0 · 2 套衣装、1 个发型、1 件配饰，1 项未通过",
            "1 套衣装、1 个文件",
            "青鸟 · 1 首、1 套衣装、1 个发型，2 项未通过",
            "青鸟 · 1.2 · 2 首，1 首未通过",
        ])
    }

    @Test func publicPackCounts() throws {
        let counts: JSON = ["motion": .int(300), "stage": .int(2), "aet": .int(3), "item": .int(4), "back": .int(5)]
        let shared = try pack("shared", "素材", author: "", version: "", songs: [])
            .merging(["enabled": .bool(true), "imported": .string(""), "source": ["name": .string("素材.zip")],
                      "scenes": counts])
        let subtitle = try page([shared]).packs[0].subtitle
        #expect(subtitle == "300 个动作、2 个舞台、3 个特效、4 个手持道具、5 张背景图")
    }

    @Test func costumeDetails() throws {
        let packs = try page(samples).packs, frost = packs[2], stage = packs[4]
        #expect(frost.songs.isEmpty)
        #expect(frost.groups.map(\.title) == ["衣装", "发型和配饰"])
        #expect(frost.groups[0].lines.map(\.title) == ["霜花", "雪铃", "冰弦"])
        #expect(frost.groups[0].lines.map(\.subtitle) == [
            "MIKU · 贴图已缩小：184 → 60 MB", "RIN", "LEN · 未通过：缺少模型 LENITM901",
        ])
        #expect(frost.groups[1].lines.map(\.title) == ["霜花发型", "霜花发饰"])
        #expect(frost.groups[1].lines.map(\.subtitle) == ["MIKU · 发型 · 没有预览图", "全部角色 · 头部"])
        #expect(stage.heading == "歌曲（1 首，1 首未通过）")
        #expect(stage.groups.map(\.title) == ["衣装", "发型和配饰"])
        #expect(stage.groups[0].lines.map(\.title) == ["星夜"])
        #expect(stage.groups[0].lines.map(\.subtitle) == ["LUKA"])
        #expect(stage.groups[1].lines.map(\.title) == ["星夜发型", "星夜披风"])
        #expect(stage.groups[1].lines.map(\.subtitle) == ["LUKA · 发型", "LUKA · 背部 · 未通过：缺少物品 8101"])
    }

    @Test func resourceDetails() throws {
        let neon = try page(samples).packs[0]
        #expect(neon.info.last == "界面里的中文图片会换成包里的图片")
        #expect(neon.groups.map(\.title) == ["替换的文件", "没有采用"])
        #expect(neon.groups[0].lines.map(\.title) == [
            "2d/spr_nswgam_cmn.farc", "objset/hnditm058.farc", "sound/se_cmn.farc",
        ])
        #expect(neon.groups[0].lines.map(\.subtitle) == ["", "贴图已缩小：90 → 45 MB", ""])
        #expect(neon.groups[1].lines.map(\.title) == ["日版没有这些文件", "谱面改动不收"])
        #expect(neon.groups[1].lines.map(\.subtitle) == [
            "4 个：2d/spr_extra.farc、2d/spr_more.farc、sound/gam_failed.diva", "1 个：script/pv_048_easy.dsc",
        ])
    }

    @Test func coveredFiles() throws {
        let packs = try samples, neon = packs[0], dawn = packs[1], snow = packs[3]
        let all = try page([neon, dawn, snow]).packs
        #expect(all[1].kind == .resources)
        #expect(all[1].content == "替换 2 个文件")
        #expect(all[1].problem == "被《霓虹界面》盖住")
        #expect(all[1].groups[0].lines[0].subtitle == "被《霓虹界面》盖住")
        #expect(all[2].groups[1].lines[0].subtitle == "被《霓虹界面》盖住")
        let off: JSON = ["enabled": .bool(false)]
        let neonOff = try page([neon.merging(off), dawn, snow]).packs
        #expect(neonOff[1].groups[0].lines[0].subtitle == "")
        #expect(neonOff[2].groups[1].lines[0].subtitle == "贴图已缩小：90 → 45 MB")
        let dawnOff = try page([neon, dawn.merging(off), snow]).packs
        #expect(dawnOff[1].groups[0].lines[0].subtitle == "")
        let reordered = try page([dawn, neon, snow]).packs
        #expect(reordered[0].groups[0].lines[0].subtitle == "")
        #expect(reordered[1].groups[0].lines[2].subtitle == "被《晨光音效》盖住")
    }

    @Test func extraTexts() {
        #expect(DeviceText.songs == "歌曲")
        #expect(DeviceText.costumes == "衣装")
        #expect(DeviceText.resources == "资源")
        #expect(DeviceText.sort == "排序")
        #expect(DeviceText.priority == "排在上面的优先")
        #expect(DeviceText.cannotEnable == "不能启用")
        #expect(DeviceText.cannotDisable == "不能停用")
        #expect(DeviceText.cannotDelete == "不能删除")
        #expect(DeviceText.ok == "好")
        #expect(DeviceText.progress("最后写文件、核对", done: 0, total: 0, written: 0, seconds: 1).title == "最后写文件、核对")
        #expect(DeviceText.progress("衣装", done: 3, total: 12, written: 0, seconds: 1).title == "衣装 3/12")
        #expect(DeviceText.progress("资源", done: 5, total: 40, written: 0, seconds: 1).title == "资源 5/40")
    }

    @Test func mixedImportResults() throws {
        let packs = try samples
        let added = try [5, 2, 0, 4].map { try packs[$0].merging(["result": .string("imported")]) }
        let report = try DeviceImportReport(["rejected": .null, "packs": .array(added)])
        #expect(report.rows.map(\.title) == [
            "夏日：导入 2 首，未通过 1 首",
            "霜花：导入 2 套衣装、1 个发型、1 件配饰，未通过 1 项",
            "霓虹界面：导入 3 个文件，没有采用 5 个",
            "星夜舞台：导入 1 首、1 套衣装、1 个发型，未通过 2 项",
        ])
        #expect(report.rows[0].details == ["PV103 夜航：音频损坏"])
        #expect(report.rows[1].details == [
            "冰弦：缺少模型 LENITM901", "霜花：贴图已缩小：184 → 60 MB", "霜花发型：没有预览图",
        ])
        #expect(report.rows[2].details == [
            "没有采用：日版没有这些文件（4 个）", "没有采用：谱面改动不收（1 个）",
            "objset/hnditm058.farc：贴图已缩小：90 → 45 MB", "界面里的中文图片会换成包里的图片",
        ])
        #expect(report.rows[3].details == ["PV103 夜航：音频损坏", "星夜披风：缺少物品 8101"])
        let updated = try packs[0].merging(["result": .string("updated")])
        let update = try DeviceImportReport(["rejected": .null, "packs": .array([updated])])
        #expect(update.rows[0].title == "霓虹界面：更新 3 个文件，没有采用 5 个")
    }

    @Test func rejectedImportResults() throws {
        let packs = try JSON.parse(Data(textFailures.utf8), name: "reports")
        let report = try DeviceImportReport(["rejected": .null, "packs": packs])
        #expect(report.rows.map(\.title) == [
            "冬日：未导入，没有合格的歌曲", "冰湖：未导入，没有合格的衣装", "旧界面：未导入，没有可以使用的文件",
        ])
        #expect(report.rows[0].details == ["PV103 夜航：音频损坏"])
        #expect(report.rows[1].details == ["冰弦：缺少模型 LENITM901"])
        #expect(report.rows[2].details == ["没有采用：日版没有这些文件（4 个）", "没有采用：谱面改动不收（1 个）"])
        #expect(report.failure == """
        没有合格的歌曲
        音频损坏
        没有合格的衣装
        冰弦：缺少模型 LENITM901
        没有可以使用的文件
        没有采用：日版没有这些文件（4 个）
        没有采用：谱面改动不收（1 个）
        """)
    }
}

private let textPacks = #"""
[
{"id":"neon","name":"霓虹界面","author":"","version":"2.1","enabled":true,"imported":"","source":{"name":"霓虹.7z"},"songs":[],
 "resources":[{"path":"2d/spr_nswgam_cmn.farc","notes":[]},{"path":"objset/hnditm058.farc","notes":["贴图已缩小：90 → 45 MB"]},{"path":"sound/se_cmn.farc","notes":[]}],
 "skipped":[{"reason":"日版没有这些文件","paths":["2d/spr_extra.farc","2d/spr_more.farc","sound/gam_failed.diva","sound/gam_failed.wav"]},{"reason":"谱面改动不收","paths":["script/pv_048_easy.dsc"]}],
 "notes":["界面里的中文图片会换成包里的图片"]},
{"id":"dawn","name":"晨光音效","author":"小雨","version":"","enabled":true,"imported":"","source":{"name":"晨光.zip"},"songs":[],
 "resources":[{"path":"sound/se_cmn.farc","notes":[]},{"path":"sound/se_sel.farc","notes":[]}]},
{"id":"frost","name":"霜花","author":"白雪","version":"1.0","enabled":true,"imported":"","source":{"name":"霜花.zip"},"songs":[],
 "costumes":[{"source":2001,"title":"霜花","character":"MIKU","status":"ok","id":123,"cos":154,"sourceCos":2301,"notes":["贴图已缩小：184 → 60 MB"]},{"source":2002,"title":"雪铃","character":"RIN","status":"ok","id":140,"cos":155,"sourceCos":2302,"notes":[]},{"source":2003,"title":"冰弦","character":"LEN","status":"rejected","reason":"缺少模型 LENITM901"}],
 "items":[{"source":2001,"title":"霜花发型","character":"MIKU","parts":"KAMI","status":"ok","id":63,"notes":["没有预览图"]},{"source":2010,"title":"霜花发饰","character":"ALL","parts":"ZUJO","status":"ok","id":64,"notes":[]}]},
{"id":"snow","name":"雪夜","author":"","version":"","enabled":true,"imported":"","source":{"name":"雪夜.rar"},"songs":[],
 "costumes":[{"source":3001,"title":"雪夜","character":"MIKU","status":"ok","id":152,"cos":156,"sourceCos":2400,"notes":[]}],
 "resources":[{"path":"objset/hnditm058.farc","notes":["贴图已缩小：90 → 45 MB"]}]},
{"id":"stage","name":"星夜舞台","author":"青鸟","version":"","enabled":true,"imported":"","source":{"name":"星夜.7z"},
 "songs":[{"id":"a","original":101,"slot":983,"title":"晴空","status":"ok",
           "charts":{"hard.dsc":{"difficulty":"hard","edition":0}}},
          {"original":103,"slot":985,"title":"夜航","status":"rejected","reason":"音频损坏"}],
 "costumes":[{"source":4001,"title":"星夜","character":"LUKA","status":"ok","id":173,"cos":160,"sourceCos":2500,"notes":[]}],
 "items":[{"source":4001,"title":"星夜发型","character":"LUKA","parts":"KAMI","status":"ok","id":65,"notes":[]},{"source":4002,"title":"星夜披风","character":"LUKA","parts":"BACK","status":"rejected","reason":"缺少物品 8101"}]},
{"id":"summer","name":"夏日","author":"青鸟","version":"1.2","enabled":true,"imported":"","source":{"name":"歌集.zip"},
 "songs":[{"id":"a","original":101,"slot":983,"title":"晴空","status":"ok",
           "charts":{"hard.dsc":{"difficulty":"hard","edition":0}}},
          {"id":"b","original":102,"slot":984,"title":"潮汐","status":"ok",
           "charts":{"hard.dsc":{"difficulty":"hard","edition":0}}},
          {"original":103,"slot":985,"title":"夜航","status":"rejected","reason":"音频损坏"}]}
]
"""#

private let textFailures = #"""
[
 {"id":"winter","name":"冬日","author":"","version":"","result":"rejected","reason":"没有合格的歌曲",
  "songs":[{"original":103,"slot":985,"title":"夜航","status":"rejected","reason":"音频损坏"}]},
 {"id":"lake","name":"冰湖","author":"","version":"","result":"rejected","reason":"没有合格的衣装","songs":[],
  "costumes":[{"source":2003,"title":"冰弦","character":"LEN","status":"rejected","reason":"缺少模型 LENITM901"}]},
 {"id":"panel","name":"旧界面","author":"","version":"","result":"rejected","reason":"没有可以使用的文件","songs":[],
  "skipped":[{"reason":"日版没有这些文件","paths":["2d/spr_extra.farc","2d/spr_more.farc","sound/gam_failed.diva","sound/gam_failed.wav"]},{"reason":"谱面改动不收","paths":["script/pv_048_easy.dsc"]}]}
]
"""#
