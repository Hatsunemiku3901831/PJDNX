# 曲库整合（catalog）

**范围** 固定整合流水线的主干：Eden 来源清点、逐曲准入、显式选择、编号分配、PV 库与选曲表合并、固定产物与回读、各组合实验，以及 Core 与 Module 的字段审计。谱面本身的兼容性见 [charts](charts.md)，媒体、另唱、歌词和衣装各有领域卡。

## 现状

- **四项功能 MOD** [构建清单](../../PROJECT/host/MAC_IOS.md#edan-1084)锁定成绩扩展、四位源曲号、衣装映射和高刷设置。JP 自选按需带入三套衣装，不依赖整套 Eden 曲库。

- **功能与内容分离** [一键构建](../../PROJECT/catalog/BUILD_EDAN.md) 默认从 JP 与可为空的 MODS 直接生成，原 Eden 144 首成为显式预设。单曲内容、选曲和原生表生成已通过。108.4 已[重建完整预设](../../PROJECT/catalog/BUILD_EDAN.md#1084-预设重建)，追加两包后完成 [255 首版签名和打包](../../PROJECT/host/MAC_IOS.md#1084-整合版交付)。
- **来源与审计** Windows 原机清点 16 个目录，共 451 条表记录、436 个不同 PV 号。逐曲原始审计和 Core/Module 字段审计已落盘到 `private/eden/`、`private/eligibility/`、`private/core/`。完整 Steam 曲包未随迁，本机暂时不能重跑这几步。级别：真实输入检查。[EDEN](../../PROJECT/catalog/history/EDEN.md) · [ELIGIBILITY](../../PROJECT/catalog/history/ELIGIBILITY.md) · [CORE](../../PROJECT/catalog/history/CORE.md) · [MACOS](../../PROJECT/workspace/MACOS.md)
- **固定组合** 主线逐级生成 baseline → single → selected → expanded（83 首）→ extended（139 首）→ modules（144 首）→ ensemble，eden、integrated 为旁支对照。144 首组合 GM 221→365，332 张谱、275,376 条 TARGET、8 张 Extra Extreme。ensemble 在 modules 上对 7 首原曲加入 91 行另唱声明与 10 个 OGG，共 919 个清单内文件、2,212,632,827 字节，[manifest.json](../../private/products/ensemble/MOD/manifest.json) 的 SHA-256 为 `a5064c0ed0504e514090f70a03c89330d2895b96534e838b9a61bd3e97cad206`。1.0.9 用同一份素材重做，Eden 144 预设的清单是 `a013d09bba6ef15ff557abf6f55a1250dbe379f5eb2f0563120f42e3f13bb863`，五套内容与 1.0.8 的逐个文件比过，只有五类文件不同，`manifest.json`、`plan.json`、`selection.json`、`verified.json` 随版本、输入摘要、曲号容量和成绩规则变化，`spr_db.bin` 改用 DLC 47024 的底表，其中四套在补丁目录多写一份。级别：离线改写。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- **回读与源件比对** Windows 阶段完成 [modules 回读](../../private/MOD/reports/modules-readback.json) 与 [ensemble 增量回读](../../private/MOD/reports/ensemble-readback.json)。[源件比对](../../private/probe/source-parity.json) 绕过 `ready/` 回到 Steam 原件：144 份封面内层与 252 条音轨相同，295 份 DSC 字节相同，6 份 Edit、21 份 X、9 份精灵背景、1 份歌词重编号按改动边界核对。级别：真实输入检查。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md) · [CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md)
- **macOS 复验** 迁移后用标准库核对 221 + 144 条 GM、332 张谱和 91 个 Core 字段；selected 与 modules 在内存回读，结果与迁移前报告一致。级别：真实输入检查。[MACOS](../../PROJECT/workspace/MACOS.md)
- **覆盖范围** 14 个曲包 182 条中进入测试 144 条，[38 条待处理](../../private/windows-report/remaining.tsv)，另见 Windows 阶段的[离线核对页](../../private/windows-report/index.html)和[试听页](../../private/windows-report/listen.html)。Mac 已从同一原生菜单读取新增歌曲。简体中文 Apple 组合增加三个资源路径，签名包共 922 个清单成员。GM 行数与各难度实际曲数见 [实测](../../PROJECT/catalog/MAC_COUNTS.md)。
- **内核** 歌曲包的检查、转制与合并由 Swift 内核 PJDModKit（[native/modkit](../../native/modkit)）完成，Mac 经 pjdmod 调用，Python 里对应的实现已删。五套真实输入的产物与基准逐字节相同，新生成的静态影片按帧数、时间戳和画面核对（2026-12-22）。

- **衣装包和资源包** 只有“歌姬计划”能导入，由同一个内核里 `Device` 开头的文件分类、转换和合层，Mac 的构建不经过它们。冻结用例里，产物与参考实现逐项相同，只有歌的包与改动前逐项相同，iPad 上也核对过（2026-12-23）。规格见 modules 卡的专题导读。
- **歌的影片、3D PV 和公共包** 也只在设备端，用同一个内核。导入时给影片换封装，把 3D 素材转好存进库；应用时决定每首放 3D、影片还是封面，3D 的合成单独一层。日版有哪些舞台、动作、特效，写在随应用带着的 `scenes.json` 里，由 `device-base` 生成。`pjdmod` 多了两个给检查用的命令：`device-movie` 给影片换封装，`device-chart` 去掉谱面里的场景指令。Mac 上的产物与参考实现逐项相同。2026-12-25 在 iPad 上用“歌姬计划M”更新 Doatz 并导入四个样本包和一个公共包，四层同挂后共 269 首。能收什么、放不了什么见 [media](media.md)。

## 已定结论与规则

标注：（静态观察）指对 `main` 程序的静态分析，（夹具）属运行验证，（推测）为推断。未标注的数字来自对真实文件或离线产物的核对。

- 历史实验从 `private/MOD/selection.json` 选择双曲对照，其余固定试验分别使用 `private/MOD/experiments/` 中的显式清单，按身份锁定 `ready/` 的内容。不要把临时目录扫描结果当作选择。不得靠忽略依赖、截断曲库、替换原歌曲或静默退回空组合通过验收。[AGENTS](../../AGENTS.md)
- 所有组合保留标准判定，不启用自动演奏或判定调整，`scoreHook=false`。原本体、全部 DLC 和 Mix Mode 的曲库与路径不删除、不替换。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)

