# 内容导入与曲库（catalog）

**范围** 日版游戏和 DLC 导入、镜像校验、基础数据与 MOD 库、歌曲身份、曲号分配、歌曲表和选曲表合并。

## 现状

- 【静】两版 IPA 只带主程序及运行所需的表和着色器。用户在设备上选择自己的游戏、更新和 DLC。
- 【静】应用和 Mac 宿主共用 Swift 内核 PJDModKit。内核给出启动计划，宿主按计划挂载。
- 【实】设备可导入歌曲、衣装、资源、影片、3D 场景与公共素材。3D 缺件时回退到影片或封面，详情见 [media](media.md)。建议装齐 27 份 DLC，很多 MOD 依赖官方素材。
- 【实，仅 Mac】Eden 规则表给两套来源的 144 首歌保留 837–982 范围内的曲号。官方 V5.6 谱面已核，模拟包验过 144 首。用户自备的另一套原包仍待整套对照。
- 【实】1.0.9 小包 2026-12-27 在 iPad 上完成导入、启动、四层挂载和存档核对。清掉旧大包流程后的内核 2026-12-29 也装上了 iPad，停用启用、应用更改、分享收件、PC 的 mods 目录、删一份 DLC 再从解开的文件夹补回都对。1.0.8 未上真机。
- 【实，仅 Mac】大曲库：1501、3001 首都能开、翻、打、存，重开后成绩还在，到选曲只比 126 首多 1.2 和 2.2 秒。3001 首全量应用 216 秒、内核峰值 368 MiB，1501 首 108 秒、198 MiB。3000 首的库里再加一首约 47 秒，这个数是小图压缩以前量的。真窗口里 3001 首翻页和排序只有 71–78 fps，没有同条件的小库对照，原因没查，无窗口时最低 117.2。没上过 iPad。见本机 `local/memory/songcap/reports/S6.md`。

## 已定结论与规则

固定组合的历史看 [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)。

### 数据目录和镜像

- 【静】`Documents/游戏内容/romfs.img` 是合并更新的本体，`aoc/<十进制序号>.img` 各放一份 DLC。`Documents/导入` 接收原文件，存档在 `Documents/save`。`Library/Application Support` 下的 `Base`、`Mods`、`Keys` 分别放基础数据、库和密钥。
- 【静】每版 `images.tsv` 登记标题、版本、大小和摘要。写完 `.part` 并核过整份 SHA-256 才改名。启动只核大小和头加索引的摘要，完整核对用“游戏内容 → 检查全部文件”。镜像有误时不开游戏。任一层的清单或文件大小不对时，四层都不挂。

### 导入

- 【静】先扫描再写。选择日版 XCI、NSP、按 00、01 拆分的包、带票据的散装 NCA 或已解开的目录，加密内容要配自己的密钥。来源不全、版本不符、缺票据或密钥时看该项说明。游戏压缩包先在电脑上解开。中断后保留已完成的镜像。
- 【静】内核从镜像提取小图集、原表、衣装和场景清单，生成宽格式精灵表等底层覆盖。首次导入或生成表更新后需要重新整理。补删 DLC 时重做基础数据，只有依赖变化的层要重合，已导入的歌曲包可继续用。官方曲号按所有 DLC 预留。
- 【静】歌曲包从 `config.toml` 或成品 `pack.json` 识别。一个包没有有效曲目、包含路径错误或曲号重叠时会拒收。歌曲表坏行跳过，重复字段取后值，原因记到歌曲或包。缺歌词的句子留空。应用更改后才挂载，停用仍占用身份。同名同作者按更新处理。没写名字的包用文件夹名。导入只试合这一包，失败才逐首排查，余下的再合一次。途中可取消。
- 【实，仅 Mac】歌曲层 `layer.json` 新增 `songs`。身份、运行号和锁（`id`、`slot`、`lock`）没变的歌只核清单和文件大小，沿用谱面分析、另唱时长和上一层的封面。旧层没有这项就从头做。小图册每次重做，新加的小图全压成 BC3，每 225 首约 2 MiB，先到顶的是曲号。见本机 `local/memory/songcap/cards/S4.md`、`S5.md`、`local/memory/thumbs/SPEC.md`。
- 【静】设备收到 PC 的 MOD 目录时，按一起收到的 `config.toml` 的 `mods` 找包。单选 `mods` 只看里面的包。非空的 `priority` 决定启用名单和次序，缺省或空时按文件夹名排序。包自己写了 `enabled = false` 仍会导入，但保持停用。这批新资源包按次序接在已有资源之后，收件箱记住每个包的开关和名次。同一包重导留在原位。普通新资源包仍插在最前，未带总配置、只套了一层 `mods/` 的单包压缩档也一样。
- 【静】编过内核后可以在 Mac 上用 `native/modkit/.build/release/pjdmod <命令>` 扫描、导入、合成和核对，请求从标准输入给 JSON，Python 里用 [modkit.py](../../pjdios/modkit.py) 的 `call`。`game-*` 管游戏内容，`device-*` 管 MOD 库，字段见 [DEVICE_IMPORT](../../PROJECT/catalog/DEVICE_IMPORT.md)。
- 【静】压缩包按 MOD 逐个解开，留出所需文件总量加最大一包的空间。文件夹只算保留量。勾“不要影片”不影响带完整清单的成品单曲包。

