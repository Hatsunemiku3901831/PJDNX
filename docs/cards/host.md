# 宿主与上游（host）

**范围** 上游 NXNative 的基线与差异、日版游戏配置、ARM64 离线改写与嵌入对象、镜像与覆盖层读取、宿主改动，以及 Apple 构建、签名、安装和真机启动。着色器见 [graphics](graphics.md)，成绩与歌词适配器本身见 [scores](scores.md) 和 [lyrics](lyrics.md)。

## 现状

- 【静】`tools/build_app.py` 为每个版本编译一个不含游戏文件和密钥的小 IPA。构建入口见 [Harness](../../Harness.md#首次构建)。
- 【静】“歌姬计划M”使用 1.0.9，默认标识 `local.pjdios.jp109.diva`。另一应用“歌姬计划”使用 1.0.8，默认标识 `local.pjdios.jp108.diva`。Mac 版标识是 `local.pjdios.jp109.mac`，内置管理器是 `local.pjdios.jp109.mac.manager`。同一应用保留原标识并原位更新，保留存档、成绩和 MOD 库，首次启动按提示导入游戏、重新整理并应用更改。两版可并存。
- 【实，仅 Mac】移除旧构建开关前后，1.0.9 都到达选曲页。8 首导入曲、4 个覆盖层、各模块观察点记录一致。两版离线改写均与原登记一致。下面 2026-12-29 以前的 iPad 记录来自清理前的版本。
- **触控** iOS 宿主使用中文齿轮菜单和可编辑的 PS 对称按键，继续由 GameController 处理外设。2026-12-20 起双摇杆不绘制，左右半屏中按键以外的落点即为对应摇杆的中心。已通过 iOS 编译、夹具和回归，并签名原位装到 iPad，三份存档装前装后一致。2026-12-29 在 iPad 上用触控打过一首导入的 3D 歌，用户没看出和以前不同。多指、星形音符滑动和编辑页仍待核对。[操作与接线](../../PROJECT/host/TOUCH_LAYOUT.md)
- **键盘** 构建时校验并编入键位表，核验时比对可执行文件内的摘要。【静】Mac 和 iPad 共用默认键位、双滑和松键规则。iPad 齿轮菜单里的“键盘键位”随改随用，保存在本机偏好 `EDAN.Keys.v1`。两端共用 29 个功能、74 个可选键和改键规则。四键组合显示为 □△×○，默认用空格同时按下十字键 ↑↓←→，按住期间不受其他键打断。Q、E、U、O 分别对应 L1、R1、L2、R2。I、J、K、L 分别对应 △、□、×、○，回车也对应 ○。P 是右摇杆向右。左摇杆四个方向、右摇杆的上下左和四种三键组合默认留空。新按下任意一个面键会打断当前按住的三键组合，需松开组合快捷键再按。自定义键位保留原样。Mac 在管理器的“设置”里选“键位”，下次启动游戏时生效。自定义映射保存在 `settings.json` 的 `keys` 中，按功能名列键名。[键位与接线](../../PROJECT/host/KEYBOARD.md)
- **键盘实测** 【实，iPad】2026-12-30 用户确认改键、普通按键、三键和旧版四面键触发正常。随后加入单键打断规则并原位盖装，键盘接入成功，两份存档和 270 行成绩库与装前逐字节一致。【实，仅 Mac】原生测试通过打断、松开和重新触发。iPad 上四向同按和三键打断后的音符判定仍待验证。【实，仅 Mac，离线实验】四键还发面键的那一版里，按着组合再单按其中一个键，游戏看不到新的一下，那一枚判不中。【推】三键组合现在仍发面键，会一样。让四键走游戏原生的四个方案在本机 `local/memory/chord/PLANS.md`，还没做。
- **仓内运行层** 现行 Apple 主线使用 [native/runtime](../../native/runtime)，含工具、原件摘要和本地改动记录。来源为 703b16ba，Windows 77c6b875 只作历史回读。见[集成与实测](../../PROJECT/host/NXNATIVE_IMPORT.md)及[迁移时的基线复核](../../PROJECT/host/MAC_BASELINE.md)。
- **Mac 应用** 【静】[打包工具](../../pjdios/mac_app.py) 把 [SwiftUI 管理器](../../native/apple/devmods/manager/) 和 `pjdmod` 放在游戏的 `Contents/Helpers/`。随包带五个改写模块及各四张表、五张图形表和 Mac 着色器镜像，两处许可与 iPad 同源。由内向外临时签名，核名单、来源、160,000,000 字节上限、本机路径、签名、架构、最低系统及应用信息后才替换旧版。应用旁的来源摘要另计 Mac 适配器和内核源码。
- **Mac 管理器** 【静】按住 Option 打开应用可直达管理器，游戏已在运行时由再次打开事件检查 Option，也可从游戏菜单打开。配置、导入、应用更改、开始游戏是窗口底部的文字按钮，标题栏只留搜索。补 DLC 停在半途时 MOD 页停用，点“开始游戏”收完尾才恢复。资源包按原次序显示时，拖动名字左侧的三条横线调序。导入中关主窗口会询问是否退出，选“继续做”保留进度。关掉主窗口会一起关掉设置并退出。拖文件经过窗口时四周出现边框，松手就收下。游戏开着时不能换数据位置，数据盘读不到时也一样。换数据位置时核对两份存档的最后游玩时间，管理器每 0.2 秒读取拷贝进度。两边通过系统互相启动，管理器按游戏开关通知更新主按钮。[共享管理逻辑](../../native/modkit/Sources/PJDManage/) 中，[Session](../../native/modkit/Sources/PJDManage/Session.swift) 负责单开、锁与保留挂载层，`Relocate` 管 APFS 数据迁移，[Preferences](../../native/modkit/Sources/PJDManage/Preferences.swift) 和 `KeyMap` 管设置和改键。拖放、菜单与右键命令由管理器接收，`ModList`、`Notes`、`Edits` 管搜索排序、备注和撤销，`Profiles` 保存各套配置并复用完整的层。导入 PC 的 mods 目录与 iPad 共用[收件规则](catalog.md#导入)。
- **Mac 1.0.9 回迁复测** 【实，仅 Mac】2026-12-29 在 M1 Pro、macOS 26.7.4 的窗口中，核对回迁到默认目录前后的普通存档和扩展成绩库，三份摘要相同。补回 1 号 DLC 后，管理器显示 27 份 DLC，游戏挂载四层，选曲页原 EX 成绩保留。整库回迁先用同卷副本，另外用 3.15 GB 自制文件跨 APFS 卷测试进度和内容。没有验证整库跨卷复制或 iPad 整份迁移。
- **Mac 设置** 【静】管理器的“设置”分通用、键位、数据三页。通用页有全屏启动、截图位置、全屏时把屏幕切到 120 Hz、MetalFX 放大、音游和 3D PV 的帧率、左上角性能数据，下次开游戏生效。都存进 `~/Library/Application Support/<游戏标识>/settings.json`，字段是 `fullscreen`、`screenshots`、`display120`、`metalfx`、`gameHz`、`stageHz`、`overlay`、`overlayItems`、`keys`，和默认一样的不写。开游戏时先核格式，写坏了就弹出文件位置和原因，不开游戏，返回 3。
- **Mac 1.0.9 验收** 【实，仅 Mac】2026-12-30 验过两轮，结论都是不过。0.3.6 照当时的样子发布了，第二轮查出的四条没修，见未决项。管理器底部按钮和配置菜单只做过离屏检查，真窗口仍待核对配置切换、四个按钮和底栏拖放。旧版窗口里的《ネコミミスイッチ》175 秒停顿 11 次，超过每首 3 次的验收上限，没有复量。窗口和全屏帧率、键盘双滑、截图、存档失败提示、合盖、切换耳机及 iPad 整库迁移仍待复测。本机记录见 `local/memory/macport/reports/WA2.md`。
- **小 IPA 自查** 构建逐项核对 35 个文件的固定名单和 120,000,000 字节的总上限。开发签名包另含签名清单与描述文件。未签名包逐文件查找 `/Users/`，发现就停止。构建按 [ios.py](../../pjdios/ios.py) 的 `LICENSES` 顺序拼接 14 项许可及[补充声明](../../native/apple/NOTICES.txt)，libarchive 那一项另带[源文件里的两家声明](../../native/modkit/Vendor/CArchive/NOTICES)，回读 `dm/licenses.txt` 核对原文。“游戏内容”页末尾可查看第三方许可（只在模拟器上看过）。链接时只去调试记录，本机路径全在那里。函数名留着，崩溃行里的函数名可以直接看。
- **MOD 管理与收件** 【静】[ModModel](../../native/modkit/Sources/PJDManage/ModModel.swift) 管理包列表、导入和应用进度，[Intake](../../native/modkit/Sources/PJDManage/Intake.swift) 管收件分流与打开时清理。iPad 的游戏内容、MOD、收件各有一条队列。
- **游戏内容** 【静】iPad 的清单、勾选、导入、收尾、检查和删除由 [GameModel](../../native/modkit/Sources/PJDManage/GameModel.swift) 管理。[ManageHost](../../native/modkit/Sources/PJDManage/ManageHost.swift) 由 [iPad 宿主](../../native/apple/devmods/ios/PJDGameManager.swift) 提供队列、长任务和当前挂载层等。可用空间取普通空闲和含可清除空闲的较大值。
- **从数据目录启动** 应用不带游戏文件。启动时内核的 DeviceBoot 看 Documents/游戏内容/ 里装了哪些镜像、底是不是现在这份、几层是不是完整，给出要设的环境变量，只比大小和几处摘要。没有本体、镜像不对、底要重做，都不启动游戏，进“游戏内容”页。2026-12-27 在 iPad 上，什么都没导时 0.01 秒进“游戏内容”页，导齐以后 0.09 秒启动。2026-12-29 盖装新内核后底要重做，停在“正在准备…”，3.0 秒做完，重开就能玩。镜像坏了的情形仅 Mac。
- **小 IPA 真机** 2026-12-27 在 iPad 上把“歌姬计划M”换成小 IPA（109.6，99 MiB），装前装后的存档和成绩库相同。用户自己的 1.0.9 XCI 在设备上一边导一边删，28 份镜像共 41.94 GB 用时 96.3 秒，做底 31.6 秒，全量核对 26.3 秒，导入、做底、合层的内存峰值是 53、83、193 MiB。重开后四层同挂，125 首歌、27 份 DLC，启动核对 0.1 秒。两首 EX 打到结算，《Leia》的 PV 看完，画面和声音正常，游戏进程峰值 1338 MiB，热状态最高 2，没有报错。导入的歌这次只看了列表和封面，没进去打；2026-12-28 在 Mac 上用新内核照这套曲库从头重导，3D PV、影片、导入的衣装和加载画面都看过，游戏进程峰值 1335 MB。2026-12-29 盖装了和 Mac 版共用的新内核，第一次打开重做一次底，3.0 秒，层和成绩原样。停用启用、应用进度、分享收件、PC 的 mods 目录、开着游戏删 DLC、从解开的文件夹补回来都对，导入的 3D PV 歌用触控打过，游戏进程峰值 1231 MiB，没有报错。从 XCI 补一份、外接盘和中途拔盘、导到一半划掉再续、Eden 的歌、iPhone 还没有在真机上试过。
- **官方影片** 官方歌曲自带的影片以前放几帧就停，现在能放到结尾，两版共用这处修复。2026-12-24 在 iPad 上核对“歌姬计划M”，《Catch the Wave》六人背景正常，《Leia》切后台再回来能继续播放到结尾，字幕同步。片头完整播放在 Mac 上验证。改了两处，缺一不可：宿主给 H.264 的输出槽从 16 个减到 4 个，结尾的空输出补上时间戳。导入歌曲的 VP9 影片装在 WebM 里，这两处因此改成不分编码，又加了一处：文件是 WebM 就把容器类型改对，不改的话一打开影片就闪退。2026-12-25 在 iPad 上核对了《破坏少女》的 1080p60 VP9，切后台再回来能继续播完。

## 已定结论与规则

**版本与来源**

- 规则：路径与上游位置统一由 [common.py](../../pjdios/common.py) 解析，归 [workspace](workspace.md)。导入、基础数据和覆盖层归 [catalog](catalog.md)。[AGENTS](../../AGENTS.md)
- 规则：目标为 JP `0100F3100DA46000` 两版，v1.0.9（v589824）加 27 份 DLC 是默认，另一版是 v1.0.8（v524288）加 20 份 DLC。构建时只读本地已有明文，Mac 和 iOS 应用都由用户选择自己的包导入。DLC 镜像号为真实 ID 减去 `0100F3100DA47000`，1.0.8 是 1–13、16–20、23、24，1.0.9 多出 14、15、33–37。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 规则：历史基线固定为 `77c6b875b1cc80837d0b0037dfac2903ef96f58a`。迁移时本机 HEAD 为 `703b16ba735652f06755226043f0536a67afbe63`。当前运行层只从仓内 native/runtime 加载，不能为通过检查改基线。[MACOS](../../PROJECT/workspace/MACOS.md) · [AGENTS](../../AGENTS.md)
- 当前 Apple 入口直接调用仓内 dm 下的工具、宿主及工程模板。历史 NSP 调查脚本和旧 Apple 套件不参与当前构建。[首次使用](../../Harness.md#首次构建)
- 静态观察：`game.py`、`hle_svc.c` 的内存上限，`sdk_patches.py` 的小 alias 分配，`hle_fs.c` 的容量兜底，以及加载器、宿主模块和 Metal 命令的变动已逐项分析。[基线差异](../../PROJECT/host/MAC_BASELINE.md)
- 规则：NXNative 主许可 MIT，Copyright (c) 2026 seedds，复用时保留上游 LICENSE 和第三方许可清单。Unicorn 2.1.4 按 GPL-2.0 只作本机试验，未复制示例，也未打进组合。[BASELINE](../../PROJECT/host/history/BASELINE.md) · [ARM_REPLAY](../../PROJECT/host/history/ARM_REPLAY.md)
- 规则：仅采用本项目核验过的日版映像、地址和资源，1.0.9 和 1.0.8 各用自己的一份，不混用。美版案例不能证明日版真机效果。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 静态观察：Core 的 OldMan.dll 和 SaveDataMigrator.dll 均为 PE32+ AMD64，只做过静态资源检查，没有运行。资源检查不说明函数语义或迁移规则。[BASELINE](../../PROJECT/host/history/BASELINE.md)

**配置与改写**

- 【实，仅 Mac】[pv-range](../../features/pv-range) 在两版各等长改写五条指令，支持运行号到 4095，不新增门号。1.0.9 无窗口时打过 1000、2500、4095 号，真窗口里翻过 3001 首、试听过 4095 号，1.0.8 仅编译。见本机 `local/memory/songcap/cards/S1.md`、`local/memory/songcap/reports/S6.md`。
- 静态观察：[game.tsv](../../profiles/v524288/0100F3100DA46000/game.tsv) 绑定 NPDM、显示版本和 build ID。模块顺序取自 profile_guess，文件注明未经设备验证。rtld 只保留输入校验，由宿主接管动态链接。main BSS 3,184,650,536 B，前置跳转区偏移 −32 MiB。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 推测：配置中的内存分区来自上游静态推断，game.tsv 标为暂定。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 静态观察：subsdk2 与 sdk 原件哈希相同，仍按两个角色分别改写，各有 5 处上游指令替换，原字节和结果已独立核对。没有 DIVA 行为补丁。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 静态观察：`private/nx/embed/modules.o` 是 arm64 iOS 可重定位目标文件，59,770,704 B。已回读 Mach-O 头、平台和每个角色的 x0/img/x1 共 15 段，按 16 KiB 对齐核对内容与补零。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 静态观察：另有两份隔离的目标文件。`private/extension/rewrite/modules.o` 带 15 个成绩观察点，`private/lyric-hooks/combined/rewrite/modules.o` 带 15 个成绩与 7 个歌词观察点，后者用于联合测试的来源核验。三份都由 Windows NDK Clang 生成。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 运行验证（模拟）：每处只映射 4 字节入口和 44 字节观察段，用合成线程页、栈、数据、寄存器和单条 RET 充当回调。结果只验证单条回放和参数协议，没有执行游戏函数或包内程序。C 回调的真实行为见 [scores](scores.md) 与 [lyrics](lyrics.md)。[ARM_REPLAY](../../PROJECT/host/history/ARM_REPLAY.md)
- 【静】[stage-rate](../../features/stage-rate) 占观察门 16。两端取音游与 3D PV 设置的较小值，只有结果为 60 才设 `PJD_STAGE_HZ=60` 并挂回调。启动和主菜单背景初始化保留原速，进入 3D 场景后由[四个写入点](../../PROJECT/host/MAC_ARM.md#3d-pv-隔帧渲染)控制重、轻两档在掌机和主机模式的半速位。120/60 强制隔帧，沿用官方混合，60/60 禁止再次减半。默认 120/120 不挂回调，保留官方负载策略。iPad 在齿轮菜单的“MOD 管理 → 帧率”里选，存在偏好 `PJDGameHz`、`PJDStageHz`。Mac 在管理器的“设置 → 通用”里选。都是重启游戏生效。屏幕只有 60 Hz 或开着低电量模式时，选 120/60 会让 3D 降到 30，两项都留 120。

**镜像与覆盖读取**

- 【静】镜像由内核写入，格式与核对规则见 [catalog](catalog.md)。Mac 和设备都由 `game-boot` 判断数据目录。`empty`、`broken`、`prepare` 分别要求导入、修复、重新整理。只有 `ready` 启动。镜像和底层覆盖就绪后才按计划挂载 MOD。

- 运行验证（夹具）：原库与 MOD 同路径时只返回覆盖内容，合并目录里重名只列一次。覆盖缺席时回退镜像，字节与独立提取文件一致。独立 DLC 挂载没有共享覆盖层，不能据此推断所有 DLC 路径。[VFS](../../PROJECT/host/history/VFS.md)
- 规则：索引通过只验证容器结构与记录边界，损坏标志为 0 不能证明镜像各字节、游戏数据和来源完整。显式物理路径通过也不代表已验证原游戏的逻辑目录搜索顺序。[VFS](../../PROJECT/host/history/VFS.md)
- 静态观察：上游 `dir_snapshot` 只在镜像有同名父目录时才为去重创建 `snap_sorted`。只在覆盖层存在的目录（如 `/rom_switch/rom/osage_play_data`）要查实际 `snap` 中的精确名称。旧夹具在所有目录调用 `snap_has_name`，曾在 144 首重建时误报缺件；真实挂载始终读得到这七份文件。[VFS](../../PROJECT/host/history/VFS.md)
- 运行验证（夹具）：144 首视图中，原镜像 13,081 个文件加 MOD 917 个、扣除 15 个同名，恰好得到 13,983。`catalog/songs.json` 和 `rules/active.json` 两个宿主文件不计入 917。重建前后两次遍历的 `read.tsv` SHA-256 均为 `28e973eee1c35f73c9edcff4e725b60e2551fbe82c8ee446549a60767cdcbea1`。[VFS](../../PROJECT/host/history/VFS.md)

**Apple 构建与真机**

- 规则：应用里没有游戏内容，宿主挂用户在设备上导入的镜像和内核做的底，另挂设备端合成的资源层、衣装层、场景层和歌曲层，来源只有用户在设备上导入的包，启动时核对每层的清单摘要和文件大小，有一层不通过就四层都不挂，只用装着的镜像和底。目录由 `PJD_DEVICE_RESOURCES`、`PJD_DEVICE_COSTUMES`、`PJD_DEVICE_SCENES`、`PJD_DEVICE_LAYER` 传给宿主。数据目录布局见 [catalog](catalog.md#数据目录和镜像)。iOS 两个应用各有独立容器，同一版用同一前缀，两版的前缀不同，不覆盖其他版本的安装或用户存档。[APPLE](../../PROJECT/host/history/APPLE.md)
- 【静】[无窗口测试](../../Harness.md#日常检查)直接运行 [build_mac.py](../../tools/build_mac.py) 编译的应用。[Mac 入口](../../native/apple/devmods/mac/PJDMain.m) 从 `~/Library/Application Support/<游戏标识>/` 的 `location` 读取数据路径，默认用其下的 `Data/`。`mac_run run` 把 `--home` 作为固定目录传给 `PJD_HOME`，禁网、无声。包内 `pjdmod game-boot` 给出启动计划，需要转管理器时测试进程提示并返回 3。启动输出在命令打印的目录里，游戏日志在数据目录的 `Documents/log.txt`，上次留在 `log.prev.txt`。
- 【静】[菜单](../../native/apple/devmods/mac/PJDShell.m) 控制本局静音和切走暂停，默认切走暂停并停声。截图写入 `DM_ALBUM_DIR`。存档写失败时主线程异步提示，无窗口时只记日志。MetalFX 放大默认关，在管理器中更改后下局生效。
- 【静】Mac 左上角的[性能数据](../../native/apple/devmods/mac/PJDOverlay.m)默认关，在管理器“通用”页打开，可选帧数、内存、CPU、GPU，每秒更新一次，下局生效。`settings.json` 的 `overlay` 和 `overlayItems` 由 Mac 入口转成 `PJD_OVERLAY`。这行字是盖在画面上的视图，游戏内截图里没有。【实，仅 Mac、仅无窗口】帧数取运行层送显的次数，内存取 `phys_footprint`，CPU 取 `getrusage`，与游戏日志和 `top` 相符。GPU 取 IO 注册表里本进程的 `accumulatedGPUTime`，键名没有公开文档。标题画面读 42%，同时整机的 `Device Utilization %` 是 34%，另用小程序压满 GPU 时两个都是 100%。`task_info` 的 GPU 时间在 Mac 上总是 0，日志里的 `GPU 0.0 ms/s` 不能当依据。真窗口和全屏里的样子、对延迟的影响都没有测。
- 【静】Mac [开局加锁](../../native/apple/devmods/mac/PJDSession.m)时先拿固定处的 `library.lock`，再拿数据目录的 `Documents/save.lock`，两把锁都不等待。弹框前放开两把锁，选“照开”后重新拿锁、重算启动计划。换日志时清掉固定处的 `events.ndjson`，运行层在这里写本局开始和结束事件。游戏把包号、数据目录和挂载层号写到固定处的 `running.json` 后放开库锁，存档锁留到退出。只有存档锁被占用时，这份记录才代表当前一局。
- iOS 开发签名使用自己的团队和与应用标识匹配的描述文件。选项见 [workspace](workspace.md)。编译、签名、真机启动和游戏内验证分别记录。
- 规则：构建不请求 `increased-memory-limit`，签名核验拒绝带该授权的应用。描述文件可以保留这项能力。这台 iPad 的单进程上限为 5 GiB，启动余量只比 4.81 GB 的切换线高 0.18 GB。若系统下调默认上限，使启动余量低于切换线，游戏内存将改用磁盘文件。这条路径在 DIVA 上尚未经过真机验证。
- 真机只测设备端导入的应用。Documents/log.txt 中 PJDIOS open 记录实际读取，PJDIOS: attached 只说明注册了观察点。
- 规则：原生 300 槽已满的旧档不支持，禁止迁入。不要把测试组合当成完整 Eden 或可分发版本。[APPLE](../../PROJECT/host/history/APPLE.md)

## 未决项

- [ ] 由用户在“歌姬计划M”上核对中文菜单、横竖屏编辑、重启复读、多指、半屏隐形摇杆与星形音符滑动，以及外接手柄接断。原定在 EDAN 上核对，EDAN 已卸载。[触控](../../PROJECT/host/TOUCH_LAYOUT.md)（M5）
- [ ] 由用户按[键盘清单](../../PROJECT/host/KEYBOARD.md#ipad-真机核对清单)继续核对 iPad 特殊键录入、双滑、输入释放和组合打断后的音符判定。（M5）
- [ ] 真机确认当前上游的应用池上限和 SDK 小 alias 分配。对照 Mac 默认与 iOS 近似内存布局。[复核](../../PROJECT/host/MAC_BASELINE.md)（M3）
- [ ] 历史 NCA 报告 50 项中 5 项固定签名失败，均在 packages/base，未重验。原始 `verification.json` 未随迁，来源完整性风险未关闭 [BASELINE](../../PROJECT/host/history/BASELINE.md) · [MACOS](../../PROJECT/workspace/MACOS.md)（M2）
- [x] 去掉大内存授权后重新签名、装机。核对启动日志中 `room to the memory limit` 约为 5 GB，游戏内存为 `anonymous`，栈区为 0.25 GB。演奏一首歌，核对最低内存余量。2026-12-24 “歌姬计划M”余量 4.99 GB，游戏内存 `anonymous`，栈区 0.25 GB，全程可用内存最低 3344 MiB。见 [MAC_IOS](../../PROJECT/host/MAC_IOS.md)（M3）
- [ ] 断网启动：在“歌姬计划M”上核对标题、选曲数、手柄和触控、原歌 3D PV 与一首 DLC，观察内存压力、音频断流、暂停重试、结算及重启复读。原定用只有 20 份 DLC 的原版应用，那个应用已不再构建 [APPLE](../../PROJECT/host/history/APPLE.md)（M3）
- [ ] 内存分区仍是上游静态推断。内存压力在真机上看过（2026-12-25，峰值 1967 MiB，系统没有发内存警告）。SDK 8 的 NVN 对象大小、解码器和画面归 [graphics](graphics.md) [BASELINE](../../PROJECT/host/history/BASELINE.md)（M3）
- [x] 24.31 GB ZIP64 单 IPA 已在指定 iPad 上完成 [108.3 至 108.4 原位升级](../../PROJECT/host/MAC_IOS.md#ipad-原位升级)，存档文件摘要一致。（M7）
- [ ] 七份仅含标记的 DLC 各自 SKU 与游戏内授权状态未证实。[曲目与内容](../../PROJECT/catalog/MAC_COUNTS.md)（M3）
- 作废：双曲实验版（900/901 的封面、四难度、音频和打点，两个应用存档互不影响）和整合版在 iPad 上的离线运行与重开。两种组合 2026-12-28 起不再构建，这几项没有验收记录。导入歌曲的同类核对见 [media](media.md) 和 [scores](scores.md)。[APPLE](../../PROJECT/host/history/APPLE.md)
- [ ] 真机核对 Mac 已观测的简中资源优先级及正式演奏文件来源。[Mac 运行](../../PROJECT/host/MAC_RUN.md)（M4）
- [x] 真机新档原曲和新增曲结算后重开，成绩都在，改由“歌姬计划M”核对过，见 [scores](scores.md)。[Mac 证据](../../PROJECT/scores/MAC_SESSION.md)（M5）
- [ ] 原生提交后才写扩展库，主存档与扩展库的跨库断电一致性未验证，细节见 [scores](scores.md) [APPLE](../../PROJECT/host/history/APPLE.md)（M5）
- [ ] 小 IPA 还要在真机上试：从 NSP 导入、从 XCI 补一份删掉的 DLC、从外接盘导入和中途拔盘、导到一半划掉再续、Eden 的 144 首、iPhone（A17 Pro 以后的芯片）、把没签名的 IPA 重签再装。1.0.8 只编译、核镜像和底，不上真机。
- [ ] iPad 冷启动时收件箱里有东西，管理页会自己弹出来，游戏有时在底下照跑，多占内存、有声音，不丢东西。停游戏的通知来得比游戏开起来早，就落空了【静】。模拟器里 86 次启动碰上 23 次【实】，2026-12-29 在 iPad 上分享进来一次没碰上。修不修等用户定。
- [ ] Mac “放回默认的位置”会连没导入的游戏包一起删【静】。默认位置里还没装过游戏、但“导入”文件夹里放着包，换到别处再放回来，那个包跟着旧文件夹删掉，不提示。没修，已随 0.3.6 发出，没见到有人碰上。修好以前，先把包从“导入”文件夹拿出来再点。
- [ ] Mac 管理器另有三条没修【静】：还没装游戏就先收了 MOD，换不了数据位置，也没有地方放弃那个 MOD；重导两份镜像时取消第二份，已写好的第一份仍标着坏；应用更改以后清撤销记录时，把不相干的也一起清掉。逐条见本机 `local/memory/macport/reports/WA2.md`。
- [x] 2026-12-28 验收查出的 8 处已修：7 处在导入流程上，1 处是给许可文本补上 libarchive 里 NetBSD 基金会和加州大学的声明。只在 Mac 和模拟器上验过，2026-12-29 随新内核装上了 iPad，没有逐条看。逐条在本机 `local/memory/nspimport/reports/WA.md` 第 7 节第 2–9 条。第 1 条是缺官方特效文件的 3D 歌会闪退，属上游限制，用户定了不修，见 [media](media.md)。
- [ ] 衣装增量在覆盖层新增的七个动作归档只证明可读，游戏内动作匹配未验 [VFS](../../PROJECT/host/history/VFS.md)（M5）

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [high-frame-rate](../../features/high-frame-rate) · [stage-rate](../../features/stage-rate) · [pv-range](../../features/pv-range) · [achievement-display](../../features/achievement-display) · [touch-pad](../../features/touch-pad) · [keyboard](../../features/keyboard) · [arm-locks.json](../../profiles/v524288/0100F3100DA46000/arm-locks.json) · [test_registry.py](../../tests/test_registry.py) |
| 代码 | [apple.py](../../pjdios/apple.py) · [embed.py](../../pjdios/embed.py) · [nx.py](../../pjdios/nx.py) |
| 当前 Apple 构建 | [mac_inputs.py](../../pjdios/mac_inputs.py) · [mac_arm.py](../../pjdios/mac_arm.py) · [mac_app.py](../../pjdios/mac_app.py) · [mac_run.py](../../pjdios/mac_run.py) · [ios.py](../../pjdios/ios.py) · [ios_pad.py](../../pjdios/ios_pad.py) |
| 运行层 | [native/runtime](../../native/runtime) · [来源清单](../../native/runtime/ORIGIN.json) |
| 原生 | [apple/](../../native/apple) · [PJDManage](../../native/modkit/Sources/PJDManage) · [PJDManageTests](../../native/modkit/Tests/PJDManageTests) |
| EDAN 键盘 | [PJDKeysView.swift](../../native/apple/devmods/ios/PJDKeysView.swift) · [Keys.swift](../../native/modkit/Sources/PJDManage/Keys.swift) · [ios_keys.py](../../pjdios/ios_keys.py) · [PJDKeyboard.h](../../features/keyboard/native/PJDKeyboard.h) · [PJDKeyRules.h](../../features/keyboard/native/PJDKeyRules.h) · [PJDMacKeys.m](../../native/apple/devmods/mac/PJDMacKeys.m) · [keyboard.tsv](../../profiles/0100F3100DA46000/keyboard.tsv) · [test_ios_keys.py](../../tests/test_ios_keys.py) · [keyboard/](../../tests/keyboard) |
| 测试 | [test_device_layer.py](../../tests/test_device_layer.py) · [test_device_names.py](../../tests/test_device_names.py) · [test_stage_rate.py](../../tests/test_stage_rate.py) · [devmods/](../../tests/devmods) · [test_devmods_project.py](../../tests/test_devmods_project.py) · [test_app_contents.py](../../tests/test_app_contents.py) · [test_ios_signing.py](../../tests/test_ios_signing.py) · [test_mac_app.py](../../tests/test_mac_app.py) · [test_mac_run.py](../../tests/test_mac_run.py) · [test_mac_locks.py](../../tests/test_mac_locks.py) · [test_mac_shell.py](../../tests/test_mac_shell.py) · [mac/](../../tests/mac) · [test_ios_zh.py](../../tests/test_ios_zh.py) |
| 配置 | [game.tsv](../../profiles/v524288/0100F3100DA46000/game.tsv) · [images.tsv](../../profiles/v524288/0100F3100DA46000/images.tsv) · [hooks.tsv](../../profiles/v524288/0100F3100DA46000/hooks.tsv) · 1.0.9 的 [game.tsv](../../profiles/v589824/0100F3100DA46000/game.tsv) · [images.tsv](../../profiles/v589824/0100F3100DA46000/images.tsv) · [hooks.tsv](../../profiles/v589824/0100F3100DA46000/hooks.tsv) · [arm-locks.json](../../profiles/v589824/0100F3100DA46000/arm-locks.json) |
| 工具 | [build_mac.py](../../tools/build_mac.py) · [build_app.py](../../tools/build_app.py) |
| 证据 | [private/nx](../../private/nx) · [private/arm64](../../private/arm64) · [private/vfs](../../private/vfs) · [private/apple](../../private/apple) · [private/mac/ios](../../private/mac/ios) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 查看四项功能、衣装依赖、高刷参数和本地证据时 | [MAC_IOS.md · EDAN 108.4](../../PROJECT/host/MAC_IOS.md#edan-1084) |
| 查仓内运行层、首次构建、依赖清单和实测结果时 | [NXNATIVE_IMPORT.md](../../PROJECT/host/NXNATIVE_IMPORT.md) |
| 规划脱离外部 NXNative、仓内构建、源码裁剪、延迟实验或公开发布时 | [STANDALONE_RUNTIME.md](../../PROJECT/host/STANDALONE_RUNTIME.md) |
| 规划新用户只用明文和自选曲包构建、输入导入层、功能 MOD 插件化或文档与 .gitignore 修正时 | [PORTABLE_BUILD.md](../../PROJECT/host/PORTABLE_BUILD.md) |
| 追溯导入前的候选清单和首轮探针时 | [NX_INTEGRATION.md](../../PROJECT/host/NX_INTEGRATION.md) |
| 修改 EDAN 触控布局、双摇杆、外接手柄和编辑器时 | [TOUCH_LAYOUT.md](../../PROJECT/host/TOUCH_LAYOUT.md) |
| 调整外接键盘键位、排查多键和双滑或核对设备输入时 | [KEYBOARD.md](../../PROJECT/host/KEYBOARD.md) |
| 要构建简体中文应用、检查真实签名和注册状态、打包或安装单 IPA 时 | [MAC_IOS.md](../../PROJECT/host/MAC_IOS.md) |
| 要决定 Mac 构建基线、核对新版 SDK 和应用池时 | [MAC_BASELINE.md](../../PROJECT/host/MAC_BASELINE.md) |
| 要重建和回读三种基准及整合版的 ARM64 目标时 | [MAC_ARM.md](../../PROJECT/host/MAC_ARM.md) |
| 要在 Mac 重跑真实镜像和覆盖文件逐项回读时 | [MAC_VFS.md](../../PROJECT/host/MAC_VFS.md) |
| 要运行 Mac 独立存档预检并查控制器输入、原版及双曲证据时 | [MAC_RUN.md](../../PROJECT/host/MAC_RUN.md) |
| 要用早期套件构建、签名三个目标，或照旧步骤做原版、双曲和 scores 的真机验收时 | [history/APPLE.md](../../PROJECT/host/history/APPLE.md) |
| 要复跑或扩展观察段隔离模拟，查模拟范围、Unicorn 轮子摘要和 Windows 复验命令时 | [history/ARM_REPLAY.md](../../PROJECT/host/history/ARM_REPLAY.md) |
| 要查上游复用来源与许可、输入与镜像计数、模块改写和三份目标文件的原始记录时 | [history/BASELINE.md](../../PROJECT/host/history/BASELINE.md) |
| 要改镜像或覆盖层读取，复核各组合挂载计数，或排查只在覆盖层存在的目录时 | [history/VFS.md](../../PROJECT/host/history/VFS.md) |

## 插件开发

在 [features](../../features) 下建立一个以小写字母、数字、连字符命名的目录，参考 [song-limit](../../features/song-limit/feature.json) 与 [测试夹具](../../tests/test_registry.py)。只有仓内受信任的插件可以运行 Python，歌曲包只提供数据。

1. 用 `feature.json` 声明 id、version、name、kind、target、provides、replaces、requires、conflicts、params、sources、gates、env。target 写标题号和支持的版本号 `versions`，当前版本不在里面就停，build ID 只写在版本目录里。sources 从插件内的相对路径映射到宿主的 dm/ 位置。gates 可以登记整族门号，或者登记由门号与事件号组成的完整整数。现有 EX 占用门 18 的事件 16，必须与成绩模块一起启用。
2. 在 [features.json](../../profiles/0100F3100DA46000/features.json) 的 enabled 中加入 id 和参数。function 为功能，host 为宿主模块，content 为内容支持，三类都在 enabled 中明确登记。高刷 framerate 支持 60、120，vsync 固定开启。内置固定会话需要成绩、歌词、键盘、触控、简中和曲号等现有适配器。
3. 可选的 hooks.py 只定义双参数的 cuts、observers、host_sources、content 和 check。前两项接收主程序原始文本与上下文，上下文里的 `settings` 是这个组合里各插件的参数，返回偏移、原字节、新字节、说明，或偏移、门事件号、原指令字、说明。均作用于 main，单位为字节。地址写在每版的 `hooks.tsv`，用 `common.hook_rows` 取。注册表按 id 合成并拒绝冲突。原有观察点用 order 保持已部署跳板顺序。host_sources 返回目标路径到源码文本的映射。content 收到阶段 plan、allocate、overlay 或 catalog，可在上下文中提供相应结果。check 接收应用路径及包含 executable 和 proof 的上下文。
4. 新组合先跑自制夹具。核对摘要、build ID 和原字节后，两版各用 `.venv/bin/python -B -m pjdios.mac_arm --record-lock` 登记一次。检查工作区 `devmods/arm/review/` 的报告及 [1.0.9](../../profiles/v589824/0100F3100DA46000/arm-locks.json)、[1.0.8](../../profiles/v524288/0100F3100DA46000/arm-locks.json) 的差异。普通构建不得改锁。
5. 在对应入口卡的归属表登记插件目录，运行 [检查命令](../../Harness.md#日常检查)。签名、设备安装和游戏内验证分开记录。