### 流水线入口

阶段用途见 [WINDOWS](../../PROJECT/workspace/history/WINDOWS.md)，阶段与模块的对应按 [Windows.ps1](../../tools/Windows.ps1) 核对。这些都是 Windows 原机命令，macOS 上逐阶段的等价命令原文未说明。

| 步骤 | 入口 | 产出与要点 |
| --- | --- | --- |
| 来源清点 | `Audit` 中的 `pjdios.eden`、`pjdios.core_merge`；`private.eden.probe_art` 单独运行 | `private/eden/inventory.json`、`art.json`、`private/core/audit.json`。须有原始 Steam 目录 `PJD_MODS`。[EDEN](../../PROJECT/catalog/history/EDEN.md) · [CORE](../../PROJECT/catalog/history/CORE.md) |
| 准入 | `Audit` 中的 `pjdios.eligibility` | `private/eligibility/report.json` 与离线核对页。只做原始审计，不改游戏或选包。逐曲放行理由在 EXPERIMENTS 的“审核过的变换”，单一准入命令原文未说明。[ELIGIBILITY](../../PROJECT/catalog/history/ELIGIBILITY.md) |
| 显式选择 | `Sample`（`pjdios.eden_sample`）写 `selection.json`；`Prepare`（`pjdios.batch prepare`）、`Extended`（`pjdios.lab`）、`Modules`（`pjdios.module_trial`）写 `experiments/` 的 expanded、extended、modules；`pjdios.core_audio` 写 core-audio、integrated、ensemble | 同时制备 `private/MOD/ready/songs/<id>`（`a1-song-pack/1`）和 `ready/assets/`。清单逐包记 id、运行号和 lock。已有自选清单时 `Sample` 只写候选并报错。[WINDOWS](../../PROJECT/workspace/history/WINDOWS.md) |
| 合并与固定打包 | `pjdios.fixed` 的 `build`：`Sample` 出 baseline、single、selected，`Merge`（`batch build`）出 expanded，`Extended`、`Modules` 出 extended、modules；`core_audio` 在父产品上叠加 Core 另唱，得 eden、integrated、ensemble | `private/products/<组合>/MOD`。PV 库与 GM 表由 `songs.merge_catalog` 合并，GM 列表由固定包构建显式启用。失败不把部分曲目当作成功，每个发布目录单独替换。[SONGS](../../PROJECT/catalog/history/SONGS.md) · [WINDOWS](../../PROJECT/workspace/history/WINDOWS.md) |
| 回读 | `Readback` 中的 `pjdios.check_catalog <组合>`、`core_audio verify`、`pjdios.report` | `private/MOD/reports/<组合>-readback.json` 与 `.tsv`、`private/windows-report/`。macOS 可在内存调用 `check_catalog.analyze` 对照旧报告。[MACOS](../../PROJECT/workspace/MACOS.md) |
| 源件比对 | `Sources` 中的 `pjdios.provenance`、`pjdios.core_requirements` | `private/probe/source-parity.json`、`private/core-review/audit.json`。绕过 ready 回到 Steam 原件，本机缺原始目录。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md) · [CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md) |

