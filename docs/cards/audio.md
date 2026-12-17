# 音轨与另唱（audio）

**范围** 主音轨与谱面的覆盖关系、原生另唱读取路径、Core 另唱增量、另唱对齐诊断，以及离线试听页。视频与封面见 [media](media.md)。

## 现状

- **固定组合** 144 条主音轨、98 条新曲另唱，加上 7 首 JP 原曲的 10 条 Core 另唱。91 个字段都在 another_song。252 条与 Steam 原件字节一致，保留 Vorbis、声道与采样率。[Core](../../PROJECT/audio/history/CORE_AUDIO.md)
- **真实输入检查** 覆盖核对（`pjdios.audio_audit`）：332 张谱面的 584 组原唱或另唱配对都从 MUSIC_PLAY 起算，242 条新增歌曲音轨均覆盖所配谱面的最后一条 TARGET，最小余量 2,020.308 ms。只统计指令，不推断实际按键时间或帧延迟。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- **真实输入检查** 对齐初筛：98 条新曲另唱有 51 条在五段节奏测量中达到全部条件，其中 6 条还符合首轮总时长差阈值，其余需要人工试听或进一步核对。Core 另唱经五段节奏与尾音两轮离线筛选，定为 7 组 10 条。[MEDIA](../../PROJECT/media/history/MEDIA.md) · [CORE_AUDIO](../../PROJECT/audio/history/CORE_AUDIO.md)
- **Mac 运行** 原生另唱菜单已能切换。PV219 的选择页、试听和演奏使用不同路径，已验证另唱在正式演奏中从 MOD 打开，真机听感与节拍另验。[实测](../../PROJECT/host/MAC_RUN.md) · [历史静态证据](../../PROJECT/audio/history/VOICE.md)
- **真实输入检查** 离线试听页：Mac 上离线 Chrome 已读 144 首的 242 条音轨与 332 张谱，另查 10 条 Core 另唱（`tests/listen.cjs`）。页面显示内嵌日文歌词和每秒 TARGET 指令数，只用于检查素材，不计分。[MACOS](../../PROJECT/workspace/MACOS.md) · [MEDIA](../../PROJECT/media/history/MEDIA.md)

## 已定结论与规则

**槽位与原生路径**

- 〔规则〕主声轨沿用 JP 文件。槽 0 沿用原声，槽 1 起连续增加演唱版本，原谱面、动作、角色、选曲条目和成绩身份都保留。[CORE_AUDIO](../../PROJECT/audio/history/CORE_AUDIO.md)
- 〔静态观察〕原生按 `another_song.length=N` 建 0 至 N−1 的 `0x50` 字节槽，缺字段的槽仍占一个编号。正式音频先解出主音轨或该曲适用的 `ex_song`，仅当索引在界内且音频路径非空时替换，由此槽 0 无独立音频路径即保留原唱。[VOICE](../../PROJECT/audio/history/VOICE.md)
- 〔静态观察〕角色枚举为 `MIK=0`、`RIN=1`、`LEN=2`、`LUK=3`、`NER=4`、`HAK=5`、`KAI=6`、`MEI=7`、`SAK=8`、`TET=9`，缺省或不识别为 `10`。该值用于把已有模块角色与另唱槽配对：没有缓存选择时按槽序找第一条角色匹配，缺合适模块或无匹配用 0；正式音频查找只看索引和路径。[VOICE](../../PROJECT/audio/history/VOICE.md)
- 〔规则〕无原生枚举的歌手用 `.vocal_disp_name`、`.vocal_disp_name_en` 和槽名保留身份，不合成角色 ID、模型、歌手菜单素材，不改原演员；追加 TET 或 NER 也不伪造模块解锁。[VOICE](../../PROJECT/audio/history/VOICE.md)
- 〔静态观察〕选曲切换按实际槽长循环；预览在选择大于 0 时取该槽非空路径，0 走原曲，沿用原 PV 的两项预览时间。已跟踪分支中没有另唱专用 GM 记录、独立素材表或单曲固定的 2、6 槽上限。[VOICE](../../PROJECT/audio/history/VOICE.md)
- 〔静态观察〕`+0x876308` 有把初始预览索引截为有符号字节并符号扩展的路径，不能把动态向量当作任意槽数的承诺；PV270 总 8 槽、PV271 总 7 槽在已追踪路径的无损范围内。[VOICE](../../PROJECT/audio/history/VOICE.md)
- 〔规则〕`ex_song` 有独立的数据和切换路径，有 `ex_song` 的记录须单独审计两个选择器，不能凭另唱文件齐全直接准入。另唱数量与 `performer.num` 独立。[VOICE](../../PROJECT/audio/history/VOICE.md)

**增量合并**

