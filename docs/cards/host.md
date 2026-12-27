# 宿主与上游（host）

**范围** 上游 NXNative 的基线与差异、日版游戏配置、ARM64 离线改写与嵌入对象、镜像与覆盖层读取、宿主改动，以及 Apple 构建、签名、安装和真机启动。着色器见 [graphics](graphics.md)，成绩与歌词适配器本身见 [scores](scores.md) 和 [lyrics](lyrics.md)。

## 现状

- **EDAN 108.5** [原生画面最高 120 FPS](../../PROJECT/host/MAC_IOS.md#1085-真机升级和启动)，禁用插帧。已原位安装并核对三份存档。iPad 启动采样约 120 FPS，Mac 隔离版已到达判定和结算。真机[四首演奏采样](../../PROJECT/host/MAC_IOS.md#1085-真机演奏采样)中三首零掉帧，音符、判定和输入读取按 120 Hz 渲染帧执行，角色动作任务为 60 Hz 整步。[计时](../../PROJECT/host/MAC_ARM.md#1085-原生渲染与逻辑时钟) · [预检](../../PROJECT/host/MAC_RUN.md#1085-的-255-首隔离实跑)

- **大内存授权对照** 2026-12-18 用 108.5 原包去掉 `increased-memory-limit`，以 selected 标识另装对照版。真机单进程上限从 8 GiB 降到 5 GiB，游戏内存仍在匿名内存中。启动余量 4.99 GB，只比磁盘文件切换线高 0.18 GB，栈区回到 0.25 GB。《Yellow》极限整首零掉帧，余量最少 2.37 GB。现行构建已不再请求该授权。[对照](../../PROJECT/host/MAC_IOS.md#1085-无大内存授权对照)

- **EDAN 108.4** [四项功能 MOD](../../PROJECT/host/MAC_IOS.md#edan-1084)已接入 JP 自选和 Eden 预设。[255 首整合版](../../PROJECT/host/MAC_IOS.md#1084-整合版交付)已通过编译、设备签名核验和 ZIP64 回读。[真机采样](../../PROJECT/host/MAC_IOS.md#1084-真机动画加速)显示约 240 帧提交、120 帧呈现。后续改用 [108.5 原生渲染](../../PROJECT/host/MAC_IOS.md#edan-1085)。

- **输入与镜像** 13,088 项明文的 SHA-256 与固定 JP 索引一致，共 20,596,666,257 B。Python 从 21 个输出镜像按索引重算本体 10,025 个、DLC 3,056 个资源的 SHA。NXNative 原生 C 另行读遍 21 个镜像、13,081 个文件、20,564,374,599 字节。迁移到 Mac 后，21 个镜像在临时目录重打包，与现有镜像和原回读清单三方哈希一致。级别：真实输入检查。[BASELINE](../../PROJECT/host/history/BASELINE.md) · [VFS](../../PROJECT/host/history/VFS.md) · [MACOS](../../PROJECT/workspace/MACOS.md)
- **ARM64 改写** 三份基准对象逐节回读，旧版每份 15 节中 13 节相同，两个 SDK 角色各有 21 B 改变。另生成第四份 ensemble，只有选曲数字的四条指令比联合版不同。三款 iOS 应用都已逐节比对链接结果。[Mac 改写](../../PROJECT/host/MAC_ARM.md)
- **观察段** Mac 使用 22 个成绩及歌词观察点完成隔离回放和整合版游戏内预检。iOS 入口另在 macOS Foundation 下验证了实际链接节、简中清单、唯一挂载与离线设置。[联合测试](../../PROJECT/scores/MAC_BINDING.md) · [引导](../../PROJECT/host/MAC_IOS.md)
- **文件系统** 21 个挂载、559 个目录、13,983 个文件。Mac 离线母版与 WSL 对照逐项吻合。简中 iOS 包内有 920 个 MOD 文件参与挂载，覆盖 18 个原路径，余下 13,063 个文件来自镜像。两个视图均已读遍并对照 SHA-256。[复验](../../PROJECT/host/MAC_VFS.md)
- **Apple 构建**（旧大包，2026-12-26 起编不出，本卡讲原版、双曲、EDAN、整合版和 108.x 的都是，等着收拾）原版、双曲、EDAN 已编译、链接、通用开发签名并回读。Mac 已运行三种组合，签名内单 IPA 已通过本机 ZIP64 读回。目标 iPad 的系统、描述文件、安装和实际启动独立验收。[Apple 构建](../../PROJECT/host/MAC_IOS.md) · [Mac 运行](../../PROJECT/host/MAC_RUN.md)
- **本机安装包** 108.3 回退包（255 首）和 108.2 母版（144 首）的 IPA 已不在原目录，仍有 [108.3 打包记录](../../private/mac/history/pre-1084/release/package.json) 和 [108.2 回读记录](../../private/mac/layout/ipa-readback.json)。108.2 和 108.4 的 255 首 IPA 已清理，保留[构建和安装记录](../../PROJECT/host/MAC_IOS.md#1084-整合版交付)。
- **扩展精灵表** 新增第 23 首时使用 13 位组号读取。扩展 ARM64 对象已单独生成，与包含两个新包的签名应用逐节核对，保留普通版。[改写](../../PROJECT/host/MAC_ARM.md#扩展精灵表)
- **自选与固定组合**（旧大包，2026-12-26 起编不出应用，等着删）[构建入口](../../PROJECT/catalog/BUILD_EDAN.md) 默认使用 JP 和可选自备曲包，空目录启用原版曲库和内置功能。`--preset eden144` 保留原应用标识与固定预设，另由本地标准素材生成。
- **EDAN 触控** iOS 宿主使用中文齿轮菜单和可编辑的 PS 对称按键，继续由 GameController 处理外设。2026-12-20 起双摇杆不绘制，左右半屏中按键以外的落点即为对应摇杆的中心。已通过 iOS 编译、夹具和回归，并签名原位装到 iPad，三份存档装前装后一致，游戏内效果待核对。[操作与接线](../../PROJECT/host/TOUCH_LAYOUT.md)
- **键盘** 构建时校验并编入键位表，核验时比对可执行文件内的摘要。Mac 原生夹具已验证按钮、双滑与重置，255 首版已[签名回读](../../PROJECT/host/MAC_IOS.md#edan-1083)。[键位与接线](../../PROJECT/host/KEYBOARD.md)
- **仓内运行层** 现行 Apple 主线使用 [native/runtime](../../native/runtime)，含工具、原件摘要和本地改动记录。来源为 703b16ba，Windows 77c6b875 只作历史回读。见[集成与实测](../../PROJECT/host/NXNATIVE_IMPORT.md)及[迁移时的基线复核](../../PROJECT/host/MAC_BASELINE.md)。
- **歌姬计划** 设备端导入的应用（后缀 `diva`），带 PJD_DEVMODS 构建，用 13 位精灵组。2026-12-26 起签名内没有游戏内容，以前是 Eden 预设加零首。启动时核对并挂载设备端合成的资源层、衣装层、场景层和歌曲层，前面的优先，有一层不过就都不挂。场景层放导入歌曲的 3D PV，四层同挂已在 Mac 和 iPad 的 1.0.9 上核对（2026-12-25），1.0.8 未做这次真机测试。歌曲层的 Mac 运行预检通过（2026-12-21）；真机签名装机、导入两包、重启生效和游戏内核对通过，内存峰值 1,628 MiB（2026-12-22）。此后的修补（管理页开着时切后台再回来，游戏保持暂停）和资源层、衣装层、导入衣装的名称都在真机上核对过，内存峰值 2073 MiB（2026-12-23）。名称靠单独一份 ARM64 改写产物里的两个观察点，EDAN 和 jp 的产物不变。
- **小 IPA 自查** 构建逐项核对 35 个文件的固定名单和 120,000,000 字节的总上限。开发签名包另含签名清单与描述文件。未签名包逐文件查找 `/Users/`，发现就停止。构建按 [ios.py](../../pjdios/ios.py) 的 `LICENSES` 顺序拼接 14 项许可及[补充声明](../../native/apple/NOTICES.txt)，libarchive 那一项另带[源文件里的两家声明](../../native/modkit/Vendor/CArchive/NOTICES)，回读 `dm/licenses.txt` 核对原文。“游戏内容”页末尾可查看第三方许可（只在模拟器上看过）。链接时只去调试记录，本机路径全在那里。函数名留着，崩溃行里的函数名可以直接看。
- **从数据目录启动** 应用不带游戏文件。启动时内核的 DeviceBoot 看 Documents/游戏内容/ 里装了哪些镜像、底是不是现在这份、几层是不是完整，给出要设的环境变量，只比大小和几处摘要。没有本体、镜像不对、底要重做，都不启动游戏，进“游戏内容”页。2026-12-27 在 iPad 上，什么都没导时 0.01 秒进“游戏内容”页，导齐以后 0.09 秒启动，另外两种仅 Mac。Mac 宿主用 pjdmod game-boot 拿同一份环境变量。
- **歌姬计划M** 1.0.9 加 27 份 DLC 的设备版，是另一个应用，标识 `local.pjdios.jp109.diva`，可与“歌姬计划”并排装，代码和功能相同。2026-12-27 换成小 IPA，结果见下一条，这一条其余的数字都是换之前约 44 GB 的大包。2026-12-24 签名并安装到 iPad 后，用新档核对了シーズン3 曲目、三层导入和影片。整批导入及应用峰值 700 MiB，游戏进程峰值 1833 MiB，含六人曲和模型列表连续翻页 60 秒。1.0.9 不做原版和双曲，EDAN 和 jp 编译回读过、在 Mac 上各开过一次，不装 iPad。签好的小 IPA 在各自工作区的 `devmods/app/signed/`，旧大包在 `devmods/ios/diva/release/DmIOS.app`，只作退路。“歌姬计划”（1.0.8）的旧签名备份在 `private/devmods/signed/jp108.diva/DmIOS.app`，iPad 上那份用户 2026-12-25 自己卸载了。规格和报告在本机 `local/memory/jp109/`。2026-12-25 在 iPad 上覆盖安装 M 用时 6.8 秒，原有七个包和两首旧成绩都在。六个包导入不到 11 分 15 秒，导入和应用峰值 678 MiB。四层同挂时启动核对 6.21 秒，游戏进程峰值 1967 MiB。收尾核对原有 254 个存档槽未换号，255 条扩展成绩键全部保留。
- **小 IPA 真机** 2026-12-27 在 iPad 上把“歌姬计划M”换成小 IPA（109.6，99 MiB），装前装后的存档和成绩库相同。用户自己的 1.0.9 XCI 在设备上一边导一边删，28 份镜像共 41.94 GB 用时 96.3 秒，做底 31.6 秒，全量核对 26.3 秒，导入、做底、合层的内存峰值是 53、83、193 MiB。重开后四层同挂，125 首歌、27 份 DLC，启动核对 0.1 秒。两首 EX 打到结算，《Leia》的 PV 看完，画面和声音正常，游戏进程峰值 1338 MiB，热状态最高 2，没有报错。导入的歌这次只看了列表和封面，没进去打；2026-12-28 在 Mac 上用新内核照这套曲库从头重导，3D PV、影片、导入的衣装和加载画面都看过，游戏进程峰值 1335 MB。删补 DLC、外接盘和中途拔盘、导到一半划掉再续、Eden 的歌、iPhone 还没有在真机上试过。
- **官方影片** 官方歌曲自带的影片以前放几帧就停，现在能放到结尾，三种应用共用这处修复。2026-12-24 在 iPad 上核对“歌姬计划M”，《Catch the Wave》六人背景正常，《Leia》切后台再回来能继续播放到结尾，字幕同步。片头完整播放在 Mac 上验证。改了两处，缺一不可：宿主给 H.264 的输出槽从 16 个减到 4 个，结尾的空输出补上时间戳。导入歌曲的 VP9 影片装在 WebM 里，这两处因此改成不分编码，又加了一处：文件是 WebM 就把容器类型改对，不改的话一打开影片就闪退。2026-12-25 在 iPad 上核对了《破坏少女》的 1080p60 VP9，切后台再回来能继续播完。

## 已定结论与规则

**版本与来源**

- 规则：路径与上游位置统一由 [common.py](../../pjdios/common.py) 解析，归 [workspace](workspace.md)。固定组合的内容与产物归 [catalog](catalog.md)。[AGENTS](../../AGENTS.md)
- 规则：目标为 JP `0100F3100DA46000` 两版，v1.0.9（v589824）加 27 份 DLC 是默认，另一版是 v1.0.8（v524288）加 20 份 DLC。Mac 上只处理本地已有明文，应用在设备上解用户自己选的包。DLC 镜像号为真实 ID 减去 `0100F3100DA47000`，1.0.8 是 1–13、16–20、23、24，1.0.9 多出 14、15、33–37。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 规则：历史基线固定为 `77c6b875b1cc80837d0b0037dfac2903ef96f58a`，即 common.py 的 `PIN`。迁移时本机 HEAD 为 `703b16ba735652f06755226043f0536a67afbe63`。当前运行层只从仓内 native/runtime 加载，不能为通过检查改 PIN。[MACOS](../../PROJECT/workspace/MACOS.md) · [AGENTS](../../AGENTS.md)
- 当前 Apple 入口直接调用仓内 dm 下的工具、宿主及工程模板。历史 NSP 调查脚本和旧 Apple 套件不参与当前构建。[首次使用](../../Harness.md#首次构建)
- 静态观察：`game.py`、`hle_svc.c` 的内存上限，`sdk_patches.py` 的小 alias 分配，`hle_fs.c` 的容量兜底，以及加载器、宿主模块和 Metal 命令的变动已逐项分析。[基线差异](../../PROJECT/host/MAC_BASELINE.md)
- 规则：NXNative 主许可 MIT，Copyright (c) 2026 seedds，复用时保留上游 LICENSE 和第三方许可清单。Unicorn 2.1.4 按 GPL-2.0 只作本机试验，未复制示例，也未打进组合。[BASELINE](../../PROJECT/host/history/BASELINE.md) · [ARM_REPLAY](../../PROJECT/host/history/ARM_REPLAY.md)
- 规则：仅采用本项目核验过的日版映像、地址和资源，1.0.9 和 1.0.8 各用自己的一份，不混用。美版案例不能证明日版真机效果。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 静态观察：Core 的 OldMan.dll 和 SaveDataMigrator.dll 均为 PE32+ AMD64，只做过静态资源检查，没有运行。资源检查不说明函数语义或迁移规则。[BASELINE](../../PROJECT/host/history/BASELINE.md)

**配置与改写**

- 静态观察：[game.tsv](../../profiles/v524288/0100F3100DA46000/game.tsv) 绑定 NPDM、显示版本和 build ID。模块顺序取自 profile_guess，文件注明未经设备验证。rtld 只保留输入校验，由宿主接管动态链接。main BSS 3,184,650,536 B，前置跳转区偏移 −32 MiB。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 推测：配置中的内存分区来自上游静态推断，game.tsv 标为暂定。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 静态观察：subsdk2 与 sdk 原件哈希相同，仍按两个角色分别改写，各有 5 处上游指令替换，原字节和结果已独立核对。没有 DIVA 行为补丁。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 静态观察：`private/nx/embed/modules.o` 是 arm64 iOS 可重定位目标文件，59,770,704 B。已回读 Mach-O 头、平台和每个角色的 x0/img/x1 共 15 段，按 16 KiB 对齐核对内容与补零。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 静态观察：另有两份隔离的目标文件。`private/extension/rewrite/modules.o` 带 15 个成绩观察点，`private/lyric-hooks/combined/rewrite/modules.o` 带 15 个成绩与 7 个歌词观察点，后者用于联合测试的来源核验。三份都由 Windows NDK Clang 生成。[BASELINE](../../PROJECT/host/history/BASELINE.md)
- 运行验证（模拟）：每处只映射 4 字节入口和 44 字节观察段，用合成线程页、栈、数据、寄存器和单条 RET 充当回调。结果只验证单条回放和参数协议，没有执行游戏函数或包内程序。C 回调的真实行为见 [scores](scores.md) 与 [lyrics](lyrics.md)。[ARM_REPLAY](../../PROJECT/host/history/ARM_REPLAY.md)

**镜像与覆盖读取**

- 运行验证（夹具）：原库与 MOD 同路径时只返回覆盖内容，合并目录里重名只列一次。覆盖缺席时回退镜像，字节与独立提取文件一致。独立 DLC 挂载没有共享覆盖层，不能据此推断所有 DLC 路径。[VFS](../../PROJECT/host/history/VFS.md)
- 规则：索引通过只验证容器结构与记录边界，损坏标志为 0 不能证明镜像各字节、游戏数据和来源完整。显式物理路径通过也不代表已验证原游戏的逻辑目录搜索顺序。[VFS](../../PROJECT/host/history/VFS.md)
- 静态观察：上游 `dir_snapshot` 只在镜像有同名父目录时才为去重创建 `snap_sorted`。只在覆盖层存在的目录（如 `/rom_switch/rom/osage_play_data`）要查实际 `snap` 中的精确名称。旧夹具在所有目录调用 `snap_has_name`，曾在 144 首重建时误报缺件；真实挂载始终读得到这七份文件。[VFS](../../PROJECT/host/history/VFS.md)
- 运行验证（夹具）：144 首视图中，原镜像 13,081 个文件加 MOD 917 个、扣除 15 个同名，恰好得到 13,983。`catalog/songs.json` 和 `rules/active.json` 两个宿主文件不计入 917。重建前后两次遍历的 `read.tsv` SHA-256 均为 `28e973eee1c35f73c9edcff4e725b60e2551fbe82c8ee446549a60767cdcbea1`。[VFS](../../PROJECT/host/history/VFS.md)

**Apple 套件与真机**

- 规则：早期套件和 `private/unpacked/apple-nxnative` 只对应原版与双曲实验，两套上游源码都不得直接当作当前 144 首宿主。[MACOS](../../PROJECT/workspace/MACOS.md)
- 规则：应用里没有游戏内容，宿主挂用户在设备上导入的镜像和内核做的底，另挂设备端合成的资源层、衣装层、场景层和歌曲层，来源只有用户在设备上导入的包，启动时核对每层的清单摘要和文件大小，有一层不通过就四层都不挂，只用装着的镜像和底。目录由 `PJD_DEVICE_RESOURCES`、`PJD_DEVICE_COSTUMES`、`PJD_DEVICE_SCENES`、`PJD_DEVICE_LAYER` 传给宿主，Mac 上用 `.venv/bin/python -B -m pjdios.mac_run build` 编宿主，用 `.venv/bin/python -B -m pjdios.mac_run run --home <数据目录> [--seconds 120]` 启动。数据目录怎么摆见规格第 3 节，造一个用 `local/memory/nspimport/sweeps/home.zsh`。各目标用不同 bundle ID 后缀和独立容器，同一版用同一前缀，两版的前缀不同，不覆盖其他版本的安装或用户存档。[APPLE](../../PROJECT/host/history/APPLE.md)
- 开发签名使用自己的团队和与应用标识匹配的描述文件。具体选项见 [Apple 构建](../../PROJECT/host/MAC_IOS.md)。Xcode 直装只计诊断结果。
- 规则：构建不请求 `increased-memory-limit`，签名核验拒绝带该授权的应用。描述文件可以保留这项能力。这台 iPad 的单进程上限为 5 GiB，启动余量只比 4.81 GB 的切换线高 0.18 GB。若系统下调默认上限，使启动余量低于切换线，游戏内存将改用磁盘文件。这条路径在 DIVA 上尚未经过真机验证。
- 真机只测设备端导入的应用。Documents/log.txt 中 PJDIOS open 记录实际读取，PJDIOS: attached 只说明注册了观察点。
- 规则：原生 300 槽已满的旧档不支持，禁止迁入。不要把测试组合当成完整 Eden 或可分发版本。[APPLE](../../PROJECT/host/history/APPLE.md)

## 未决项

- [ ] 按[单仓库方案](../../PROJECT/host/STANDALONE_RUNTIME.md)继续四组合的独立验收。108.4 已签名打包 255 首版。双曲和单独 144 首版尚未重签，外库未删除。
- [ ] 由用户核对 EDAN 的中文菜单、横竖屏编辑、重启复读、多指、半屏隐形摇杆与星形音符滑动，以及外接手柄接断。[触控](../../PROJECT/host/TOUCH_LAYOUT.md)（M5）
- [ ] 由用户按[键盘清单](../../PROJECT/host/KEYBOARD.md#ipad-真机核对清单)核对 iPad 接入提示、按键、双滑和输入释放。（M5）
- [ ] 真机确认当前上游的应用池上限和 SDK 小 alias 分配。对照 Mac 默认与 iOS 近似内存布局。[复核](../../PROJECT/host/MAC_BASELINE.md)（M3）
- [ ] 历史 NCA 报告 50 项中 5 项固定签名失败，均在 packages/base，未重验。原始 `verification.json` 未随迁，来源完整性风险未关闭 [BASELINE](../../PROJECT/host/history/BASELINE.md) · [MACOS](../../PROJECT/workspace/MACOS.md)（M2）
- [x] 去掉大内存授权后重新签名、装机。核对启动日志中 `room to the memory limit` 约为 5 GB，游戏内存为 `anonymous`，栈区为 0.25 GB。演奏一首歌，核对最低内存余量。2026-12-24 “歌姬计划M”余量 4.99 GB，游戏内存 `anonymous`，栈区 0.25 GB，全程可用内存最低 3344 MiB。见 [MAC_IOS](../../PROJECT/host/MAC_IOS.md)（M3）
- [ ] 原版断网启动：核对标题、原选曲数、20 份 DLC、手柄和触控、原歌 3D PV 与一首 DLC，观察内存压力、音频断流、暂停重试、结算及重启复读 [APPLE](../../PROJECT/host/history/APPLE.md)（M3）
- [ ] 内存分区仍是上游静态推断。内存压力在真机上看过（2026-12-25，峰值 1967 MiB，系统没有发内存警告）。SDK 8 的 NVN 对象大小、解码器和画面归 [graphics](graphics.md) [BASELINE](../../PROJECT/host/history/BASELINE.md)（M3）
- [x] 24.31 GB ZIP64 单 IPA 已在指定 iPad 上完成 [108.3 至 108.4 原位升级](../../PROJECT/host/MAC_IOS.md#ipad-原位升级)，存档文件摘要一致。（M7）
- [ ] 七份仅含标记的 DLC 各自 SKU 与游戏内授权状态未证实。[曲目与内容](../../PROJECT/catalog/MAC_COUNTS.md)（M3）
- [ ] 双曲实验版：原库是否丢歌，900/901 的封面、四难度、音频和打点，两个应用存档互不影响。角色、完整 Eden 和扩展成绩挂钩尚未验收 [APPLE](../../PROJECT/host/history/APPLE.md)（M4）
- [ ] 真机核对 Mac 已观测的简中资源优先级及正式演奏文件来源。[Mac 运行](../../PROJECT/host/MAC_RUN.md)（M4）
- [x] 真机新档原曲和新增曲结算后重开，成绩都在，改由“歌姬计划M”核对过，见 [scores](scores.md)。[Mac 证据](../../PROJECT/scores/MAC_SESSION.md)（M5）
- [ ] 原生提交后才写扩展库，主存档与扩展库的跨库断电一致性未验证，细节见 [scores](scores.md) [APPLE](../../PROJECT/host/history/APPLE.md)（M5）
- [ ] 整合版在指定 iPad 上离线运行和重开。（M5）
- [ ] 小 IPA 还要在真机上试：删补 DLC、从外接盘导入和中途拔盘、导到一半划掉再续、Eden 的 144 首、iPhone（A17 Pro 以后的芯片）。1.0.8 只编译、核镜像和底，不上真机。
- [x] 2026-12-28 验收查出的 8 处已修：7 处在导入流程上，1 处是给许可文本补上 libarchive 里 NetBSD 基金会和加州大学的声明。只在 Mac 和模拟器上验过，iPad 上装着的 109.6 没有这些修补。逐条在本机 `local/memory/nspimport/reports/WA.md` 第 7 节第 2–9 条。第 1 条是缺官方特效文件的 3D 歌会闪退，属上游限制，用户定了不修，见 [media](media.md)。
- [ ] 衣装增量在覆盖层新增的七个动作归档只证明可读，游戏内动作匹配未验 [VFS](../../PROJECT/host/history/VFS.md)（M5）

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [high-frame-rate](../../features/high-frame-rate) · [achievement-display](../../features/achievement-display) · [touch-pad](../../features/touch-pad) · [keyboard](../../features/keyboard) · [arm-locks.json](../../profiles/v524288/0100F3100DA46000/arm-locks.json) · [test_registry.py](../../tests/test_registry.py) |
| 代码 | [apple.py](../../pjdios/apple.py) · [embed.py](../../pjdios/embed.py) · [nx.py](../../pjdios/nx.py) |
| 当前 Apple 构建 | [mac_inputs.py](../../pjdios/mac_inputs.py) · [mac_arm.py](../../pjdios/mac_arm.py) · [mac_vfs.py](../../pjdios/mac_vfs.py) · [mac_run.py](../../pjdios/mac_run.py) · [ios.py](../../pjdios/ios.py) · [ios_pad.py](../../pjdios/ios_pad.py) |
| 运行层 | [native/runtime](../../native/runtime) · [来源清单](../../native/runtime/ORIGIN.json) |
| 原生 | [apple/](../../native/apple) |
| EDAN 键盘 | [ios_keys.py](../../pjdios/ios_keys.py) · [PJDKeyboard.h](../../features/keyboard/native/PJDKeyboard.h) · [keyboard.tsv](../../profiles/0100F3100DA46000/keyboard.tsv) · [test_ios_keys.py](../../tests/test_ios_keys.py) · [keyboard/](../../tests/keyboard) |
| 测试 | [test_device_layer.py](../../tests/test_device_layer.py) · [test_device_names.py](../../tests/test_device_names.py) · [devmods/](../../tests/devmods) · [test_devmods_project.py](../../tests/test_devmods_project.py) · [test_app_contents.py](../../tests/test_app_contents.py) · [test_ios_signing.py](../../tests/test_ios_signing.py) · [test_mac_run.py](../../tests/test_mac_run.py) · [test_ios_zh.py](../../tests/test_ios_zh.py) · [test_hlefs.py](../../tests/test_hlefs.py) · [hlefs/](../../tests/hlefs) · [vfs/](../../tests/vfs) |
| 配置 | [game.tsv](../../profiles/v524288/0100F3100DA46000/game.tsv) · [images.tsv](../../profiles/v524288/0100F3100DA46000/images.tsv) · [hooks.tsv](../../profiles/v524288/0100F3100DA46000/hooks.tsv) · 1.0.9 的 [game.tsv](../../profiles/v589824/0100F3100DA46000/game.tsv) · [images.tsv](../../profiles/v589824/0100F3100DA46000/images.tsv) · [hooks.tsv](../../profiles/v589824/0100F3100DA46000/hooks.tsv) · [arm-locks.json](../../profiles/v589824/0100F3100DA46000/arm-locks.json) |
| 工具 | [build_app.py](../../tools/build_app.py) · [mac_build.py](../../tools/mac_build.py) |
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
2. 在 [features.json](../../profiles/0100F3100DA46000/features.json) 的 enabled 中加入 id 和参数。function 为功能，host 为宿主模块，content 根据 when.spriteSetBits 或 when.device 自动加入，后一种只进“歌姬计划”。高刷 framerate 支持 60、120，vsync 固定开启。内置固定会话需要成绩、歌词、键盘、触控、简中和曲号等现有适配器。
3. 可选的 hooks.py 只定义双参数的 cuts、observers、host_sources、content 和 check。前两项接收主程序原始文本与上下文，上下文里的 `settings` 是这个组合里各插件的参数，返回偏移、原字节、新字节、说明，或偏移、门事件号、原指令字、说明。均作用于 main，单位为字节。地址写在每版的 `hooks.tsv`，用 `common.hook_rows` 取。注册表按 id 合成并拒绝冲突。原有观察点用 order 保持已部署跳板顺序。host_sources 返回目标路径到源码文本的映射。content 收到阶段 plan、allocate、overlay 或 catalog，可在上下文中提供相应结果。check 接收应用路径及包含 executable 和 proof 的上下文。
4. 新组合先跑自制夹具。确认目标与原字节后，用 `.venv/bin/python -B -m pjdios.mac_arm --record-lock` 记录 12 位组合，13 位另加 `--wide-sprites`，“歌姬计划”用 `--device`。两版各记一次。逐项评审 private/v589824/mac/arm/review（设备版在 private/v589824/devmods/arm/review，1.0.8 的路径里没有 v589824）下的报告、表和 arm-locks.json（[1.0.9](../../profiles/v589824/0100F3100DA46000/arm-locks.json)、[1.0.8](../../profiles/v524288/0100F3100DA46000/arm-locks.json)）的差异。普通构建不登记或改写锁。不同 clang 仍检查改写映像及对象各节相等，报告记录版本和实际摘要。
5. 在对应入口卡的归属表登记插件目录，运行 [检查命令](../../Harness.md#日常检查)。签名、设备安装和游戏内验证分开记录。