- `pjdios.songs` 是双曲格式研究，独立于 `selection.json`，只写 `private/songs/probe.json`，不发布 ready、MOD 或 IPA。[SONGS](../../PROJECT/catalog/history/SONGS.md)
- **加新包** 普通歌曲按[一键构建](../../PROJECT/catalog/BUILD_EDAN.md)生成独立的固定清单，需求见 [A1](../../PROJECT/IOS_A1_INTEGRATION.md) §3。母版审计核对固定的 16 个包。现有号段登记在 [batch.py](../../pjdios/batch.py)（900–982）和 [lab.py](../../pjdios/lab.py)（extended 段）的显式映射里，Module 曲另见 [modules](modules.md)。运行号须避开 `reserved_ids` 保守预留的号（1.0.9 是 265 个，1.0.8 是 260 个），分配前还要查文件名以外的二进制引用、内部哨兵、跨包冲突和专用功能的 ID 假设。源素材更新后先跑 `Audit`，任何问题解决后都要重走完整检查。[ELIGIBILITY](../../PROJECT/catalog/history/ELIGIBILITY.md) · [SONGS](../../PROJECT/catalog/history/SONGS.md) · [CAPACITY](../../PROJECT/catalog/history/CAPACITY.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md) · [WINDOWS](../../PROJECT/workspace/history/WINDOWS.md)

### 产品目录

下表仅列历史实验，均为 `private/products/<组合>/MOD`，含 `romfs/` 覆盖差异、`catalog/songs.json`、`rules/active.json` 和全量 `manifest.json`，baseline 只有 2 个元数据文件和清单。新增曲数已含父组合。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md) · [WINDOWS](../../PROJECT/workspace/history/WINDOWS.md)