- 〔规则〕只增加 `another_song.*`，不覆盖已有同名键；新增键逐个用二分查找定位，移除新行后的数据库须与父版完整字节一致。保持原记录字段、普通与 Extra Extreme 谱面、Mix Mode、GM 目录和选曲 PV ID。[CORE_AUDIO](../../PROJECT/audio/history/CORE_AUDIO.md) · [VOICE](../../PROJECT/audio/history/VOICE.md)
- 〔规则〕JP 已有的另唱逐字段保留：PV621、PV637 的原槽 1 不纳入新资源覆盖，也不因 Core 缺这两个文件而删掉，追加 Core 槽 2 须单独审核。[VOICE](../../PROJECT/audio/history/VOICE.md)
- 〔规则〕曲包原有另唱作为原始资源保留，与从 Core 加到原版歌曲的另唱分开筛查。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔规则〕Core 另唱按 [core-voices.tsv](../../profiles/0100F3100DA46000/core-voices.tsv) 钉住文件与 SHA-256，保持源顺序：065 ハジメテノオト 1 条、219 深海少女 1 条（Nobunaga）、221 ネコミミアーカイブ 1 条、257 shake it！ 3 条、265 ヒビカセ 1 条、268 Catch the Wave 1 条（Old ver.）、724 エンヴィキャットウォーク 2 条。`ensemble` 用全部 7 组，`eden` 和 `integrated` 只保留初筛的 219、268。[CORE_AUDIO](../../PROJECT/audio/history/CORE_AUDIO.md)
- 〔规则〕PV265 英文显示 Resonate、原题 Hibikase，只对这份钉住表及该日文名接受该对应。新增字段不覆盖原题名、音频、其他语言的主表字段、PV 号或谱面。[CORE_AUDIO](../../PROJECT/audio/history/CORE_AUDIO.md)
- 〔静态观察〕普查：本体同号范围内 71 个 Core 曲目声明另唱，62 曲的 121 个引用在 Core 中找到 Vorbis 头，Core 槽 0 都没有另唱文件，与原有另唱及本体/DLC 同路径无碰撞；按本体与本地 DLC 的 ID 并集为 103 条声明、92 曲 164 轨齐全。两组都只是覆盖和文件静态检查。[VOICE](../../PROJECT/audio/history/VOICE.md)

**音频格式**

- 〔规则〕保持原 Vorbis 位流、声道数和采样率，不把同一声道复制成多个音乐分轨；分析用的降采样音频只在内存中，不写入组合。[MEDIA](../../PROJECT/media/history/MEDIA.md) · [CORE_AUDIO](../../PROJECT/audio/history/CORE_AUDIO.md)
- 〔静态观察〕本地本体与 DLC 的 206 份 `rom/sound/song` Vorbis 中 204 份为 4 声道 48 kHz，JP 本体 PV700 为 2 声道 48 kHz，DLC3B PV608 为 8 声道 44.1 kHz；121 个 Core 候选中 112 份为 2 声道 44.1 kHz，9 份为 4 声道 44.1 kHz。[VOICE](../../PROJECT/audio/history/VOICE.md)
- 〔静态观察〕原生 OGG 解码读 Vorbis 头的声道数和采样率，按原采样率与 2 个输出声道交给 `nn::audio::AcquireVoiceSlot`，这是 44.1 kHz 双声道无需伪造 4 路或主动重采样的静态依据。文件头无法证明四声道素材的艺术分轨语义。[VOICE](../../PROJECT/audio/history/VOICE.md)

**对齐筛查**

- 〔规则〕阈值只用于离线选样：临时解码到 8 kHz 单声道，用 10 ms 帧算四个频段的正向对数能量变化，去首尾各 1 秒后分 5 段，每段相关至少 0.22、绝对延迟不超过 20 ms，总时长差不超过 250 ms，整组要求同曲全部替代音轨都满足。未通过可能源自编曲差异、静音尾音或采样偏移，不能判定不能用；通过也不能断言人耳感受或游戏判定同步。[CORE_AUDIO](../../PROJECT/audio/history/CORE_AUDIO.md)
- 〔规则〕尾音看活动终点而非容器长度：须先覆盖最后一条 TARGET 且五段通过，再满足时长差不超过 250 ms，或 −45/−55/−65 dBFS 三种活动终点差均不超过 250 ms。静音检测不改音轨。[CORE_AUDIO](../../PROJECT/audio/history/CORE_AUDIO.md) · [ECHO_ALIGNMENT](../../PROJECT/audio/history/ECHO_ALIGNMENT.md)
- 〔静态观察〕Core 另唱：71 项声明在比对前排除 11 项（7 项本包缺音频、2 项主音轨路径不唯一、2 项已有原版另唱），余下 60 首 117 条替代 OGG 全段解码比对。33 条满足五段条件，带时长条件后 12 条，整组通过的只有 219（五段均 −10 ms）和 268（均 0 ms）。[CORE_AUDIO](../../PROJECT/audio/history/CORE_AUDIO.md)
- 〔静态观察〕PV1500：`pv_500_alpha.ogg` 的声明在本包不存在，同目录有 `pv_1500_alpha.ogg`，只标为待确认的别名候选，不认定路径已纠正，也不加入组合。四条另唱整体未过门槛，mafu 仅作为单轨可过尾音条件；任何确认都不改原件或降低门槛。[ECHO_ALIGNMENT](../../PROJECT/audio/history/ECHO_ALIGNMENT.md)

