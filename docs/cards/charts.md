# 谱面兼容（charts）

**范围** 普通模式谱面在 JP 1.0.8 上的兼容性：谱面槽与格式声明、DSC 指令参数、TARGET 几何、模式与时间、空 TIME 回退。DSC 的读取实现在 [catalog](catalog.md) 归属的 `pjdios/songs/dsc.py`。

## 现状

- **MODS 两个实包** 159 张普通谱面按原始哈希和逐指令核对。PV3322 保留原始出画尾点。仅 PV3358 两谱按授权清理曲终后孤立指令，合计保留 141,994 个目标。详见[处理记录](../../PROJECT/catalog/BUILD_EDAN.md#两个追加包)和[逐谱证据](../../private/mac/sprite-capacity/charts/README.md)。
- **原生路径与实物已静态核对（Windows）。** 用 JP 1.0.8 `main` 原字节和旧反编译核对了槽位预检查、DSC 读取、`TIME`、`MODE_SELECT`、`TARGET` 预计算与运动，基线为 771 份 JP 普通谱面。Eden 10 首 33 张做了模式与时间分类，26 个活跃槽做了几何定案。未运行游戏、DLL 或包内程序。证据：[controls/report.json](../../private/controls/report.json) · [rewind-review/evidence.json](../../private/rewind-review/evidence.json) · [eden/geometry.json](../../private/eden/geometry.json) · [eden/dsc_compat.json](../../private/eden/dsc_compat.json) · [eden/compat.json](../../private/eden/compat.json)。级别：真实输入检查。
- **按已核对的完整 SHA-256 放行，进入 144 首离线组合。** 几何 13 首 23 张（864–876，[geometry.tsv](../../profiles/0100F3100DA46000/geometry.tsv)）；模式 1159、1174、1193 和声明等于上界的 1172（891–894）；空段回退 1219、1125（838–839）。后两组登记在 [reviewed.tsv](../../profiles/0100F3100DA46000/reviewed.tsv)，组合见 [catalog](catalog.md)。级别：离线改写。
- **继续阻断。** 1194（`PV_END` 后有目标）、1007（负时间）、1312、1289、1144（回退段有玩法命令）列在 [held-songs.tsv](../../profiles/0100F3100DA46000/held-songs.tsv) 的 38 首待处理中。该表另有 Edit 包的时间与结尾异常（如 1224、1122、1375），由 [media](media.md) 的 Edit 审查记录。级别：真实输入检查。
- **本机只复验了夹具。** macOS 上 [test_control_probe.py](../../tests/test_control_probe.py) 的 5 项自制测试通过（[tests.log](../../private/migration/tests.log)）。级别：局部测试。
- **卡点。** Steam 原包和旧反编译导出未随迁（[MACOS](../../PROJECT/workspace/MACOS.md)）。`PJD_MODS` 默认的 `private/inputs/mods` 不存在，`pjdios.control_probe`、`pjdios.rewind_review` 不能在本机完整复跑；`private.eden.probe_compat`、`probe_dsc_compat`、`probe_geometry` 还因 `pjdios.eden` 没有 `DEFAULT_MODS` 而导入失败。原文的“旧 pseudocode.c 第 N 行”只剩文字证据。级别：止于离线改写，Apple 编译签名、真机启动、游戏内生效均无结论。

## 已定结论与规则

标注：【静态】读 `main` 原字节、反编译或实物谱面所得；【推测】由静态路径推出，未运行；【模型】运行的是自制模型、理想轨迹或夹具，不执行游戏代码。以下没有一条达到游戏内生效。

- **`length` 与槽位。** `difficulty.<难度>.length=0` 不装载该难度谱面槽，正数才遍历 `0..<length`，槽内没有 `script_file_name` 就跳过【静态】。正数 `length` 内缺文件仍是准入问题，不能跟随原版跳槽后宣称曲目完整；负数和非标准值留作诊断。[COMPAT](../../PROJECT/charts/history/COMPAT.md)
- **预检查。** 早期预检查不看 `length`，对五种难度都查 `.0.script_file_name`，存在就读 `.0.script_format`，大于 `0x16030121` 即置拒绝标志并退回【静态】。未激活的 `.0` 声明也可能影响整首，固定组合要检查所有可能进入预检查的 `.0` 声明，但不需要其 DSC 实物。[COMPAT](../../PROJECT/charts/history/COMPAT.md)
- **声明与文件头。** 上界 `0x16030121` 经 `+ccf530`（RELA 指向 `+b1efa8`）读入；文件头另用 `0x10000000`、`0x10101514` 选读取方式，`0x14050921` 走新版双参数路径【静态】。声明与实头不同只记独立诊断，保持声明和头原值，不替换文件头。[CONTROL](../../PROJECT/charts/history/CONTROL.md) · [DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)
- **Extra Extreme 与身份。** Extra Extreme 是 Extreme 槽里的 `edition` 与 `attribute.extra` 组合，属性按槽、难度、`difficulty.attribute.extra` 依次取第一个存在值【静态】。同号 Extreme 0 与 Extra Extreme 1 的谱面、各自 `version`、GM 难度列表、显示信息与成绩身份都要保留；身份至少含曲目稳定 ID、难度、edition 和谱面修订，成绩侧见 [scores](scores.md)。[COMPAT](../../PROJECT/charts/history/COMPAT.md)
- **读取上限。** `+0x17FC80` 对文件装载的 DSC 最多复制 180,000 字节（扫描索引不超过 44,999），超长文件即使过了 Python 结构校验也有截断风险【静态】。JP 最大 121,044 字节，Eden 实存活跃源文件最大为 `EdenF2ndPack` PV721 Extreme 168,568 字节。[DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)
- **飞行时间。** 普通 `0x3A` 把有符号毫秒乘 `0.001`，小于零跳过写入，其他值（含零）写入状态 `+0x13268`；旧 `BAR_TIME_SET` 以 `60 / BPM × (参数 2 + 1)` 写同一位置【静态】。[DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)
- **歌词命令参数。** 头高于 `0x10101513` 时 `0x18` 读索引和颜色两字，旧路径由宿主填 `0xFFFFFFFF`；`+0x1BDD50` 保留最高字节与 G、交换 R/B，内部模式值大于 4 强制默认色【静态】。不透明颜色按原字保留，统一改成 `-1` 会丢掉原谱色彩；索引 `-1` 先清缓冲、非负才查表，是原生清空。[DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)
- **星级与滑键属性。** `.level` 只认 21 个 `PV_LV_*` 字面名，`00_0`、`00_5` 和未知名记 0、显示无星，最高 `PV_LV_10_0`；写 `PV_LV_10_5` 或靠 `.level_sort_index` 都保不住含义【静态】。`.attribute.slide` 显式 `0` 会清位，须同时保留属性、TARGET 类型、同帧顺序和链式事件。[DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)
- **审核阈值与 PC。** [dsc.py](../../pjdios/songs/dsc.py) 的命令长度借自 Open-PD-Script-Editor `93c10c83`（MIT），坐标、第 6/7 字等范围取自实物，只产生诊断；JP 原生段没有 PC 的 `2500`、`±4` 比较【静态】。没有证据表明 PC 会自动校正、排序、补偿时间或与 JP 同步。[DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md) · [CONTROL](../../PROJECT/charts/history/CONTROL.md)
- **TARGET 预计算。** `+0x18AAF0` 按 TIME 分组，每组最多 4 个目标、每目标 36 字节、整组 176 字节；运行时 `+0x18A450` 核下标后由 `+0x1B2580` 生成目标【静态】。[GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md)
- **几何公式。** X/Y、距离 D、角度 θ、幅度各乘 `0.001`，等价起点 `S = (X + D sin θ, Y − D cos θ)`，终点 `(X,Y)`；幅度再乘 20，频率绝对值乘 180，负频率加 180° 初相，正弦偏移垂直于起终点连线，按 `480×272` 逻辑画布缩放【静态】。模式值为 1 的分支按难度整数因子同时改距离和频率，现有模型取因子 1，改用特殊模式或难度元数据须重核。[GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md)
- **可见性。** 飞入早段可以在画布外，原生也不要求振动路径全程在画布内【静态】。探针轨迹按理想进度采样，不含帧步进、校准、HUD 裁切和滑键动画【模型】；普通图标、滑键与链式滑键有各自的类型分支和渲染，不能按逻辑画布中心推断整个图标或路径可见【推测】。[GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md) · [DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)
- **放行边界。** 放行只针对具体谱面与参数组合，旧窗口单项超界既不说明缺陷，也不能放行未知参数。DLC12 PV104 Extreme `+0xE1F0` 的幅度字 `220000`（`frequency=0`，不振动）不能当大振幅依据；中心出画、超过每组 4 个、未知类型或移动分支不明时继续审核。禁止夹断、取模或把滑键替成普通键。[GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md) · [DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)
- **设备端导入。** 本卡的放行规则管 Mac 打包。设备端对移植的歌（Dingzhen、Doatz 以外）另有一套：影片版和封面版的谱面只留 0、1、6、24、25、26、28、32、58、65、73、83 十二种指令，场景指令去掉，再补上放影片的 14、4、67、68。遇到比上一条保留的 `TIME` 更早、后面又紧跟 `TIME` 的空回退，只删掉回退那一条，其他指令的次序和时间不变。歌词号超过 149 时，各语言内容都逐字节相同的句子合用一个号，谱面里的歌词号一并改写。空回退和合用歌词号这两条仅 Mac。接受 26、28、73、83，58 以前就有音符，分支模式不是 0，音符位置和飞行时间超出观察范围，别的提示照旧不收。没有音符的、用 New Classics 新音符的，那一张不收，写明原因。谱面照歌曲表写的去找，写着别的曲号、带大写字母、借用另一档的谱都行，收进来换成合规矩的名字。3D 版用原谱，一个字节不动。
- **放行集合。** [geometry.py](../../pjdios/geometry.py) 按完整 SHA-256 合并 [geometry.tsv](../../profiles/0100F3100DA46000/geometry.tsv) 的 23 张、backdrop 中 `geometry=1` 的改写谱（1236、1247，见 [media](media.md)）、reviewed.tsv 的 1125 与 1263，以及 X 包 PV818 的改写谱。
- **`PV_END`。** 普通脚本执行到 `PV_END` 就结束【静态】，其后的目标不能保证生成或可命中【推测】。禁止删掉尾段目标来通过测试。[GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md)
- **`MODE_SELECT`（26）。** 新版头、内部模式不大于 4 时读两字，第一字是难度位掩码，第二字是动作；普通 Normal（难度 1）只命中掩码 2，动作 1 经 `+173d10` 置位、动作 3 经 `+173d70` 复位【静态】。`+165d20`、`+18a3d4` 还依赖游戏模式和难度，不能外推到其他模式或任意掩码；没有推导得分公式。[CONTROL](../../PROJECT/charts/history/CONTROL.md)
- **`TIME`。** 有符号 10 μs 刻度（`LDRSW` 后乘 10000 换算纳秒）；顺序路径遇未来时间停住，按指令顺序继续，不主动排序【静态】。回退段内的非空指令不会早于此前已等待的较大 TIME 执行【推测】，这不等于最终击打时刻。JP 771 份原谱没有负时间或回退。[CONTROL](../../PROJECT/charts/history/CONTROL.md)
- **负时间与非空回退。** 保持阻塞，不得排序、删指令、夹到零、增加时间或只选其余难度。[CONTROL](../../PROJECT/charts/history/CONTROL.md)
- **空段回退。** 只对三张谱按完整 SHA-256 例外接受，结构须为 `TIME(A)、67(1)、68(1)、TIME(B)、TIME(C)、58、6`，B 前无目标或歌词【静态】。以 A 代入 B 的自制模型在 74 组从头、348 组停靠续读下与原序一致，直接恢复到 B 时可区分，所以保留原字【模型】。不能推广到非空回退、负时间或未知谱面。代码入口是 [rewind_review.py](../../pjdios/rewind_review.py) 的 `PINS` 和 `inspect_dsc(reviewed_time=True)`。[REWIND](../../PROJECT/charts/history/REWIND.md)
- **分类不等于准入。** `control_probe` 的分类只是观察，不表示媒体、另唱、封面、难度或游戏已验收；放行看哈希清单。[CONTROL](../../PROJECT/charts/history/CONTROL.md)
- **跨领域。** [COMPAT](../../PROJECT/charts/history/COMPAT.md) 中翻唱/另唱的部分见 [audio](audio.md)，歌词槽的部分见 [lyrics](lyrics.md)，COMPAT 是它们共同的静态依据。`mdata.flag`/`pack` 与选曲筛选见 [catalog](catalog.md)。

### 逐曲个案

依据均为静态观察。放行只用于 Windows 阶段带标签的静态背景或封面实验及其离线组合。“参数层”指该参数可按原值保留，整曲准入另算。

| 谱面 | 依据 | 处理 | 出处 |
| --- | --- | --- | --- |
| 1159、1174、1193 Normal | 两组同刻 26，掩码 17、2、4、8，动作 1、3，与 JP 69 份 Normal 相同 | 放行，保留所有难度与全部 26 | [CONTROL](../../PROJECT/charts/history/CONTROL.md) |
| 1172 Hard | 声明 `0x16030121` 等于上界，实头 `0x14050921`；原库按唯一文件名对照未见此组合 | 放行，声明与头保持原值 | [CONTROL](../../PROJECT/charts/history/CONTROL.md) |
| 1219 Hard、Normal | `+0x54`：45561 → 15561 → 87591，空段；前缀 `929f7ef833ae2a19`、`644f4ff5891822cb` | 按完整哈希例外，四谱全留 | [REWIND](../../PROJECT/charts/history/REWIND.md) |
| 1125 Hard、Extreme | Hard `+0x3c`：18000 → 0 → 630337，空段，前缀 `cc290117fa86a1e0`；Extreme 四条 Y 为 227999、228000、35999、227999 | Hard 按完整哈希例外，Extreme 原值做边缘回归；整曲另核长歌词 | [REWIND](../../PROJECT/charts/history/REWIND.md) |
| 1305、1306 Extreme | 1305：34 条，最大幅度字 `5600`，`+0x96AC` 频率 `+6`；1306：26 条，`+0xADFC` 为 `3000,−6`，全曲最大幅度 90 | 保留原几何字 | [GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md) |
| 1307 Extreme、Hard | Extreme 26 条，最大幅度字 `9000`，`+0x49B4` 的 Y 转成 232；Hard 无异常几何 | 两难度保留，靠下目标与高幅度长按入视觉和判定对照 | [GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md) |
| 1318 Extreme、Hard | Extreme `+0x8770` 起四个普通键同组，幅度字 `10000`、频率 `+1`；Hard 无异常几何 | 两难度保留，作大振幅回归样本 | [GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md) |
| 1221、1227、1263、1283、1302、1308、1309、1310、1524、1683 | 18 个活跃槽过几何、类型、组容量与生命周期核查 | 按 SHA-256 原样保留；1263 长歌词另审，1524 两个 Extreme 保留 Extra 身份 | [GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md) |
| 1194 Hard、Extreme | Hard 三个 type 16 的 X 为 458、458、467；`PV_END` 后各 12 条目标（`+0x9970`、`+0xC700`，晚 5.399 / 5.407 秒） | 整曲阻断，Hard 三个原值只作几何对照 | [GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md) |
| 1007 Hard、Normal | 开头 −50391、−31641，Hard 另有 −12891，每次设 1500 毫秒飞行并发 TARGET | 阻断 | [CONTROL](../../PROJECT/charts/history/CONTROL.md) |
| 1312 Extreme、Hard | `+0x9c`：162165 或 163967 → 160000，回退段带 4 或 1 个 TARGET | 阻断 | [CONTROL](../../PROJECT/charts/history/CONTROL.md) |
| 1289 Extreme 第 1 槽 | `+0xc4`：32100 → 24377 → 32502，中间为 58(1298) 和 TARGET | 阻断 | [CONTROL](../../PROJECT/charts/history/CONTROL.md) |
| 1144 Extreme | 五段回退，含歌词、58 与 TARGET，最大前序差 54.76 毫秒 | 阻断 | [CONTROL](../../PROJECT/charts/history/CONTROL.md) |
| 1231、1232 | Easy、Normal 为 `length=0` 加 `.0` 占位（`0x15122517`），无 DSC；Hard、Extreme 各有实存 DSC | 保留 Hard、Extreme，沿用各自无视频背景引用 | [COMPAT](../../PROJECT/charts/history/COMPAT.md) |
| 1230 Extreme 第二槽 | `pv_1230_extreme_1.dsc` 头 `0x14050921`，5,492 字节 | 作为 Extra Extreme 保留 | [COMPAT](../../PROJECT/charts/history/COMPAT.md) |
| 1237、1261、1378 Extreme，1210 Normal，1144 Hard、Normal | 飞行时间 `330`（1237 `+0xF060`）到 `4000`（1210 `+0x62C8`），全为正 | 参数层 138 条按原值保留 | [DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md) |
| 1212、1282、1556 的 9 槽 | 285 次彩色 LYRIC，14 种不透明色，头均 `0x14050921` | 参数层颜色按原字保留 | [DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md) |
| 1201 的 2 槽、1518 的 3 槽 | 共 320 次 LYRIC 索引 `-1`；1518 头 `0x12020220`，771 份原版未见 | 参数层 `-1` 可保留；1518 其余 opcode 布局与声明待单独审核 | [DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md) |

## 未决项

- [ ] 1159、1174、1193：普通 Normal 进入与退出特殊段、目标视觉、计分和重试。[CONTROL](../../PROJECT/charts/history/CONTROL.md)（M5）
- [ ] 1172 Hard：声明等于上界、实头 `0x14050921` 的组合做独立播放试验。[CONTROL](../../PROJECT/charts/history/CONTROL.md)（M5）
- [ ] 1219、1125：实测暂停、重试、查找和影片起始；菜单重试、暂停、倒拖是否都重设索引，解码器状态和任意中点恢复都未证明。[CONTROL](../../PROJECT/charts/history/CONTROL.md) · [REWIND](../../PROJECT/charts/history/REWIND.md)（M5）
- [ ] 1125 日文 016（81 字节）与 1263 的长歌词需独立长歌词支持和逐事件核对，不能截断，见 [lyrics](lyrics.md)；1125 Extreme 的四条边缘目标需显示验证。[REWIND](../../PROJECT/charts/history/REWIND.md) · [GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md)（M5）
- [ ] 几何放行曲的正式播放和判定，重点是 1318 早段出画与最后的视觉提示、1307 靠下目标与高幅度长按。[GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md)（M5）
- [ ] 滑键命中和边缘对象没有运行验证；验收看方向、按键分配、轨迹进入可见范围、与节拍匹配和有效判定。[DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)（M5）
- [ ] `330..4000` 毫秒飞行时间下的密集滑键、可见性和判定节奏；零飞行窗口没有样本。[DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)（M5）
- [ ] 几何四曲（1305、1306、1307、1318）声明 `0x15122517` 与实头 `0x14050921` 的差异，连同原歌词、所有原有难度、媒体和背景独立核验。[GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md)（M5）
- [ ] 彩色歌词与 `-1`：按当前语言核对对应歌词存在、索引和 UTF-8 字节长。[DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)（M5）
- [ ] Extra Extreme（1230 第二槽、1524 两个 Extreme）的解锁状态、界面展示、选中 edition 与结算；1231、1232 的实际游玩；扩容后的歌曲列表、路径加载、重启及原版与 DLC 回归。[COMPAT](../../PROJECT/charts/history/COMPAT.md)（M5）
- [ ] 1194：核实原始结束位置，不能删尾段。[GEOMETRY](../../PROJECT/charts/history/GEOMETRY.md) · [held-songs.tsv](../../profiles/0100F3100DA46000/held-songs.tsv)（M6）
- [ ] 1007、1312、1289、1144：负时间或非空回退，继续阻塞。[CONTROL](../../PROJECT/charts/history/CONTROL.md)（M6）
- [x] 2026-12-26 设备端导入：歌曲表里的谱面名不是“自己的曲号加这一档的难度”的，以前那一档会悄悄少掉，现在照收。拿一份公开的 F 2nd 移植包歌曲表配自制谱面试过，16 首全收，一档不少（以前 14 首各少一档，2 首不收）。996 个社区歌曲包的文件清单里，56 个包有这样的名字，手头的包一个都没有。那一档自己写坏了的（缺版次、星级，谱面读不通），整首不收，写明原因，和名字正常的歌一个规矩。成绩按收下的每一档认，以前少收过一档的歌，重新导入以后成绩从头算。仅 Mac。
- [ ] 设备端导入：另唱写着别的曲号的，整首不收，写成缺标题或音频。上面 996 个包里有 111 个包这样写。收不收等用户定。
- [ ] 1518：`0x12020220` 头的其余 opcode 布局与脚本声明单独审核。[DSC_COMPAT](../../PROJECT/charts/history/DSC_COMPAT.md)（M6）

## 归属

| 类别 | 路径 |
| --- | --- |
| 代码 | [import_charts.py](../../pjdios/import_charts.py) · [control_probe.py](../../pjdios/control_probe.py) · [rewind_review.py](../../pjdios/rewind_review.py) · [geometry.py](../../pjdios/geometry.py) |
| 测试 | [test_control_probe.py](../../tests/test_control_probe.py) |
| 配置 | [geometry.tsv](../../profiles/0100F3100DA46000/geometry.tsv) |
| 证据 | [private/controls](../../private/controls) · [private/rewind-review](../../private/rewind-review) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 改难度槽 `length`、`.0` 预检查、`script_format` 上界或 Extra Extreme 时；翻唱、`motion2P`、歌词索引与 `mdata.flag`/`pack` 的原生依据也在这篇 | [history/COMPAT.md](../../PROJECT/charts/history/COMPAT.md) |
| 处理 `MODE_SELECT`、声明等于上界的谱、负时间或 TIME 回退，或复跑 `control_probe` 分类时 | [history/CONTROL.md](../../PROJECT/charts/history/CONTROL.md) |
| 复核飞行时间、歌词颜色与 `-1`、TARGET 实物范围、`.level`、`.attribute.slide` 或 180,000 字节读取上限时 | [history/DSC_COMPAT.md](../../PROJECT/charts/history/DSC_COMPAT.md) |
| 放行或复核越界坐标、幅度和频率，查原生预计算与运动公式，或处理 `PV_END` 后的目标时 | [history/GEOMETRY.md](../../PROJECT/charts/history/GEOMETRY.md) |
| 处理空段 TIME 回退的哈希例外，或改 `rewind_review.PINS`、`reviewed_time` 时 | [history/REWIND.md](../../PROJECT/charts/history/REWIND.md) |
