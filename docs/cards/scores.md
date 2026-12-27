# 更多歌曲与成绩（scores）

**范围** 原生选曲与成绩记录路径、稳定身份与模式隔离、超过 300 槽的扩展记录库、备份恢复、跨组合升级，以及成绩与歌词共用的固定会话和联合回放。

## 现状

- **SongLimitPatch 1.1 与 SongIDPatch 1.0** [整合版](../../PROJECT/host/MAC_IOS.md#edan-1084)共用现有扩展库。四位源号进入稳定身份，三位运行号用于游戏索引。更改高刷设置不改变成绩规则指纹。

- **新增曲目**（旧大包，2026-12-26 起编不出）[MODS 构建](../../PROJECT/catalog/BUILD_EDAN.md) 用本次实际曲库生成成绩身份和解锁表，原版 GM 逐行回读。Apple 主线不依赖 Windows 母版报告。JP 自选与固定 Eden 使用不同的应用容器，相同歌曲仍按稳定身份、修订和模式计分。
- **全曲解锁** Apple ensemble 的事件 16 改用实际 EX 与 Extra Extreme 谱面生成的两张表，原生槽和扩展槽均按版次读取，不写通关。已核对原件、版次与 DSC。[ExPatch](../../PROJECT/scores/MAC_SESSION.md#全曲解锁)
- **原生链** JP 1.0.8 main 的 SHA-256、完整 build ID 和观察点原字节已核对。主结构按原样读写，Mac 实跑已看到 181 个初始化槽和独立的 144 条标准记录。[实测](../../PROJECT/scores/MAC_SESSION.md)
- **改写与链接** 原版和双曲不带观察点。Mac 仅成绩版 15 个，联合版另加 7 个歌词观察点。Apple 整合版另有一个难度可见性读取点，共 23 个，同时修正小于 1% 的选曲数字。[对象](../../PROJECT/host/MAC_ARM.md)
- **局部测试** Windows 本机 WSL 的 C 夹具：通用成绩库与扩展记录两套组件用 350 个自制身份等用例通过 ASan/UBSan。144 首阶段在真实曲库身份（221 个原曲号）上做合成成绩跨进程回读，223、299/300/301、304、360、365 条均通过；EXTENSION 和[旧计划](../../PROJECT/workspace/history/PLAN-WINDOWS.md) P6a 另写 351 条，SCORE_CATALOG 的表中没有这一行。[SCORES](../../PROJECT/scores/history/SCORES.md) · [SCORE_CATALOG](../../PROJECT/scores/history/SCORE_CATALOG.md)
- **局部测试** 联合回放在隔离 ARM64 模拟器里跑 22 个观察点、75,432 次分派和 332 份谱面的 20,089 次歌词（224 次长行），独立进程 221 + 144 回读通过。合成库 130 → 137、130 → 144 往返后旧 130 条负载不变，备份工具对 83、130、144 条合成库的检查、备份、恢复均通过。[JOINT](../../PROJECT/scores/history/JOINT.md) · [UPGRADE](../../PROJECT/scores/history/UPGRADE.md) · [EXTENSION_BACKUP](../../PROJECT/scores/history/EXTENSION_BACKUP.md) · [rebuild-144.log](../../private/probe/rebuild-144.log) · [latest.json](../../private/upgrade/latest.json)
- **Mac 本机回归** 已重算标准成绩规则、独立 C 曲目表和 22 项观察数据。Mac 原生扩展夹具、Unicorn 与合成库的写入、独立进程复读通过。[联合复验](../../PROJECT/scores/MAC_BINDING.md)
- **实际会话** 离线母版仍保持 scoreHook=false，签名 Apple 组合声明 jp108-records-v1。Mac 隔离新档在原游戏写入并复读非零达成率。iOS 合入同一固定会话，已在 iPad 上写入成绩，重开后还在（2026-12-24）。玩家存档未导入。[运行与复验](../../PROJECT/scores/MAC_SESSION.md)
- **设备端导入** 成绩仍按身份和谱面修订记录。导入时去掉了场景指令的谱面按原谱的 SHA-256 认，同一首歌放 3D、影片还是封面，成绩是同一份。EDAN 的三份存档已复制到“歌姬计划”，Dingzhen、Doatz 在设备上导入后曲号与 EDAN 相同，成绩已接上（2026-12-22）。“歌姬计划M”（1.0.9）的成绩规则指纹不同，加的歌从零记起，旧成绩库搬过去也认不出。2026-12-27 “歌姬计划M”在 iPad 上换成小 IPA，254 个旧槽没有换号，269 条扩展成绩键都在。
- **Eden 成绩** 设备端认出歌曲后，按原谱中 6、25、26、28、58、65 六种指令及其时刻的指纹逐谱核对。匹配且登记了旧修订的谱沿用该修订，其余谱用导入前原谱的 SHA-256。仅 Mac。

## 已定结论与规则

括号内标证据类型：静态观察、推测、运行验证（模拟或夹具）。未标的是设计约束或项目规则。

- 原生固定成绩区容量为 **300 个曲目记录**，步长 **`0x11F4` 字节**，主表在 1.0.8 从 `0x4d0e171c`、在 1.0.9 从 `0x4d0f18cc` 开始，查、分配、读档重挂三条路径一致。首字段是有符号 32 位 PV ID，负值被拒，`-1` 表示空槽，满 300 后分配返回空指针。（静态观察）[GAMEPLAY](../../PROJECT/scores/history/GAMEPLAY.md) · [EXTENSION](../../PROJECT/scores/history/EXTENSION.md)
- 入口均为 main RVA：`0x0C5A50` 查找并分配，`0x0C7100` 只查，`0x0C7F60` 注册且遇同号直接返回、不替换，`0x0C8F90` 保存时经 `savedata:/` 写固定大小 `0x15264C` 和 `0x2FCB8` 两份结构并调用 `nn::fs::Commit`，读档时枚举 300 条有效记录回注册树。容量与保存边界相互关联，不能只增大扫描上界。（静态观察）[GAMEPLAY](../../PROJECT/scores/history/GAMEPLAY.md)
- `0x0C7F60` 的直接调用，旧导出列 9 处，原始代码段实测 12 处（多出 `c9dbc`、`ca074`、`ca3bc`）。只改 `c5a50` 会漏掉内联的分配逻辑。（静态观察）[EXTENSION](../../PROJECT/scores/history/EXTENSION.md)
- 维持原生 300 槽布局和原曲身份：原曲成绩仍由游戏管理，不重写或扩展 `0x15264c` 原档长度；夹具中原 300 槽逐字节不变。（运行验证：夹具）[EXTENSION](../../PROJECT/scores/history/EXTENSION.md) · [SCORE_CATALOG](../../PROJECT/scores/history/SCORE_CATALOG.md)
- 新增曲只把目标寄存器改指向宿主记录池，改前确认目标是主数组内对齐的 `-1` 槽，并复制实际空记录的非零默认值；原 STR 与 BL 仍由 guest 执行。[EXTENSION](../../PROJECT/scores/history/EXTENSION.md)
- `pv_%03d` 推不出 PV 最大 999，`pv_weight` 补丁条目不能证明 300 首的选曲上限；已证实的负 ID 约束只适用于原生成绩路径。（静态观察）[GAMEPLAY](../../PROJECT/scores/history/GAMEPLAY.md)
- 扩展库表 `extension_jp108` 的主键是稳定歌曲身份、整曲谱面修订、规则指纹和模式。只存 `0x11f0` 字节负载（备份工具按 4592 字节 BLOB 检查），数字 PV 在载入时重新绑定。[EXTENSION](../../PROJECT/scores/history/EXTENSION.md) · [EXTENSION_BACKUP](../../PROJECT/scores/history/EXTENSION_BACKUP.md)
- 稳定身份用来源包 ID 加包内原 PV，例如 EdenClubMixPack 原 1369、EdenDarkPack 原 1272，试验号 900、901 只是运行号。整曲修订按全部难度、版次和 DSC SHA-256 重新计算。[EXTENSION](../../PROJECT/scores/history/EXTENSION.md) · [JOINT](../../PROJECT/scores/history/JOINT.md)
- 成绩规则身份只含绑定版本、模式、判定与记录布局，背景变更不会切到另一份成绩，完整产品规则指纹另存。夹具已验证改号与反序、移除后放回、谱面换版隔离、模式与规则不串档。（运行验证：夹具）[JOINT](../../PROJECT/scores/history/JOINT.md) · [SCORE_CATALOG](../../PROJECT/scores/history/SCORE_CATALOG.md)
- 标准、练习、自动演奏和谱面修订独立记分。隔离测试中的模式标识只用于防止成绩串档。[AGENTS](../../AGENTS.md)
- 产品只开标准会话（`judgment=unchanged`、`autoplay=false`），模式和规则是一次运行固定的参数，固定会话只用扩展记录组件。通用成绩组件 `features/song-limit/scores` 与它格式独立，键另含难度与版次，模式 0、1、2 为标准、练习、自动演奏，每键只存最近一次显式提交。[JOINT](../../PROJECT/scores/history/JOINT.md) · [EXTENSION](../../PROJECT/scores/history/EXTENSION.md) · [SCORES](../../PROJECT/scores/history/SCORES.md)
- 观察点共 22 处：成绩 15 个（事件 1–11 为登记前的 STR，12、13 为读档迭代，14 为主结构写入的返回项数，15 为 `nn::fs::Commit` 的结果），歌词 7 个。原版对照、仅成绩、联合三份离线改写是替代试验，不能串接。（静态观察）[EXTENSION](../../PROJECT/scores/history/EXTENSION.md) · [BASELINE](../../PROJECT/host/history/BASELINE.md) · [TRANSFER](../../PROJECT/workspace/history/TRANSFER.md)
- 成绩观察号为 18、歌词为 17，均小于 30，与 `77c6b875` 的内置号不冲突；上游版本更新必须重新查证。（静态观察）[JOINT](../../PROJECT/scores/history/JOINT.md) · [EXTENSION](../../PROJECT/scores/history/EXTENSION.md)
- 事件 14、15 在同一线程依次成功后，才把额外记录写入独立 SQLite 事务。侧档失败不回滚已提交的主档，失败回调须终止实验并保留诊断。[EXTENSION](../../PROJECT/scores/history/EXTENSION.md)
- `main` 身份，1.0.9：SHA-256 `a370a68b4700a63d943a316916eb41ddedea5f5382c5b04eb3f126a9b8614e52`，完整 build ID `179265bd41f7781dac979e77702011241b442ba1000000000000000000000000`。1.0.8：SHA-256 `fd61b057421968e121cbf22801f1898e6599daea1f50db10601be8e8bf5682ce`，完整 build ID `e2c90615267660a5a9d164454fdc99ca1c348268000000000000000000000000`。[EXTENSION](../../PROJECT/scores/history/EXTENSION.md)
- 固定会话 `pjd_eden_start_fixed` 要调用方独立实测三项：`main` 的 32 字节完整 build ID、ensemble `manifest.json` 的 SHA-256、联合版 `modules.o` 的 SHA-256，均为小写十六进制；任一不符就在注册回调和打开数据库前返回 −1。不要把头文件里的预期常量当实测值传回。（运行验证：夹具）[JOINT](../../PROJECT/scores/history/JOINT.md)
- 版本相符后还要歌词 17、成绩 18 两组观察点齐备才进入会话，成绩初始化失败会撤回歌词回调，`pjd_eden_stop` 只在所有回调停止后调用。这些步骤不在数据包内自动执行。[JOINT](../../PROJECT/scores/history/JOINT.md)
- `pjd_eden_catalog.h` 只含新增曲的运行号、稳定身份、修订，以及固定的 build ID、联合目标文件摘要、产品清单摘要和规则指纹。`bound.inc` 只供隔离模拟，业务代码不需要包含它；它与曲目绑定都禁止分发。[JOINT](../../PROJECT/scores/history/JOINT.md)
- **原生 300 槽全满的旧档拒绝自动迁移。** 找不到空位时 `c5a50` 直接返回空，STR 观察点不可达，验证只覆盖新档或有足够空位的实验档；原档只剩一个空位而原曲还要新建记录时也有耗尽风险（推测）。[EXTENSION](../../PROJECT/scores/history/EXTENSION.md)
- 不与原版用户共用存档，扩展组件不读取或迁移玩家现有存档；独立实验目录、当前产品目录和玩家已有存档互相分离。设备上存档写入应用数据容器。[EXTENSION](../../PROJECT/scores/history/EXTENSION.md) · [SCORES](../../PROJECT/scores/history/SCORES.md) · [A1](../../PROJECT/IOS_A1_INTEGRATION.md)
- **真实 PC 存档只做独立备份。** 原版 SEGA 与 MOD 版 EDEN 分目录保留（含迁移标记），经用户授权复制并核对 9 个文件，位于 `private/save-backups/`，不进入整合包、模拟夹具或默认存档；Mac 迁移只检查了路径和大小。没有导入，尚未实施跨平台转换或真实成绩导入。[A1 原稿](../../PROJECT/workspace/history/IOS_A1_INTEGRATION-WINDOWS.md) · [A1](../../PROJECT/IOS_A1_INTEGRATION.md) · [MACOS](../../PROJECT/workspace/MACOS.md)
- `score_backup` 只处理已关闭、WAL 已 checkpoint 的离线 `extension_jp108` 库：源旁有 `-wal`、`-shm` 或 `-journal` 即拒绝，输出只能是 `private/score-backup/` 下尚不存在的新文件，恢复也只生成新库。检查只证明结构与可读性，不证明身份语义稳定或得分正确。[EXTENSION_BACKUP](../../PROJECT/scores/history/EXTENSION_BACKUP.md)
- 升级时旧身份、修订或计分规则一变就明确失败，不自行迁移。合成记录跨过 300 只说明本机模型能容纳超过原槽数的记录，不能推出游戏内显示、结算、复合难度成绩语义、旧档迁移或跨文件断电一致性。[UPGRADE](../../PROJECT/scores/history/UPGRADE.md) · [SCORE_CATALOG](../../PROJECT/scores/history/SCORE_CATALOG.md)

## 未决项

- [ ] 跟踪原版曲从选曲、演奏、结算到 Commit 的成绩链，确认哪个调用读成绩、哪个只做初始化、哪个阶段提交最佳分；`0x0C96B0`、`0x0C9950` 的前置检查与写入状态需真机回归。（M3）
- [ ] 真实游戏中保存第 299、300、301 个不同内容键，并检查重启、旧档、扩展失败和标准、练习、自动演奏互不串分。（M5）
- [ ] 实际成绩显示、原版游戏重启、失败恢复与多线程时序；游戏在回调之外写记录时是否跨线程并发，`0x0C7F60` 的指针生命周期与并发索引访问的次序。（M5）
- [ ] 游戏内模式切换未检测，一首歌内部各难度的原始得分语义未独立解析。（M5）
- [ ] 镜像外指针的所有用途和每个负载字段的可迁移性未核实，不能承诺所有数据跨换号复用。（M5）
- [ ] 新档前三档分母已实测。全曲解锁后需用户核对两个极限难度的可选数、额外 44 张官方谱面的入口、开曲与进度保留。[曲数](../../PROJECT/catalog/MAC_COUNTS.md)（M5）
- [ ] 原生 300 槽全满的旧档只拒绝自动迁移；主存档与扩展库的跨文件断电一致性未证明，若接 SQLite 需同时处理 WAL、关闭/检查点和失败恢复。（M5）
- [ ] 未迁移玩家旧档，未做 PC 真实成绩转换。独立备份与游戏测试档保持分离。（跨里程碑）

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [song-limit](../../features/song-limit) · [chart-unlock](../../features/chart-unlock) |
| 代码 | [mac_session.py](../../pjdios/mac_session.py) · [chart_access.py](../../pjdios/chart_access.py) · [mac_records.py](../../pjdios/mac_records.py) · [score_hooks.py](../../pjdios/score_hooks.py) · [score_backup.py](../../pjdios/score_backup.py) · [binding.py](../../pjdios/binding.py) |
| 原生 | [scores/](../../features/song-limit/scores) · [extension/](../../features/song-limit/native) · [eden/](../../native/eden) |
| 测试 | [test_mac_records.py](../../tests/test_mac_records.py) · [test_score_hooks.py](../../tests/test_score_hooks.py) · [test_score_backup.py](../../tests/test_score_backup.py) · [scores/](../../tests/scores) · [extension/](../../tests/extension) · [score_catalog/](../../tests/score_catalog) · [upgrade/](../../tests/upgrade) · [binding/](../../tests/binding) |
| 证据 | [private/scores](../../private/scores) · [private/extension](../../private/extension) · [private/score-catalog](../../private/score-catalog) · [private/score-backup](../../private/score-backup) · [private/upgrade](../../private/upgrade) · [private/binding](../../private/binding) · [private/save-backups](../../private/save-backups) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 检查全曲解锁、Mac 真实新档、分槽、选曲显示和原生适配器接入时 | [MAC_SESSION.md](../../PROJECT/scores/MAC_SESSION.md) |
| 改动成绩观察点、记录池接线或扩展库键，查 15 个事件的 RVA、寄存器和提交顺序 | [history/EXTENSION.md](../../PROJECT/scores/history/EXTENSION.md) |
| 检查、备份或恢复扩展成绩库，确认备份工具的拒绝条件 | [history/EXTENSION_BACKUP.md](../../PROJECT/scores/history/EXTENSION_BACKUP.md) |
| 要在 Mac 复验 22 个观察点、合成扩展库和长歌词联合回放时 | [MAC_BINDING.md](../../PROJECT/scores/MAC_BINDING.md) |
| 追溯原生成绩链的地址、300 槽与保存结构，或对照 MikuMikuSwitchPlugin 等外部实现 | [history/GAMEPLAY.md](../../PROJECT/scores/history/GAMEPLAY.md) |
| 接入固定会话、核对三项版本值，或复跑成绩与歌词联合回放 | [history/JOINT.md](../../PROJECT/scores/history/JOINT.md) |
| 使用通用成绩组件接口（`pjd_open`、`pjd_put` 等）或重建 SQLite 3.55.0 依赖 | [history/SCORES.md](../../PROJECT/scores/history/SCORES.md) |
| 查 299/300/301 等记录边界的合成回归输入、各组合计数和结论边界 | [history/SCORE_CATALOG.md](../../PROJECT/scores/history/SCORE_CATALOG.md) |
| 换组合后核对旧成绩是否保留，复跑 130 → 144 往返升级 | [history/UPGRADE.md](../../PROJECT/scores/history/UPGRADE.md) |