### Eden

- 【静】原曲号相同，且至少一张谱面的六种指令与时刻指纹匹配，才沿用表中身份。匹配的谱面继承登记修订，其余按原谱摘要单独记分。其他歌曲按普通导入流程编号。
- 【静】Core 只取歌词文件、核准的另唱和这些另唱的名字。应用更改时合入，先后顺序不影响成绩。Core 里的三首整歌及 3D 素材不收，官方版有 25 首因此只能放影片或封面。

### 合并、编号与同号

- 同号不能凭 PC/DML 优先级或文件追加顺序决定覆盖；JP 读入已有条目时有 `.date` 比较、`.mdata.flag` 和字段补充逻辑（静态观察）。[EDEN](../../PROJECT/catalog/history/EDEN.md) · [CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)
- 【静】运行号 1–4095，沿用已分配的号。新号按 983–999、982 降到 1、1000–4095 的次序跳过保留和占用号。两版各改五处，两处把读表上限提到 4096，三处让选曲和封面跳过标志表。GM 按曲号写入这张仅有 1000 格的表，四位号不写 GM，以免越界。[CAPACITY](../../PROJECT/catalog/history/CAPACITY.md) · [SONGS](../../PROJECT/catalog/history/SONGS.md)
- 内核按完整键字节序插入 `rom_switch/rom/pv_db.txt`，不能按十进制把 `2` 排在 `10` 前；保留原件前缀、注释、未知行、重键和换行，不重排原版非有序行。原 GM 221 条逐行保序。低号插入仅有自制夹具验证（夹具），900、901 实测保留完整原版前缀。[SONGS](../../PROJECT/catalog/history/SONGS.md) · [CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)
- GM 列表按 `data_list.length` 动态分配，表处理代码未见 300 条截断；原生成绩的分配、查找和读档重挂都认 300 个槽（均为静态观察）。可见曲数与可存成绩数分开验证。[CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)

### 谱面、依赖与审计

- 不执行 PC DLL。包内引用的素材可能由其他包或 DLC 提供，不能按本包文件数判断能否播放。

**边界** 封面、影片与 3D PV 见 [media](media.md)，另唱见 [audio](audio.md)，长歌词见 [lyrics](lyrics.md)，衣装见 [modules](modules.md)，成绩与更多歌曲见 [scores](scores.md)，宿主观察点见 [host](host.md)，环境与 Windows 流程见 [workspace](workspace.md)。

## 未决项