**分支音效与效果音**

- 〔规则〕替换视觉场景不授权丢弃效果音。Edit 效果 AET 缺实物时不能证明无声，这类画面不记为无声。[A1](../../PROJECT/IOS_A1_INTEGRATION.md) · [SCENE_EXPORT](../../PROJECT/media/history/SCENE_EXPORT.md)
- 〔规则〕分支是否选中由运行时决定，不能把 F 2nd 9 张谱面的 12 次独立音效（均在分支值 2 下）都直接混入主音轨；能解析原声库也不代表能在新运行号下回放。[F2ND](../../PROJECT/media/history/F2ND.md)
- 〔静态观察〕F 2nd 音效库 `property.txt` 表项从 1 开始，谱面与 `effect_se_name_list` 从 0 开始；4 个片段都是双声道 44.1 kHz，未改名或转码。三个主 OGG 都是四声道，六条另唱来源都已定位，PV719 引用的 `pv_090_old.ogg` 在 `EdenProject_Core/rom/sound/song`，属跨包依赖。[F2ND](../../PROJECT/media/history/F2ND.md)

## 未决项

- [ ] 宿主音频的实际渲染回调、音量和音画同步，尤其以输出采样计数匹配真实时长；原版 PV700、PV608 两个异常格式可作对照。（M3）
- [ ] 双曲对照 PV 900/901 的独立原 OGG 在 iOS 的实际播放与判定同步。（M4）
- [ ] 另唱界面、逐槽切换、切换后的预览、实际播放、音量与回到选曲，Core 另唱和新曲另唱都要验。（M5）
- [ ] 98 条新曲另唱中未达初筛条件的条目需人工试听或进一步核对。（M5）
- [ ] 未入选的 Core 另唱组（阈值未通过不等于不能用），以及 PV621、PV637 追加 Core 槽 2 的单独审核。（M6）
- [ ] PV1500 槽 4：需素材提供者确认 `pv_1500_alpha.ogg` 确是槽 4，再核对混音和谱面同步，并在运行时验证音轨切换。（M6）
- [ ] F 2nd：701 另唱与主唱分段对照 0/5 通过；719 跨包另唱五段中 3 段达到初筛阈值、总时长长 4.242 秒；721 主音轨解码到分析采样率时出现非单调 DTS 诊断，另唱对照暂停，尚不能断定原音轨在游戏中损坏；分支音效在新运行号下的回放待验。（M6）
- [ ] 其他另唱缺口：Edit 1217 另唱需单验，1552 缺本包另唱文件；PV1299 缺 `pv_1299_sekai.ogg`，保留 861 号、不削该声部，准入归 [catalog](catalog.md)。（M6）

## 归属

| 类别 | 路径 |
| --- | --- |
| 代码 | [audio_audit.py](../../pjdios/audio_audit.py) · [voice_probe.py](../../pjdios/voice_probe.py) · [voice_selection.py](../../pjdios/voice_selection.py) · [voice_tails.py](../../pjdios/voice_tails.py) · [core_audio.py](../../pjdios/core_audio.py) · [echo_alignment.py](../../pjdios/echo_alignment.py) · [timeline.py](../../pjdios/timeline.py) |
| 测试 | [test_core_audio.py](../../tests/test_core_audio.py) · [test_echo_alignment.py](../../tests/test_echo_alignment.py) · [listen.cjs](../../tests/listen.cjs) |
| 配置 | [core-voices.tsv](../../profiles/0100F3100DA46000/core-voices.tsv) |
| 工具 | [listen.html](../../tools/listen.html) |
| 证据 | [private/voices](../../private/voices) · [private/echo-alignment](../../private/echo-alignment) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 改 Core 另唱选组、筛选阈值或尾音判定，或核对 `eden`、`ensemble` 的另唱增量时 | [history/CORE_AUDIO.md](../../PROJECT/audio/history/CORE_AUDIO.md) |
| 处理 PV1500 槽 4 的别名候选，或参考中间/侧信号多窗诊断方法时 | [history/ECHO_ALIGNMENT.md](../../PROJECT/audio/history/ECHO_ALIGNMENT.md) |
| 需要原生另唱槽位、角色映射、预览与 OGG 播放路径的地址证据，或评估新的同号另唱增量时 | [history/VOICE.md](../../PROJECT/audio/history/VOICE.md) |