| 组合 | 选择清单 | 内容 |
| --- | --- | --- |
| baseline | 显式空选择 | 空覆盖对照，GM 221 |
| single | `selection.json` 的第一首 | 1369 → 900，GM 222 |
| selected | `selection.json` | 再加 1272 → 901，GM 223 |
| expanded | `experiments/expanded.json` | 83 首，900–982，GM 304 |
| eden | `experiments/core-audio.json`，父为 expanded | 加 2 条 Core 另唱 |
| extended | `experiments/extended.json` | 在 expanded 上再加 56 首逐项复核的曲目（838–894，861 留给 PV1299），139 首，GM 360 |
| integrated | `experiments/integrated.json`，父为 extended | 加 2 条 Core 另唱，不带 Module |
| modules | `experiments/modules.json`，另锁衣装资产 | 再加 5 首依赖三套衣装的歌（837、895–898），144 首，GM 365 |
| ensemble | `experiments/ensemble.json`，父为 modules | 7 首原曲加 10 个 Core 另唱。**历史固定组合**。[A1](../../PROJECT/IOS_A1_INTEGRATION.md) |
| xpack | `experiments/xpack.json` | Eden X 七首单独试验，GM 221→228。[X_PACK](../../PROJECT/media/history/X_PACK.md) |

- 每个目录是独立的完整组合，只挂载一种。不能把几个 romfs 平铺叠加，`ready/` 和 Windows 快照也不叠加到 `ensemble/MOD`。[WINDOWS](../../PROJECT/workspace/history/WINDOWS.md)
- Apple 目标使用的简中固定组合由 `.venv/bin/python -B -m pjdios.mac_product <baseline|selected|ensemble>` 生成并打印清单摘要。baseline 和 selected 只有 1.0.8 有，命令前面要写 `PJD_PACKAGE=v524288`，1.0.9 只能做 ensemble。selected 和 ensemble 在父组合上套用简中图集与字形，写到 `private/mac/products/<组合>/MOD`，baseline 没有新增曲，直接返回父组合。ensemble 的父组合先由 Eden 预设生成。[ensemble 清单](../../private/mac/products/ensemble/MOD/manifest.json)
- 不要手改产物或清单内摘要。新清单配旧产品时回读应拒绝。复建后以当次清单为准。[WINDOWS](../../PROJECT/workspace/history/WINDOWS.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- 计数口径：83 对应 expanded、eden，139 对应 extended、integrated，144 对应 modules、ensemble，不同组合的曲数不能相加。130 首是 Windows 早期阶段的组合（[PLAN-WINDOWS](../../PROJECT/workspace/history/PLAN-WINDOWS.md) P5、P8，旧选择与产物在 `private/history/ensemble130`），7 篇原文的组合表没有这一行。Core 另唱是原曲附加选项，不占新曲号。[ELIGIBILITY](../../PROJECT/catalog/history/ELIGIBILITY.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)

### 合并、编号与同号

- 同号不能凭 PC/DML 优先级或文件追加顺序决定覆盖；JP 读入已有条目时有 `.date` 比较、`.mdata.flag` 和字段补充逻辑（静态观察）。[EDEN](../../PROJECT/catalog/history/EDEN.md) · [CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)
- Core/Module 15 个同号 PV 全部有同字段不同值，冲突共 1117 项。JP 同号 179 条与各自来源都有冲突或歧义，不能整条覆盖；其中 174 条同标题、5 条仅标题片段相同，只是同曲候选（推测）。EDEN 另记 175 条精确归一化标题命中，两处口径原文未对齐。`merge_record` 只接受白名单新增和显式（旧值, 新值）变更。[CORE](../../PROJECT/catalog/history/CORE.md) · [EDEN](../../PROJECT/catalog/history/EDEN.md)
- 144 首的 PC 原号与 Core、Module 增强表无交集，无需覆盖整张增强表。保留的 Core 增量只有原曲 065、219、221、257、265、268、724 的 10 个另唱。[CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md)
- 普通 PV 读入从 0 枚举到 999（静态观察：`+0x4BA5F4`、`+0x4BA6C4` 为 `cmp x21,#0x3e8`）。源号 1369、1272 在域外，保留源号到运行号的固定映射，新编号限 1–999。[CAPACITY](../../PROJECT/catalog/history/CAPACITY.md) · [SONGS](../../PROJECT/catalog/history/SONGS.md)
- `merge_catalog` 按完整键字节序插入 `rom_switch/rom/pv_db.txt`，不能按十进制把 `2` 排在 `10` 前；保留原件前缀、注释、未知行、重键和换行，不重排原版非有序行。原 GM 221 条逐行保序。低号插入仅有自制夹具验证（夹具），900、901 实测保留完整原版前缀。[SONGS](../../PROJECT/catalog/history/SONGS.md) · [CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)
- 新增 GM 条目用 `ignore=0`，日期参照原表（selected 沿用 2009–2029 的样本模式），实际日期筛选和 `ignore` 的运行意义仍须回归。selected 没有 `pv_field.txt`、`pv_db_switch.txt` 覆盖，Mix Mode 的 `pv_db_switch.txt` 未改。[SONGS](../../PROJECT/catalog/history/SONGS.md) · [CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)
- GM 列表按 `data_list.length` 动态分配，表处理代码未见 300 条截断；原生成绩的分配、查找和读档重挂都认 300 个槽（均为静态观察）。可见曲数与可存成绩数分开验证。[CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)

### 谱面、依赖与审计

- 330 张谱面的头与声明不同：329 张为 `0x15122517` 对 `0x14050921`，1 张为 PV1172 Hard 的 `0x16030121` 对 `0x14050921`。保留原值，不修成统一头，细节归 [charts](charts.md)。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- `.length=0` 共 372 项，其中 278 项仍有编号槽位字段，一条都不按空值删除，也不虚构脚本；正数槽位须逐项存在。[ELIGIBILITY](../../PROJECT/catalog/history/ELIGIBILITY.md)
- 不执行 PC DLL。Core 的 `OldMan.dll`、`SaveDataMigrator.dll` 与 F2nd 的 `pv701.dll` 职责未证实。Module 的 `meta.json` 写明独立版不要与 Eden 同用、声称 `OldMan.dll` 却无 DLL、名为 No OPD 却交付 `osage_play_data/`，这三处矛盾和与 Core 的重号保持为阻断项。[EDEN](../../PROJECT/catalog/history/EDEN.md)
- PV 号和记录数含原曲补丁、版本差异和重号，不能据此统计可玩新曲。Core 大量采用本体或其他包的数据，“本包不存在”不能推断为缺失。[EDEN](../../PROJECT/catalog/history/EDEN.md) · [ELIGIBILITY](../../PROJECT/catalog/history/ELIGIBILITY.md)
- 原始审计按每种问题各计一次；严格检查只报每阶段首个错误，解决一个问题后可能出现其他阻塞。[ELIGIBILITY](../../PROJECT/catalog/history/ELIGIBILITY.md)

**边界** 封面、影片与 3D PV 见 [media](media.md)，另唱见 [audio](audio.md)，长歌词见 [lyrics](lyrics.md)，衣装见 [modules](modules.md)，成绩与更多歌曲见 [scores](scores.md)，宿主观察点见 [host](host.md)，环境与 Windows 流程见 [workspace](workspace.md)。

## 未决项

- [ ] 补齐完整重建所需的原始 Steam 曲包（`PJD_MODS`），才能在 Mac 上重跑清点、制备和源件比对。[MACOS](../../PROJECT/workspace/MACOS.md)（M2）
- [ ] 两包均已完整打入单 IPA，仍需用户在设备核对实际选曲、跨过 4,096 组边界的图集、独立 EX EXTRA 与成绩复读。[构建](../../PROJECT/host/MAC_IOS.md#255-首-mod-组合交付) · [新增 111 首曲号表](../../private/mac/sprite-capacity/layout/新增曲目.tsv)（M5）
- [ ] 真机记录选曲链：逻辑路径是否映射到同一份 `MOD/romfs`，GM 读取的成员与条数，各难度候选进入可见列表的理由；900/901 与原曲回归。[CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)（M4）
- [ ] `.ignore` 的语义、真实活动日期区间，以及版次与版本对可见性的作用。[CAPACITY](../../PROJECT/catalog/history/CAPACITY.md)（M4）
- [ ] 用完全自制的 299/300/301 曲夹具分别测菜单与成绩；144 首的真实菜单可见性、Extra Extreme 可选条件和重试。[CAPACITY](../../PROJECT/catalog/history/CAPACITY.md) · [CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md)（M5）
- [ ] 1575 缺 `movie_pv_type`、827 的预播放字段、28 首带 `mdata.flag` 是否属 PC 专属需求未证实；PV1003 Easy 两次长度声明的 PC 优先关系待验。[CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)（M5）
- [ ] 长行跨缓冲显示和超原生容量的成绩保存依赖两个宿主适配器，纯数据不能代替，见 [lyrics](lyrics.md)、[scores](scores.md)。[CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md)（M5）
- [x] ensemble（EDAN）已在指定 iPad 上[安装、挂载并演奏](../../PROJECT/host/MAC_IOS.md#1085-真机演奏采样)（2026-12-17）。2026-12-24 起不再装 iPad。（M5）
- [ ] 38 首待处理，含 PV1194 两个谱面各 12 条 TARGET 在 PV_END 之后，PV1299 缺 `pv_1299_sekai.ogg` 并占 861。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md) · [ELIGIBILITY](../../PROJECT/catalog/history/ELIGIBILITY.md)（M6）
- [ ] Core 同号增强未纳入：15 个 Core/Module 同号和 179 条 JP 同号须逐字段审定；PV001 的 `song_name_ro`（Koi wa Sensou）只是可隔离的罗马字别名候选。[CORE](../../PROJECT/catalog/history/CORE.md)（M6）
- [ ] Core 依赖 6 项未在 JP 索引找到：PV032 另唱 OGG 与 encore DSC、PV213 与 PV265 的 `pv_expression`、PV272 与 PV617 另唱 OGG；另 1131 项同路径候选未逐文件重哈希。[CORE](../../PROJECT/catalog/history/CORE.md)（M6）
- [ ] 三个 DLL 的职责、存档迁移格式和 Module 的三处矛盾未解决。[EDEN](../../PROJECT/catalog/history/EDEN.md)（M6）
- [ ] PV1308 的 LUK 10454、PV1277 与 PV1598 的 RIN 10451 只保留 `pv_costume`，未登记衣装，不以默认角色代替。[CORE_REQUIREMENTS](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md)（M6）
- [ ] Mac 打包的组合仍用静态封面，要不要换成原 PV 等用户定，见 [media](media.md)。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)（M6）

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [song-id](../../features/song-id) |
| 功能与预设 | [features.py](../../pjdios/features.py) · [features.json](../../profiles/0100F3100DA46000/features.json) · [eden_preset.py](../../pjdios/eden_preset.py) · [eden144.tsv](../../profiles/0100F3100DA46000/eden144.tsv) · [test_features.py](../../tests/test_features.py) |
| 代码 | [edan_mods.py](../../pjdios/edan_mods.py) · [device.py](../../pjdios/device.py) · [song_import.py](../../pjdios/song_import.py) · [import_fields.py](../../pjdios/import_fields.py) · [mac_product.py](../../pjdios/mac_product.py) · [eden.py](../../pjdios/eden.py) · [eligibility.py](../../pjdios/eligibility.py) · [eden_sample.py](../../pjdios/eden_sample.py) · [fixed.py](../../pjdios/fixed.py) · [lab.py](../../pjdios/lab.py) · [batch.py](../../pjdios/batch.py) · [adaptations.py](../../pjdios/adaptations.py) · [reviewed.py](../../pjdios/reviewed.py) · [check_catalog.py](../../pjdios/check_catalog.py) · [provenance.py](../../pjdios/provenance.py) · [core_merge.py](../../pjdios/core_merge.py) · [core_requirements.py](../../pjdios/core_requirements.py) · [report.py](../../pjdios/report.py) · [songs/](../../pjdios/songs) · [modkit.py](../../pjdios/modkit.py) · [modkit/](../../native/modkit) |
| 测试 | [test_eden.py](../../tests/test_eden.py) · [test_eligibility.py](../../tests/test_eligibility.py) · [test_fixed.py](../../tests/test_fixed.py) · [test_readback.py](../../tests/test_readback.py) · [test_parity.py](../../tests/test_parity.py) · [test_core_merge.py](../../tests/test_core_merge.py) · [test_windows_integration.py](../../tests/test_windows_integration.py) · [report.cjs](../../tests/report.cjs) · [test_modkit.py](../../tests/test_modkit.py) |
| 配置 | [reviewed.tsv](../../profiles/0100F3100DA46000/reviewed.tsv) · [held-songs.tsv](../../profiles/0100F3100DA46000/held-songs.tsv) |
| 工具 | [catalog.html](../../tools/catalog.html) · [build_edan.py](../../tools/build_edan.py) · [compare_content.py](../../tools/compare_content.py) · [check_parity.py](../../tools/check_parity.py) · [dump_tables.py](../../tools/dump_tables.py) |
| 证据 | [Mac 计数](../../private/mac/counts) · [简中固定组合](../../private/mac/products) · [private/MOD](../../private/MOD) · [private/products](../../private/products) · [private/eden](../../private/eden) · [private/eligibility](../../private/eligibility) · [private/core](../../private/core) · [private/core-review](../../private/core-review) · [private/adapted](../../private/adapted) · [private/songs](../../private/songs) · [private/probe](../../private/probe) · [private/windows-report](../../private/windows-report) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 在 Mac 上把 MODS 中的新歌曲加入 EDAN 并签名时 | [BUILD_EDAN.md](../../PROJECT/catalog/BUILD_EDAN.md) |
| 要区分 GM 条数和实际各难度菜单数、查双曲排序或 DLC 的范围 | [MAC_COUNTS.md](../../PROJECT/catalog/MAC_COUNTS.md) |
| 改编号分配、GM 列表格式，或排查“已解析却不可见”时：JP 1.0.8 选曲路径、0–999 枚举和 300 成绩槽的静态地址 | [history/CAPACITY.md](../../PROJECT/catalog/history/CAPACITY.md) |
| 处理 Core/Module 同号字段、JP 同号 179 条，或调用 `merge_record`、`compare_fields` 时 | [history/CORE.md](../../PROJECT/catalog/history/CORE.md) |
| 判断 144 首对 Core 的实际依赖（音效、试听、动作、衣装缺件），或复跑 `Sources` 时 | [history/CORE_REQUIREMENTS.md](../../PROJECT/catalog/history/CORE_REQUIREMENTS.md) |
| 重新清点 16 个目录，核对上游版本与许可、PV 冲突来源或图集结构时。“首轮普通模式样本”一节是早期候选，现行双曲为 1369 → 900、1272 → 901 | [history/EDEN.md](../../PROJECT/catalog/history/EDEN.md) |
| 解读原始审计的各类计数、`.length=0` 处理，或查 PV1299、PV1194 时 | [history/ELIGIBILITY.md](../../PROJECT/catalog/history/ELIGIBILITY.md) |
| 查各组合计数、号段与逐曲变换理由、14 个曲包的测试与待处理数，或源件比对结果时 | [history/EXPERIMENTS.md](../../PROJECT/catalog/history/EXPERIMENTS.md) |
| 改 `extract_song`、`merge_catalog`、GM 列表合并接口，或复跑双曲格式实验 `pjdios.songs` 时 | [history/SONGS.md](../../PROJECT/catalog/history/SONGS.md) |