- [ ] NSZ 和 XCZ 暂不支持。待验证 Eden 的用户原包、iPhone 启动，以及 iPad 上大曲库的启动、翻页和应用更改的时间与内存。
- [ ] Mac 真窗口里 3001 首翻页掉到 71–78 fps，先用同样条件跑一遍小库，再判断是不是曲库大造成的。要不要查等用户定。
- [ ] `.ignore` 的语义、真实活动日期区间，以及版次与版本对可见性的作用。[CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)（M4）
- [ ] 超过 300 首的菜单和成绩已在 Mac 上用 1501、3001 首的库核过。144 首 Eden 的真实菜单可见性、Extra Extreme 可选条件和重试仍待用原包核对。[CAPACITY](../../PROJECT/catalog/history/CAPACITY.md) · [CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md)（M5）
- [ ] 1575 缺 `movie_pv_type`、827 的预播放字段、28 首带 `mdata.flag` 是否属 PC 专属需求未证实；PV1003 Easy 两次长度声明的 PC 优先关系待验。[CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)（M5）
- [ ] 长行跨缓冲显示和超原生容量的成绩保存依赖两个宿主适配器，纯数据不能代替，见 [lyrics](lyrics.md)、[scores](scores.md)。[CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md)（M5）

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [song-id](../../features/song-id) |
| 功能与规则 | [features.py](../../pjdios/features.py) · [features.json](../../profiles/0100F3100DA46000/features.json) · [eden.tsv](../../profiles/0100F3100DA46000/eden.tsv) · [test_features.py](../../tests/test_features.py) |
| 代码 | [modkit.py](../../pjdios/modkit.py) · [modkit/](../../native/modkit) |
| 测试 | [test_modkit.py](../../tests/test_modkit.py) |
| 配置 | [rules.json](../../profiles/0100F3100DA46000/rules.json) |
| 工具 | [dump_tables.py](../../tools/dump_tables.py) |
| 证据 | [Mac 计数](../../private/mac/counts) · [简中固定组合](../../private/mac/products) · [private/MOD](../../private/MOD) · [private/products](../../private/products) · [private/eden](../../private/eden) · [private/eligibility](../../private/eligibility) · [private/core](../../private/core) · [private/core-review](../../private/core-review) · [private/adapted](../../private/adapted) · [private/songs](../../private/songs) · [private/probe](../../private/probe) · [private/windows-report](../../private/windows-report) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 查设备端导入、格式、启动和错误说明 | [DEVICE_IMPORT.md](../../PROJECT/catalog/DEVICE_IMPORT.md) |
| 查旧整合包构建历史 | [BUILD_EDAN.md](../../PROJECT/catalog/BUILD_EDAN.md) |
| 要区分 GM 条数和实际各难度菜单数、查双曲排序或 DLC 的范围 | [MAC_COUNTS.md](../../PROJECT/catalog/MAC_COUNTS.md) |
| 改编号分配、GM 列表或排查可见性时，查原版上限和四位号验证 | [history/CAPACITY.md](../../PROJECT/catalog/history/CAPACITY.md) · 本机 `local/memory/songcap/PLANS.md`、`local/memory/songcap/reports/R1-ids.md` |
| 处理 Core/Module 同号字段、JP 同号 179 条时。文中的 `merge_record`、`compare_fields` 已随旧流程删除 | [history/CORE.md](../../PROJECT/catalog/history/CORE.md) |
| 判断 144 首对 Core 的实际依赖（音效、试听、动作、衣装缺件）时 | [history/CORE_REQUIREMENTS.md](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md) |
| 重新清点 16 个目录，核对上游版本与许可、PV 冲突来源或图集结构时。“首轮普通模式样本”一节是早期候选，现行双曲为 1369 → 900、1272 → 901 | [history/EDEN.md](../../PROJECT/catalog/history/EDEN.md) |
| 解读原始审计的各类计数、`.length=0` 处理，或查 PV1299、PV1194 时 | [history/ELIGIBILITY.md](../../PROJECT/catalog/history/ELIGIBILITY.md) |
| 查各组合计数、号段与逐曲变换理由、14 个曲包的测试与待处理数，或源件比对结果时 | [history/EXPERIMENTS.md](../../PROJECT/catalog/history/EXPERIMENTS.md) |
| 改歌曲表或 GM 列表合并时。文中的 Python 接口已删，现行实现在 [Catalog.swift](../../native/modkit/Sources/PJDModKit/Catalog.swift)、[CatalogMerge.swift](../../native/modkit/Sources/PJDModKit/CatalogMerge.swift) 和 [PVList.swift](../../native/modkit/Sources/PJDModKit/PVList.swift) | [history/SONGS.md](../../PROJECT/catalog/history/SONGS.md) |
