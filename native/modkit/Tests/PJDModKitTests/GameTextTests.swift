import Testing
@testable import PJDModKit

struct GameTextTests {
    @Test func size() {
        #expect(GameText.size(14_934_985_600) == "14.93 GB")
        #expect(GameText.size(477_280_092) == "477 MB")
        #expect(GameText.size(822_636_453) == "823 MB")
        #expect(GameText.size(999_999) == "不到 1 MB")
        #expect(GameText.size(0) == "不到 1 MB")
    }

    @Test func content() {
        #expect(GameText.content(version: "1.0.9", base: true, dlc: 20) == "本体 1.0.9，DLC 20 份")
        #expect(GameText.content(version: "1.0.9", base: true, dlc: 0) == "本体 1.0.9，没有 DLC")
        #expect(GameText.content(version: "1.0.9", base: false, dlc: 3) == "没有本体，DLC 3 份")
        #expect(GameText.missing(7) == "还缺 7 份 DLC，不影响玩。")
        #expect(GameText.missing(0) == "")
        #expect(GameText.dlc(id: "4700B", songs: 7, bytes: 477_280_092) == "DLC 4700B · 7 首 · 477 MB")
    }

    @Test func space() {
        #expect(GameText.space(write: 41_944_453_214, need: 41_944_453_214, available: 57_300_000_000)
            == "要写 41.94 GB，这台设备还能放 57.30 GB。")
        #expect(GameText.space(write: 41_944_453_214, need: 41_944_453_214, available: 30_000_000_000)
            == "放不下。要写 41.94 GB，还要给游戏留 2.15 GB，这台设备只剩 30.00 GB，还差 14.09 GB。可以少选几份 DLC，或者先腾出地方。")
        #expect(GameText.space(write: 41_944_453_214, need: 10_000_000_000, available: 30_000_000_000)
            == "要写 41.94 GB，这台设备还能放 30.00 GB。边导边删，放得下。")
    }

    @Test func deviceWords() {
        #expect(GameText.available == "这台设备还能放")
        #expect(GameText.available(.mac) == "这块盘还能放")
        #expect(GameText.space(write: 41_944_453_214, need: 41_944_453_214, available: 57_300_000_000, words: .mac)
            == "要写 41.94 GB，这块盘还能放 57.30 GB。")
        #expect(GameText.space(write: 41_944_453_214, need: 41_944_453_214, available: 30_000_000_000, words: .mac)
            == "放不下。要写 41.94 GB，还要给游戏留 2.15 GB，这块盘只剩 30.00 GB，还差 14.09 GB。可以少选几份 DLC，或者先腾出地方。")
        #expect(GameText.space(write: 41_944_453_214, need: 10_000_000_000, available: 30_000_000_000, words: .mac)
            == "要写 41.94 GB，这块盘还能放 30.00 GB。边导边删，放得下。")
        #expect(GameText.openMods == "到“MOD 管理”里导入。")
        #expect(GameText.openMods(.mac) == "到“MOD”里导入。")
        #expect(GameText.openModsLater == "游戏内容装好以后，在“MOD 管理”里导入。里面要是游戏，先在电脑上解开再选。")
        #expect(GameText.openModsLater(.mac) == "游戏内容装好以后，在“MOD”里导入。里面要是游戏，先解开再选。")
        #expect(GameText.updateFailed("空间不足", words: .mac) == "游戏内容导好了，装着的歌曲包没能一起更新：空间不足。到“MOD”里点一次“应用更改”。")
        #expect(GameText.packed() == "这是压缩过的包（NSZ、XCZ）。\n请先在电脑上用 nsz 还原成 NSP 或 XCI。\n别的照常。")
        #expect(GameText.packed(.mac) == "这是压缩过的包（NSZ、XCZ）。\n请先用 nsz 还原成 NSP 或 XCI。\n别的照常。")
        #expect(DeviceText.gameInside("包") == "包里面是游戏文件，先在电脑上解开，再选进来")
        #expect(DeviceText.gameInside("包", words: .mac) == "包里面是游戏文件，先解开，再选进来")
    }

    @Test func progress() {
        #expect(GameText.item("追加楽曲パック 10th", index: 12, count: 28) == "追加楽曲パック 10th（第 12 份，共 28 份）")
        #expect(GameText.progress(verb: "写", done: 14_934_985_600, total: 41_944_453_214, seconds: 83)
            == "已写 14.93 GB，共 41.94 GB · 每秒 180 MB · 大约还要 3 分钟")
        #expect(GameText.progress(verb: "读", done: 14_934_985_600, total: 15_000_000_000, seconds: 83)
            == "已读 14.93 GB，共 15.00 GB · 每秒 180 MB · 不到 1 分钟")
        #expect(GameText.progress(verb: "写", done: 500_000_000, total: 41_944_453_214, seconds: 3)
            == "已写 500 MB，共 41.94 GB")
    }

    @Test func status() {
        #expect(GameText.emptyHint(version: "1.0.9", package: "v589824")
            == "这个应用不带游戏。把你自己的《初音ミク Project DIVA MEGA39's》选进来：要有本体和 1.0.9（v589824）更新，DLC 有几份选几份，以后随时能补。")
        #expect(GameText.completed("本体 1.0.9，DLC 20 份", missing: 7) == "本体 1.0.9，DLC 20 份。还缺 7 份 DLC，不影响玩。")
        #expect(GameText.used(35_500_000_000) == "占 35.50 GB。")
        #expect(GameText.updateFailed("空间不足") == "游戏内容导好了，装着的歌曲包没能一起更新：空间不足。到“MOD 管理”里点一次“应用更改”。")
    }

    @Test func selection() {
        #expect(GameText.inboxHint("歌姬计划") == """
        也可以在“文件”App 里把文件放进“歌姬计划”下面的“导入”文件夹，放好以后点“重新查看”。\
        用数据线从电脑拷的，会落在“歌姬计划”文件夹的最外层，拷完用“选择文件”去选它。电脑上可能看不到进度，15 GB 大约要 9 分钟。
        """)
        #expect(GameText.received(2) == "收到 2 个歌曲包或衣装包。")
        #expect(GameText.base(version: "1.0.9") == "本体 1.0.9")
        #expect(GameText.source(bytes: 14_934_985_600, file: "game.xci") == "14.93 GB · game.xci")
        #expect(GameText.unlocks(7) == "没有歌的 DLC 7 份")
        #expect(GameText.missingKeys(["key_area_key_application_10"])
            == "少了 key_area_key_application_10。从主机重新导出一份，再选进来。")
    }

    @Test func installed() {
        #expect(GameText.missingDLC(7) == "还缺 7 份 DLC")
        #expect(GameText.verifyHint(35_500_000_000) == "读一遍全部 35.50 GB，看有没有坏的，要几分钟。")
        #expect(GameText.verified(28) == "28 份都是好的。")
        #expect(GameText.deleteDLC("追加楽曲パック 17th") == "删除“追加楽曲パック 17th”？")
        #expect(GameText.deleteDLCHint(songs: 10, bytes: 3_570_000_000)
            == "里面的 10 首歌会从选曲里消失，以后可以再导回来。能腾出 3.57 GB。")
        #expect(GameText.deleteOriginalsHint(42_720_000_000)
            == "认出来的游戏包都删，没导过的也算；歌曲包、密钥和别的文件留着。已经导好的内容不受影响，能腾出 42.72 GB。")
    }
}
