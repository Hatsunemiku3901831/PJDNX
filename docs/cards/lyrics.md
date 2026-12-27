# 歌词（lyrics）

**范围** 歌词来源核对、缺键诊断、重编号与长行、主程序观察点，以及长歌词 C 适配器。与成绩适配器共用的固定会话见 [scores](scores.md)。

## 现状

- **新增歌词** MODS 两个追加包已按用户授权单独记录 6 个缺失的歌词编号，使用透明零宽占位。旧 14 包的未决项不适用此例外。[逐曲记录](../../PROJECT/catalog/BUILD_EDAN.md#两个追加包)

- **真实输入检查** 14 个 Eden 曲包的 182 个包内 PV 已逐包、逐活动谱面核对内联与外置歌词。131 曲满足内联 JP 字段静态条件，45 曲需复核，6 曲在已解析谱面没有非零歌词事件，这些都不等于可播放。[LYRIC_SOURCES](../../PROJECT/lyrics/history/LYRIC_SOURCES.md)
- **真实输入检查** 缺日文键的六首 1208、1212、1222、1220、1298、1215 已逐事件定位缺号，仍在[待处理清单](../../profiles/0100F3100DA46000/held-songs.tsv)。144 首组合里有 20 首另带同号外置行，当前沿用 JP 内嵌日文路径，两源身份与已引用差异记在[逐曲对照](../../private/probe/source-parity.json)。[LYRIC_GAPS](../../PROJECT/lyrics/history/LYRIC_GAPS.md) · [LYRIC_SOURCES](../../PROJECT/lyrics/history/LYRIC_SOURCES.md)
- **改写与接入** OBS 17 的 7 个事件门以 main 的 SHA-256、build ID 和每处的原指令为依据，地址写在每版的 `hooks.tsv`，下面列的是 1.0.8 的。整合版 22 个观察点已装入 Mac 运行宿主并链接到 iOS。原版和双曲保留原路径。[接入](../../PROJECT/scores/MAC_SESSION.md)
- **局部测试** [features/long-lyrics/native](../../features/long-lyrics/native) 的 C 适配器用自制夹具覆盖 75/76/255/256 字节、跨界多字节 UTF-8、非法编码、清空、对象隔离、32 对象满载和不完整复制，`-Wall -Wextra -Werror` 与 ASan/UBSan 通过。[LYRIC_RUNTIME](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md)
- **真实输入检查** 用真实歌词和谱面做模拟回放。文本拷贝模型逐字节回放 555 条原始发现，其中 439 条超过 75 字节，最长 138 字节。七门回放 14 首、33 张谱共 1747 个 LYRIC 事件，含 75 个长行和 157 个 0 号清空。最终组合 332 张谱共 20,089 次日文路径歌词事件，224 次长行，最长 122 字节，3,141 次清空，见 [product.json](../../private/lyric-runtime/product.json)。注册器是模拟的，指针都是测试程序内存，不按刻度等待。[LYRIC_RUNTIME](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md)
- **Mac 游戏内** PV850、PV888 实跑分别捕获 77、97 字节中文长行，绘制回调和画面均已核对。Mac 联合回放覆盖 332 张谱及 224 次长行。尚无真机画面。[简中证据](../../PROJECT/media/MAC_CN.md) · [回放](../../PROJECT/scores/MAC_BINDING.md)
- **设备端补字** 字库没有或字格放不下的字会显示成方框，歌曲照收，导入结果会列出缺字。仅 Mac。
- **Core 歌词** 从 Eden Project - Core 的 `lyrics_eden/` 读取，优先中文，缺少或读不了时用日文。点“应用更改”时，同作者的歌只要有一张谱面缺歌词，就给整首歌补上，停用或删除 Core 后再应用就还原。补词前已用原谱面登记的修订号确定成绩身份，已有成绩不受影响。仅 Mac。

## 已定结论与规则

**长歌词适配器边界**（[lyrics.h](../../features/long-lyrics/native/lyrics.h)）

- 原生文本区在对象 `+0x2cef0`，恰好 76 字节，`+0x2cf3c` 紧接有效标志，原程序复制前设 `w2=0x4c`。只能同步改目的地址和容量，单独扩大 `w2` 会覆盖标志（静态观察）。[LYRICS](../../PROJECT/lyrics/history/LYRICS.md) · [LYRIC_HOOKS](../../PROJECT/lyrics/history/LYRIC_HOOKS.md)
- 超过 75 字节算长行。`pjd_lyric_prepare` 对 0–75 字节返回 SHORT，目标仍是原生缓冲、容量 76；76–255 字节返回 LONG，目标是该对象的独立暂存区、容量 256；非法 UTF-8、无空槽或超过 255 字节返回 ERROR（夹具验证）。[LYRIC_RUNTIME](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md)
- 255 是实验上限，不代表原程序或渲染器已支持。原显示路径 `+0x2177d0` 对至多 256 字节做字符转换，更长走另一分配分支，模型未纳入（静态观察）。[LYRIC_RUNTIME](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md) · [LYRICS](../../PROJECT/lyrics/history/LYRICS.md)
- 适配器负责严格 UTF-8 与 NUL 校验、长行独立缓冲、原复制返回后核对目标、长度、全部字节和 NUL 再发布。显示时只对同一对象、同一原指针返回已发布文本，否则返回 NULL 保留原指针；clear/release 清对象，最多同时 32 个对象，满载显式失败（夹具验证）。[LYRIC_RUNTIME](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md)
- 适配器不写原生 76 字节缓冲及其后标志，短行拷贝、客体清空和标志更新仍由原程序完成。它不截断文本，也不填补原语言表的缺项。[LYRIC_RUNTIME](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md) · [LYRICS](../../PROJECT/lyrics/history/LYRICS.md)
- 调用方为每个客体对象给稳定 owner 和原 76 字节缓冲指针，保证 `src[byte_length]` 可读并从有效 guest 内存有界测长，串行化全部操作和渲染期指针使用，显示指针只用到该对象下一次更新、清空或释放。出错必须中止事件，不回退截断，不沿用旧行。[LYRIC_RUNTIME](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md)

**观察点 OBS 17**（JP main 映像相对地址）

- 原始值为 `17 | (事件号 << 8)`，回调在原指令执行前，与成绩 OBS 18 的 15 个门不交叠。[LYRIC_HOOKS](../../PROJECT/lyrics/history/LYRIC_HOOKS.md)
- 事件 1 清空 `172fc8`，2 准备 `1730b4`，3 显示 `174748`，4 复制完成 `1730bc`，5 清空 `1695d0`，6 清空 `170e68`，7 清空 `1999dc`。只有 2（仅长行换 x19 和 x2）与 3（仅本对象已发布长行时换 x21）改寄存器（静态观察，短指令段经隔离模拟）。[LYRIC_HOOKS](../../PROJECT/lyrics/history/LYRIC_HOOKS.md)
- [observer.c](../../features/long-lyrics/native/observer.c) 把 1/5/6/7 接 clear，2 接 prepare，4 接发布校验，3 接 display。寄存器不符、非法 UTF-8、超长、容量或清空偏移错误、复制长度不符都走 fatal（模拟验证）。[LYRIC_RUNTIME](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md)
- 事件 1 不能省略：负号、缺失编号、零号都经过这里，匹配失败会跳过复制，省掉清空可能留下上次的长行（静态观察）。临时源 x1 禁止跨事件持有，准备中、历史事件和其他对象的数据不得代替本次显示。[LYRIC_HOOKS](../../PROJECT/lyrics/history/LYRIC_HOOKS.md)
- 直接跳到 `172fa0` 的四处里，`183dac`、`19a234` 送入 -1，`189288` 路径有减一和时长计算，不能按普通 LYRIC 改号；`0x22` EDIT_LYRIC 当前拒绝。枚举只覆盖直接跳转（静态观察）。[LYRIC_HOOKS](../../PROJECT/lyrics/history/LYRIC_HOOKS.md) · [LYRICS](../../PROJECT/lyrics/history/LYRICS.md)

**歌词数据**

- 缺失的日文歌词键不能推断为空行，也不能当作编号 0 的清屏。不从其他语言或其他包补值：1215 的 `lyric_en`、`lyric_ro` 不能冒充日文，1208 原 DB 第 904 行疑似缺等号，不能当已解析值或自动补全。设备端导入的歌曲包例外，谱面引用的正数歌词号缺字时换成 `-1` 清空，缺几句写进说明（用户 2026-12-26 定）。[LYRIC_GAPS](../../PROJECT/lyrics/history/LYRIC_GAPS.md) · [LYRIC_SOURCES](../../PROJECT/lyrics/history/LYRIC_SOURCES.md) · [A1](../../PROJECT/IOS_A1_INTEGRATION.md)
- JP 原谱确有非零编号显式声明为零字节的事件，已解析 543 槽中 144 槽共 508 次，同范围未见非零缺键。它与六曲缺键是两种形式，不能证明缺键应显示为空；跨层候选只作对照，覆盖不完整（静态观察）。[LYRIC_GAPS](../../PROJECT/lyrics/history/LYRIC_GAPS.md)
- 长行使用独立缓冲，不截断文本，不删词、拆句或改时刻。[LYRICS](../../PROJECT/lyrics/history/LYRICS.md) · [A1](../../PROJECT/IOS_A1_INTEGRATION.md)
- 按包和原号分别计数，同号跨包不合并，缺本包谱面就记缺项，不改用其他包或原版脚本。每个逻辑脚本保留原刻度，不按标题合并，不由别的难度推算时间。[LYRICS](../../PROJECT/lyrics/history/LYRICS.md) · [LYRIC_HOOKS](../../PROJECT/lyrics/history/LYRIC_HOOKS.md)
- 字节原样比较，不解反斜杠转义，不做 Unicode 归一化，空号 0 与非零缺失分开记，报告不写歌词原文。日文路径取未限定 `lyric` 字段只是分析模型，不等于已验证的 JP 实际语言选择（推测）。[LYRIC_SOURCES](../../PROJECT/lyrics/history/LYRIC_SOURCES.md)
- 外置 `rom/lyrics.txt` 全是未限定 `lyric` 字段，不能当作只影响非日文。组合不用外置内容覆盖内嵌表，也不主张与 PC 外部覆盖等价。[LYRIC_SOURCES](../../PROJECT/lyrics/history/LYRIC_SOURCES.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- `convert_lyrics` 只在所有语言每行不超过 75 字节、活跃脚本齐全且无已知问题时出结果：原 000 不动，其余放进 001–149，超号时只有语言集合与每个原值字节都相同的编号能共享目标。`simulate_lyrics` 换回原号后整份 DSC 须逐字节一致。[LYRICS](../../PROJECT/lyrics/history/LYRICS.md)
- PV1286 在组合中把 312 个非零编号归并为 81 组（号 879），恢复旧编号后 DSC 原字节相同，最长 122 字节。144 首中 24 首测试曲合计 80 行日文路径长行，逐曲号段见 [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)。
- 双曲对照的 PV1272（901）日文全部在界内，只有英文 016 为 78 字节，全语言判定与只选日文的判定要分开。[LYRICS](../../PROJECT/lyrics/history/LYRICS.md) · [A1](../../PROJECT/IOS_A1_INTEGRATION.md)
- 组合回放把两次负索引按清空处理，两次带实际文本的编号 000 按文本处理。[LYRIC_RUNTIME](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md)
- 固定会话要求歌词 17 与成绩 18 同时齐备，会话与联合回放见 [scores](scores.md)，22 段短指令的隔离模拟见 [host](host.md)。
- DSC 参数宽度沿用 Open-PD-Script-Editor `93c10c83`（MIT），LyricsPatch 本地 0.3.1 与 MikuMikuSwitchPlugin v4.0.0（GPL-2.0）只作背景，未使用其代码、地址或运行结果。`pseudocode.c` 行号来自未随迁的旧导出。[LYRICS](../../PROJECT/lyrics/history/LYRICS.md) · [LYRIC_HOOKS](../../PROJECT/lyrics/history/LYRIC_HOOKS.md)
- Mac 上 `PJD_MODS` 所需的 Steam 原包未随迁，不要用 `ready` 代替，歌词夹具可用 `PJD_LYRIC_MODS` 单独指定。[MACOS](../../PROJECT/workspace/MACOS.md)

## 未决项

- [ ] 真机核对实际宽度、换行、着色、字体覆盖、其他文本消费者和 76–255 字节范围。（M5）
- [ ] 扩大对源指针、owner 生命周期、对象析构、复用和清空的运行核对。间接访问与全部释放路径尚未证明。（M5）
- [ ] 六首缺键歌曲：向素材提供者索取原始日文字段或说明空引用语义的资料，1208 第 904 行要对原件，补齐后按全部难度重新验收。（M6）
- [ ] `rom/lyrics.txt` 的实际装载及其与 `mod_pv_db.txt` 的优先级未知，20 首同号外置歌词是否采用待定。（M6）
- [ ] PV1114 引用 150–153，超出 149，需要高编号处理，仍在待处理清单。（M6）
- [ ] Mac 打包用的单曲提取器尚不支持 Edit 1171 的 `edit` 和 1521 的 `disp2d.set_name`，设备端导入已经收这两个字段。（M6）
- [ ] 在 Mac 上重跑 [run.sh](../../tests/lyric_runtime/run.sh) 和依赖原始曲包的来源、缺键扫描，需先让 `PJD_MODS` 指向真实 Steam 原件。（M2）

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [long-lyrics](../../features/long-lyrics) |
| 代码 | [lyrics.py](../../pjdios/lyrics.py) · [lyric_hooks.py](../../pjdios/lyric_hooks.py) |
| 原生 | [lyrics/](../../features/long-lyrics/native) |
| 测试 | [test_lyrics.py](../../tests/test_lyrics.py) · [test_lyric_hooks.py](../../tests/test_lyric_hooks.py) · [lyric_runtime/](../../tests/lyric_runtime) |
| 证据 | [private/lyrics](../../private/lyrics) · [private/lyric-sources](../../private/lyric-sources) · [private/lyric-gaps](../../private/lyric-gaps) · [private/lyric-hooks](../../private/lyric-hooks) · [private/lyric-runtime](../../private/lyric-runtime) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 改 75 字节或 149 号上限的判定、`analyze/convert/simulate_lyrics` 接口，或要查原 76 字节缓冲的地址来历时 | [history/LYRICS.md](../../PROJECT/lyrics/history/LYRICS.md) |
| 处理六首缺键歌曲，要逐首缺号刻度或 JP 原谱显式空字段对照时 | [history/LYRIC_GAPS.md](../../PROJECT/lyrics/history/LYRIC_GAPS.md) |
| 改观察点、寄存器约定或 7 个事件地址，复验离线改写，挑长行验证样本时 | [history/LYRIC_HOOKS.md](../../PROJECT/lyrics/history/LYRIC_HOOKS.md) |
| 改 C 适配器接口，复现夹具、DSC 和最终组合回放时 | [history/LYRIC_RUNTIME.md](../../PROJECT/lyrics/history/LYRIC_RUNTIME.md) |
| 判断内嵌与外置 `rom/lyrics.txt` 的关系，查逐曲转义、缺值和报告哈希时 | [history/LYRIC_SOURCES.md](../../PROJECT/lyrics/history/LYRIC_SOURCES.md) |
