# PJDIOS

把 Nintendo Switch 日版《初音ミク Project DIVA MEGA39's》（`0100F3100DA46000`）和它的 DLC 移植到 iOS 和 Apple 芯片 Mac 的离线自用工程。安装包里没有游戏文件、歌曲和密钥，游戏、DLC 和 MOD 都用自己的文件在设备上导入。

同一套代码做两个应用，可以同时装，互不影响。“歌姬计划M”跑 1.0.9，最多 27 份 DLC，默认做的就是它，有 iPad / iPhone 版和 Mac 版。“歌姬计划”跑 1.0.8，最多 20 份 DLC，只有 iPad / iPhone 版。运行层基于仓内的 [NXNative](https://github.com/seedds/nxnative)：在 Mac 上离线改写游戏的 ARM64 代码、转制着色器，编进应用，由宿主实现 Horizon 系统服务，并把 NVN 图形转到 Metal。选曲、判定和结算都由原游戏完成。

> PJDIOS is a personal, offline port of the Japanese Nintendo Switch release of *Hatsune Miku: Project DIVA MEGA39's* to iOS and Apple silicon Macs (v1.0.9 with up to 27 DLC by default, or v1.0.8 with up to 20 DLC on iOS only), built on the NXNative runtime. This repository holds build tools, host adapters and configuration only. No game files, keys or songs are included here or in the app. You import your own game, DLC and song packs on the device. Documentation is in Chinese.

**下载最新版 0.3.7** [歌姬计划M（1.0.9）](https://github.com/Hatsunemiku3901831/PJDNX/releases/latest/download/PJDIOS-1.0.9.ipa) · [歌姬计划（1.0.8）](https://github.com/Hatsunemiku3901831/PJDNX/releases/latest/download/PJDIOS-1.0.8.ipa) · [歌姬计划M Mac 版（1.0.9）](https://github.com/Hatsunemiku3901831/PJDNX/releases/latest/download/PJDIOS-Mac-1.0.9.dmg) · [发布说明](https://github.com/Hatsunemiku3901831/PJDNX/releases/latest)。这版可以只把 3D PV 降到 60 帧，音符照样跑 120，[怎么调看这里](#037-把-3d-pv-的帧率和-120-帧分开)。装过 0.3.5 或 0.3.6 的直接盖着装，第一次装的先看[导入游戏](#导入游戏)。IPA 没有签名，要自己重签才能装。Mac 版打开 DMG，把应用拖进“应用程序”。它没有公证，第一次打开要去“系统设置 → 隐私与安全性”点“仍要打开”。

## 功能

- **原版玩法** 由原游戏选曲、判定、演奏和结算。保留原选曲顺序和 Mix Mode，使用标准判定。
- **在设备上导入游戏** 选自己的 XCI、NSP、NCA 或者解开的文件夹，应用自己整理成镜像，每一份核过整份 SHA-256 才算装好。DLC 可以不全，以后随时补。见[导入游戏](#导入游戏)。
- **在设备上管理 MOD** 导入 DivaModLoader（DML）格式的歌曲包、衣装包、资源包和公共素材包，可以启用、停用和删除，换歌不用回到 Mac 重新构建。PC 上整个 `mods` 文件夹也能直接搬过来。见[歌曲包](#歌曲包)。
- **Mac 版** 双击就能玩，应用里带着管理器。文件拖进窗口就能导入，MOD 能搜索、筛选、写备注，开关和次序能撤销，也能存成几套配置，数据可以挪到别的 APFS 盘。
- **影片和 3D PV** 导入的歌带影片就放影片，带 3D PV 就放 3D，人物、舞台和镜头都有。影片不转码。缺关键素材的退回影片或封面，并写明缺什么。
- **Eden** 官方 V5.6 的原始包当普通歌曲包导入，那 144 首保留固定的曲号。
- **更多歌曲与扩展成绩** 原生 300 个成绩槽保持原样。新增歌曲的成绩写入独立的 SQLite 扩展库，按稳定的歌曲身份、谱面修订、规则指纹和模式分开记录。支持任意歌曲PV号，游戏内部会自动重映射
- **长歌词** C 适配器接管超过原生 75 字节缓冲的歌词行，不截断文本。
- **难度开放** 参照 ExPatch 2.2 的非永久配置，开放已有的 Extreme 与 Extra Extreme 谱面。不写通关记录，不伪造成绩。
- **简体中文** 游戏语言、系统语言参数、NXNative 游戏内菜单和宿主提示均为简体中文。导入的歌缺字时现补字形，补不上的显示成方框。
- **触控与外设** 可编辑的 PS 式对称触控按键，可调整位置、大小和透明度。双摇杆不显示，在左半屏或右半屏按键以外的任意位置按下滑动，即以落点为中心驱动对应摇杆。外接手柄经 GameController 接入。iPad 外接键盘即插即用，默认键位见 [keyboard.tsv](profiles/0100F3100DA46000/keyboard.tsv)。iPad 在齿轮菜单的“键盘键位”里改，马上生效。Mac 在管理器的“设置 → 键位”里改，下次开游戏生效。
- **原生 120 帧** 原作以 60 帧运行，本工程在 120 Hz 屏幕上最高支持 120 帧，60 Hz 的屏幕按 60 帧。每一帧均由游戏原生渲染，不使用插帧。音符移动、判定和输入读取按 120 Hz 执行，歌曲速度和判定窗口与原作一致。人物动作保持每秒 60 次更新，播放速度与原作相同。

## 更新内容

### 0.3.7 把 3D PV 的帧率和音游逻辑帧率分开

以前要 120 帧，3D PV 也得跟着跑 120，碰上吃性能的歌，机身一热就掉帧，音符跟着一起卡。现在两边分开了，可以只把 3D PV 降到 60，音符和判定照样跑 120。

- **下载** iPad 和 iPhone 装 [1.0.9 的 IPA](https://github.com/Hatsunemiku3901831/PJDNX/releases/download/v0.3.7/PJDIOS-1.0.9.ipa)（推荐）或 [1.0.8 的 IPA](https://github.com/Hatsunemiku3901831/PJDNX/releases/download/v0.3.7/PJDIOS-1.0.8.ipa)，Mac 装 [DMG](https://github.com/Hatsunemiku3901831/PJDNX/releases/download/v0.3.7/PJDIOS-Mac-1.0.9.dmg)，都在[发布页](https://github.com/Hatsunemiku3901831/PJDNX/releases/tag/v0.3.7)。IPA 要自己重签，Mac 版第一次打开怎么放行，看 [0.3.6](#036-加入-mac-版) 的“怎么装”。
- **怎么调** iPad 点齿轮，进“MOD 管理 → 帧率”，Mac 去管理器的“设置 → 通用”，把“3D PV 帧率”选成 60，重启游戏生效。默认两项都是 120，不想动就不用管。
- **只动 3D** 打歌、PV 鉴赏和选衣装里的 3D 变成每秒 60 张，音符、血条和歌词还是 120。想全都 60，把“音游帧率”选成 60 就行，3D 会跟着走，判定也变成每秒 60 次。
- **省多少** Mac 上拿同一段 3D PV 比过，GPU 每帧的耗时少了一半。iPad 上试了三首，音游部分120帧稳如老狗，妈妈再也不用担心设备发热打歌掉帧了
- **这两种情况别调** 屏幕只有 60 Hz，或者开着低电量模式，两项都留在 120，不然 3D 会掉到 30。
- **Mac 看性能** 也在“设置 → 通用”，打开“左上角显示性能数据”，帧数、内存、CPU、GPU 随便勾，下次开游戏就有。
- **升级** 直接盖着装，存档、成绩和导过的歌都在。第一次打开要先准备几秒，iPad 上提示好了再退出重开。
- 还优化了性能，修复了一些BUG，现在导入速度更快了

### 0.3.6 加入 Mac 版

“歌姬计划M”有 Mac 版了，双击就能打歌，MOD 管理器也在应用里。和 iPad 版是同一套代码，安装包一样不带游戏、歌和密钥，都要自己导入。

- **要什么机器** Apple 芯片的 Mac，macOS 26.6 以上，Intel 的不支持。只做 1.0.9，没有 1.0.8。
- **怎么装** 打开 `PJDIOS-Mac-1.0.9.dmg`，把“歌姬计划M”拖进“应用程序”再双击。应用没有公证，第一次会被系统拦下，去“系统设置 → 隐私与安全性”点“仍要打开”。
- **怎么导** 第一次打开就是“游戏内容”页，把自己的 XCI 或 NSP 和 `prod.keys` 一起拖进窗口，点“开始导入”，导完点“开始游戏”。全套约 42 GB，M1 Pro 上实测 49 秒。
- **留够空间** 除了放游戏的地方，每次开游戏启动盘还要空出 10.7 GB，不够会提示。
- **管理 MOD** 歌曲包、衣装包和资源包拖进窗口，点“全部导入”，再点“应用更改”，下次开游戏生效。能搜索、筛选、写备注，开关、次序和备注可以按 ⌘Z 撤销。
- **多套配置** 开关和次序能存成几套。换回用过的一套，再点一次“应用更改”就好，不用重新等。
- **从 PC 搬 MOD** 把 PC 上整个 `mods` 文件夹拖进来就行。想沿用 PC 上的开关和次序，连旁边的 `config.toml` 一起拖。
- **怎么回到管理器** 在游戏菜单里点“MOD 管理”，或者按住 Option 打开应用，等管理器出来再松手。
- **切走会暂停** 切到别的应用，游戏会停住并静音，不是退出，切回来接着玩。
- **数据放哪** 默认在启动盘，可以在“设置”的“数据”里挪到别的 APFS 盘，exFAT 的盘不行。
- **构建** 先跑 `tools/build_app.py compile --rebuild`，再用 `tools/build_mac.py`，步骤看 [Harness.md](Harness.md#首次构建)。

### 0.3.5 支持游戏在设备上自己导入

以前要在 Mac 上把四十多 GB 的游戏打进应用，再整个装到 iPad 上。这次安装包只剩主程序，IPA 约 36 MB，装好 100 MB 左右，不带游戏、歌和密钥。游戏、DLC 和歌曲包都在设备上自己选进去。

- **怎么导** 第一次打开就是“游戏内容”页。选上自己的 XCI 或 NSP，再选自己的 `prod.keys`，点“开始导入”，导完退出再打开就能玩。NSZ、XCZ 要先还原，装在 zip、7z、rar 里的要先在电脑上解开。
- **别拿错版本** “歌姬计划M”要本体加 1.0.9 的更新，“歌姬计划”要 1.0.8 的，拿错了会直接告诉你。
- **多久、多大** 1.0.9 全套约 42 GB，文件放在 iPad 里，实测两分多钟导完。1.0.8 约 21 GB。空间紧就把文件放进应用的“导入”文件夹，可以一边导一边删，电脑上记得留一份。
- **DLC** 有几份装几份，以后随时能补。不过要玩 MOD 的话，强烈建议装齐（1.0.9 是 27 份），很多 MOD 都要用 DLC 里的动作、舞台和特效，PC 上也一样。
- **缺 DLC 会闪退的歌** DLC 14、15、33–37 一份都没装，又导入了《La Gata Bajo La Lluvia》和它要的动作包，一进歌就会闪退。这是上游就有的问题，1.0.9 补上其中任意一份就好。
- **以前装过“歌姬计划M”的** 直接盖着装就行，存档、成绩、导过的歌曲包和衣装都在，只是游戏要自己导一次。
- **Eden** 不再内置那 144 首，自己准备官方 V5.6 的原始包，当普通歌曲包导入。曲号不变，谱面没改过的，以前的成绩也接得上。
- **歌曲包** 字库放不下的字显示成方框，不再拒收。衣装包和歌曲包先导哪个都行。不想要影片，就勾上“不要影片”。
- **0.3.1 的两个已知问题** 都修了：声音是 MP3 的 MP4 不再闪退，少一档难度的歌也补上了。把那个包重新导入一次就好。
- **构建** 换成了 `tools/build_app.py`，步骤看 [Harness.md](Harness.md#首次构建)，也能出没签名的 IPA。以前的 `jp`、`eden144`、`diva` 三种大包不再出了。
- **试到哪一步** 在 iPad 上用 XCI 导过 1.0.9 全套，打歌、看 PV、旧存档都正常。iPhone、1.0.8、NSP、外接盘和增删 DLC 还没上真机试，Eden 只在 Mac 上用拼出来的包试过。

### 0.3.1 加入对MOD歌曲的3DPV和公共素材包的支持

以前在设备上导入的歌，背景只有一张封面图。现在包里带影片就放影片，带 3D PV 就放 3D，人物、舞台、镜头都有。

- **影片** 包里的 USM 和 MP4 都能放，不转码，画质和原来一样。
- **3D PV** 从别的作品移植的、玩家自己做的 Edit PV 都能放。缺关键素材的会退回影片或封面，并写明缺什么。
- **公共包** 动作、舞台、特效这类没有歌的素材包也能导入了。导入一次，别的歌缺素材时会自动来这里找。
- **带 DLL 的歌曲包** 不再整包拒收。DLL 不会运行，靠它做的效果会没有，歌照样能打。
- **动作变慢** 以前 120 Hz 下人物跳舞只有一半速度，官方曲也一样，这次修好了。
- **以前导入的歌** 成绩都在，把包重新导入一次就有 PV。
- **已知问题** MP4 的声音如果是 MP3 格式，进歌会闪退，先去掉声音再导入。有些移植包的歌会少一档难度，暂时没有提示。

### 0.3 加入对1.0.9的支持

应群友的需求，目前本项目已支持互联网上更常见更容易找到的的1.0.9，带上シーズン3 的 7 份 DLC，比原来多 73 首歌。用它做出来的是一个新应用“歌姬计划M”，不是旧“歌姬计划”的升级，两个可以同时装，互不影响。手里的游戏文件是哪一版，就做哪一个应用，两版的文件不能混着用。只需要自备对应的XCI/NSP自己解包即可

| | 歌姬计划M | 歌姬计划 |
| --- | --- | --- |
| 游戏版本 | 1.0.9，27 份 DLC | 1.0.8，20 份 DLC |
| 怎么构建 | 默认就是它 | 每条命令前面加 `PJD_PACKAGE=v524288` |
| 应用大小 | 约 44 GB | 约 23 GB |

- **功能** 两个应用一样。存档、成绩和导入的包各存各的，同一个歌曲包要各导入一次。
- **背景影片** 官方歌曲自带的影片以前放几帧就停，现在能从头放到尾。“歌姬计划”重新构建以后也有。
- **安装** 不再生成 IPA。签好名的 `DmIOS.app` 可以用 `xcrun devicectl device install app` 装到设备上。
- **验收** 2026-12-24 在 iPad 上用新档核对了“歌姬计划M”的シーズン3 曲目、七包导入和影片播放。旧档迁移仅在 Mac 上验证。

下面 0.21 和 0.2 写的功能和限制，两个应用都一样，验收结果只是“歌姬计划1.0.8”的。

### 0.21 衣装和资源包

“歌姬计划”除了歌曲包，还能在设备上导入 DivaModLoader 格式的衣装包和资源包。导入的入口和“MOD 管理”与 0.2 相同，一个包里可以同时有几种。

- **能导入** 新增的衣装、发型和配饰，导入以后直接拥有，不用购买。也收与日版同名的资源：2D 图集、模型、音效、背景音乐、镜头和舞台特效，以及灯光、舞台等参数文件。
- **不收** 带 DLL 的包整包拒收。加密的归档、谱面改动、曲目表、原曲音频、动作、2D 动画、影片和文字表不收，日版没有的文件跳过。
- **生效** 导入以后点“应用更改”，退出游戏再打开才生效。几个资源包改同一个文件时，排在上面的优先，次序可以拖动。
- **上限** 衣装最多 390 套，发型和配饰合计最多 689 件，满了就拒收。一套的贴图超过 64 MiB 时自动缩小，导入结果里会写明。
- **歌曲指定的衣装** 歌曲包指定了衣装包里的某一套时，先导入衣装包，再导入歌曲包。
- **界面文字** 界面图片多半是英文或日文的，换上以后，那部分中文会变成包里的文字。
- **验收** 已在 iPad Pro 11 英寸（第四代）上核对导入、换装、演奏、排序和删除，内存峰值 2073 MiB。舞台和 PV 参数文件的画面效果没有核对过。

### 0.2 设备端集成 MOD 管理器

新增独立应用“歌姬计划”，直接在设备上导入和管理歌曲包，换歌不必再回到 Mac 重新构建、签名和安装。应用内置原版、20 份 DLC 和 Eden 144 预设，与 EDAN 使用不同的应用标识和存档，可以并存。

- **导入** 在“文件”App 里把 ZIP、7z 或 RAR 分享给“歌姬计划”，或者把压缩包、解压后的文件夹放进它的“MOD 导入”文件夹。一个包里只有部分歌曲合格时，导入合格的，其余逐首列出原因。
- **管理** 从游戏内的齿轮菜单打开“MOD 管理”，可以启用、停用、删除歌曲包，查看每首歌的曲号、难度或未通过的原因。重新导入同一个包即为更新。点“应用更改”并重启游戏后生效，删除歌曲包会保留成绩。
- **检查** 设备与 Mac 共用同一个 Swift 内核 [PJDModKit](native/modkit)，对[歌曲包](#歌曲包)的要求相同。每次启动逐文件核对导入的内容，不通过就只用签名包内的内容。
- **限制** 导入时需要约三倍于压缩包的可用空间。游戏字库缺字时的补字空间共 1,080 格，Eden 144 预设已占 864 格，标题和歌词缺字较多的包可能被拒。
- **验收** 已在 iPad Pro 11 英寸（第四代）上核对从“MOD 导入”文件夹导入两个 ZIP 包（共 111 首），以及启用、停用、删除后重导、演奏和成绩接续。分享后直接导入、7z 歌曲包、更新和此后的几处修补，在装 0.21 时核对过。RAR 歌曲包和部分合格只在 Mac 上验过。

完成[首次构建](#首次构建)后，先生成 Eden 预设（素材见[构建选项](#构建选项)），再构建应用。照下面原样跑，做出来的是“歌姬计划M”，放在 `private/v589824/devmods/ios/diva/release/DmIOS.app`。要做“歌姬计划”，两条命令前面都加 `PJD_PACKAGE=v524288`，放在 `private/devmods/ios/diva/release/DmIOS.app`。

```sh
.venv/bin/python -B tools/build_edan.py --preset eden144 --content-only
.venv/bin/python -B tools/build_edan.py --preset diva --team <开发团队 ID>
```

## 项目状态

开发中。1.0.9 的主要功能在 iPad 和 Mac 上已经跑通，iPhone 和几种导入方式还没上真机。各级验收分开记录，前一级通过不能代替后一级。

| 级别 | 现状 |
| --- | --- |
| 构建 | 两个版本的 IPA 和 1.0.9 的 Mac 应用都编译过，逐个核对过包里的文件。开发签名只做过 1.0.9，没签名的 IPA 还没有重签、安装过 |
| 无窗口测试 | 在 Mac 上用自备的包试过正式的导入代码，两个版本的本体和全部 DLC 摘要都对。1.0.9 换着几种 DLC 组合启动，看过选曲、歌词、另唱、影片、3D PV 和导入的衣装。1.0.8 换成现在的安装包以后没有实跑 |
| Mac 版 | 2026-12-29，M1 Pro、macOS 26.7.4，1.0.9。从拖进“应用程序”、放行、导入到打完一首歌走过一遍，28 份镜像导入共 49 秒。歌曲包、衣装包、资源包、PC 的 `mods` 文件夹、多套配置、改键位和换数据位置都试过，换回来以后成绩还在。外接盘是用磁盘映像顶替的 |
| iPad 真机 | 2026-12-27，iPad Pro 11 英寸（第四代），1.0.9。盖着旧版安装，存档和成绩都在。从 XCI 导入本体和 27 份 DLC，共 41.94 GB，写入 96 秒，整理 32 秒。挂着 125 首导入的歌打了两首 EX，看完一首 PV，画面约 120 FPS，游戏进程内存最高 1338 MiB。MOD 的影片、3D PV 和衣装是 2026-12-25 用旧的大安装包在同一台 iPad 上核对的。2026-12-29 换上和 Mac 版共用的新内核，停用启用、分享导入、PC 的 `mods` 文件夹、删一份 DLC 再从解开的文件夹补回、触控打导入的 3D 歌都正常。2026-12-30 试了外接键盘和改键位，也正常 |
| 真机还没试 | iPhone、1.0.8、从 NSP 导入、从 XCI 补一份 DLC、外接盘、导到一半接着导和 Eden 的原包 |
| Mac 版还没试 | 从下载的 DMG 装一遍再放行、把整套数据搬到真的外接盘、把 iPad 的整份数据接过来用、歌中合盖和换耳机 |
| 还没核对 | iPad 上的外接手柄、断网启动、触控到判定的延迟，Mac 版窗口和全屏的帧率 |
| 单仓库 | 构建只用仓内的运行层，不需要外部 NXNative 检出。用全新克隆加私有输入从零构建还没有验收 |
| 0.3.7 新加的 | 3D PV 单独降到 60 帧，iPad 上看过。Mac 版左上角的性能数据、封面收得更宽|

已知限制：

- DLC 14、15、33–37 一份都没装时，用到官方特效的 3D PV 一进歌会闪退，目前碰上的只有《La Gata Bajo La Lluvia》加它要的动作包。这是上游就有的限制，1.0.9 装上其中任意一份就好。1.0.8 没有这几份 DLC，照代码看同样会闪退。
- 120 Hz 下粒子特效的速度只有原作的一半，还没修。
- 机身热起来以后，3D PV 会掉帧，官方曲也一样。
- 游戏最后停在一首导入的歌上，后来把那个包删了或停用了，下次进选曲会闪退，还没修。把包装回来并应用，应当就能进。
- Mac 版挪过数据以后，如果默认位置里没装过游戏、但那边的“导入”文件夹还放着游戏包，点“放回默认的位置”会把那些包一起删掉，不提示。先把包拿出来再点，还没修。

逐项现状见各[领域入口卡](#文档)。

## 环境要求

- Apple Silicon Mac，安装 Xcode（含 iPhoneOS SDK、Metal Toolchain 和 Swift）、[XcodeGen](https://github.com/yonaskolb/XcodeGen) 和 Python 3.12。Metal Toolchain 最低 32023.920。已验证的组合为 macOS 26.7.4、Xcode 27.3、iPhoneOS SDK 27.3、Metal 32023.928、XcodeGen 2.49.1 和 Python 3.12.0。不需要 FFmpeg。
- 自己的 Apple 开发团队，以及包含目标设备的开发描述文件。免费的个人团队也行，描述文件 7 天到期。只编 Mac 版不需要。
- 目标设备是 M1 以上的 iPad，或者 A17 Pro 以上的 iPhone（15 Pro 起），系统 iOS / iPadOS 26 以上。更早的芯片不支持游戏用的 BC 贴图，打不开。Mac 版要 Apple 芯片和 macOS 26.6 以上，Intel 的不支持。
- 足够的磁盘空间。Mac 上要放得下游戏明文，1.0.9 约 42 GB，1.0.8 约 21 GB，构建只读不复制，中间文件另要几 GB。设备上要多少见[导入游戏](#导入游戏)。
- 着色器译器 `dmsh_xlate` 和 `spirv-cross` 已作为 macOS 可执行文件随运行层提供，无需另装。

## 首次构建

完整步骤以 [Harness.md 的首次构建](Harness.md#首次构建) 为准，这里是概要。先在项目根建立虚拟环境：

```sh
python3.12 -m venv .venv
.venv/bin/python -B -m pip install -r tools/requirements-macos.txt
```

再准备下列输入，并用 [import_inputs.py](tools/import_inputs.py) 导入明文，命令见 Harness。编应用要整套明文，DLC 一份都不能少，在设备上玩才可以不全。`private/` 被 Git 忽略。

| 输入 | 内容 |
| --- | --- |
| JP 明文，整套 1.0.9 或整套 1.0.8 | 已合并更新的 RomFS、更新版 ExeFS、全部 DLC 的 RomFS（1.0.9 是 27 个，1.0.8 是 20 个），位置不限，导入时只读。各目录的要求见[输入准备](docs/cards/workspace.md#输入准备) |
| `private/v589824/jp109/`，1.0.8 是 `private/jp108/` | 导入时生成的内容索引 `pjd-content.index.json` 和记着各目录位置的 `inputs.json`，不用手动准备。明文挪了地方要重新导入 |

内容索引按这一版的 `content-lock.json`（在 `profiles/v589824/` 或 `profiles/v524288/` 下）里固定的 SHA-256 校验，标题、版本和 DLC 清单也逐项核对。然后编译和签名：

```sh
.venv/bin/python -B tools/build_app.py compile --rebuild
.venv/bin/python -B tools/build_app.py sign --team <开发团队 ID>
```

第一条生成 ARM64 对象和 Metal 库，编译没签名的应用并核对包里的文件。第二条编译并开发签名，本机没有合用的描述文件时后面加 `--provision`。签好的应用是 `private/v589824/devmods/app/signed/DmIOS.app`，1.0.8 的在 `private/devmods/app/signed/`。只有签名和包内回读都通过，才会替换上一份。脚本不安装应用，连上设备以后自己装：

```sh
xcrun devicectl device install app --device <设备名> private/v589824/devmods/app/signed/DmIOS.app
```

## 构建选项

| 动作 | 作用 |
| --- | --- |
| `check` | 只检查工具、明文，以及 ARM64 对象和 Metal 库在不在，不编译。首次构建以前会报缺后两样 |
| `compile` | 编译没签名的应用，并核对包里的文件 |
| `sign` | 编译、开发签名并核对，放进 `devmods/app/signed/` |
| `ipa` | 重新编译并核对，打成没签名的 `devmods/app/public/PJDIOS-<版本>.ipa`，不用先签名。要用自己的签名工具重签以后才能装 |

| 参数 | 作用 |
| --- | --- |
| `--rebuild` | 重新生成 ARM64 对象和 Metal 库，首次构建要加。`check` 没有这一项 |
| `--team <ID>` | 只有 `sign` 有。指定开发团队，也可设置环境变量 `PJD_TEAM`，都没给就沿用上次签好的应用里的 |
| `--provision` | 只有 `sign` 有。允许 Xcode 更新开发描述文件，默认只用本机已有材料 |
| `--bundle-prefix <前缀>` | 改应用标识的前缀，也可设置环境变量 `PJD_BUNDLE_PREFIX`，后面自动加 `.diva`，Mac 版只认环境变量，加的是 `.mac`。两个版本要设得不同，不然后装的会盖掉先装的 |

选游戏版本用环境变量 `PJD_PACKAGE`，写在每条命令最前面：`v589824` 是 1.0.9，不写就是它，产物在 `private/v589824/` 下；`v524288` 是 1.0.8，产物在 `private/` 下。两个版本的应用标识不同，数据容器和存档互不影响。参数以 `--help` 为准。

上面都是 [build_app.py](tools/build_app.py) 的，做 iPad 和 iPhone 版。Mac 版用 [build_mac.py](tools/build_mac.py)，先跑过一次 `build_app.py compile --rebuild`，再用 `compile` 编译、`check` 核对、`zip` 打包，产物在 `private/v589824/devmods/macapp/` 下。1.0.8 的 Mac 版只能编译检查。各子命令见[输入准备](docs/cards/workspace.md#输入准备)。

旧入口 `tools/build_edan.py` 和 `jp`、`eden144`、`diva` 三种预设已经删掉，更新内容里 0.2 的那两条命令不要再用。

## 导入游戏

第一次打开应用就是“游戏内容”页，以后从游戏内的齿轮菜单进“MOD 管理”，第一行就是它。选上自己的游戏包和密钥，点“开始导入”，导完退出再打开就能玩。Mac 版把文件拖进窗口就行，导完点“开始游戏”。以后要回到管理器，在游戏菜单里点“MOD 管理”，或者按住 Option 打开应用，等管理器出来再松手。

- **认什么** XCI、NSP（单个文件，或者拆成 `00`、`01` 的文件夹）、散的 NCA 和票据，以及解开的文件夹。NSZ、XCZ 要先还原，装在 zip、7z、rar 里的先在电脑上解开。
- **选哪几样** 本体和对应版本的更新，DLC 有几份选几份。加密的包还要从自己主机导出的 `prod.keys`，它只留在这台设备上，不进备份，随时能删。别的地区和别的版本不收。
- **要多大** 1.0.9 全套写出来 41.94 GB，1.0.8 是 20.56 GB，另外要给游戏留 2.15 GB。Mac 上每次开游戏，启动盘还要空出 10.7 GB。
- **怎么放进去** 在应用里直接选，外接盘上的就地读，不会先拷一份。也可以用“文件”App 放进应用的“导入”文件夹，这样能一边导一边删掉原文件，电脑上记得留一份。
- **DLC** 随时能补、能删。要玩 MOD 的建议装齐，很多 MOD 要用 DLC 里的动作、舞台和特效，PC 上也一样。
- **核对** 每次启动只核镜像的大小和索引，要整个查一遍就点“检查全部文件”。有坏的就不开游戏，把标着“坏了”的重新导入一次。

## 歌曲包

在“MOD 管理”右上角点“导入”去选，从“文件”App 分享给应用，或者放进应用的“导入”文件夹，都可以。Mac 版直接拖进管理器窗口。ZIP、7z、RAR 和解开的文件夹都收，加密或分卷的压缩包不收。PC 上的整个 `mods` 文件夹也能一次给，连旁边的 `config.toml` 一起给，就沿用 PC 上的开关和次序。导完点“应用更改”，退出游戏再打开才生效。典型的 DML 歌曲包如下，歌号和文件名取自包自身的声明。

```text
曲包甲/
  config.toml
  rom/
    mod_pv_db.txt
    script/pv_1234_extreme.dsc
    sound/song/pv_1234.ogg
    2d/spr_sel_pv1234.farc
    2d/spr_sel_pvtmb.farc
    movie/pv_1234.usm
```

- **每首歌要有** 可解析的普通 DSC 谱面、本曲的选曲封面，以及主唱和声明的另唱 OGG。没有缩略图就用封面画一张，歌词没有字的先空着，影片和 3D 素材可有可无。只有部分歌合格的包，导入合格的，其余逐首写明原因。也接受本项目的 `a1-song-pack/1` 单曲包。
- **影片** 收 USM 和 MP4，编码是 VP9 或 8 位 H.264，一部不超过 512 MiB。不想要影片，导入前勾上“不要影片”。
- **3D PV** 缺舞台、动作或背景图的退回影片或封面。没有歌、只有动作、舞台、特效的公共素材包导入一次，别的歌缺素材时会来这里找。
- **衣装和配饰** 导入以后直接能穿，不用买。最多导入衣装 393 套，发型和配饰合计 690 件。歌曲指定的衣装还没装时先穿默认的，装上以后自动换回来。
- **资源包** 替换日版同名的 2D 图集、模型、音效、背景音乐、镜头和舞台特效等文件。几个包改同一个文件时，排在上面的优先，次序可以拖动。
- **Eden** 谱面没改过的，以前的成绩接得上。Core 里只收歌词和核对过的另唱，它的 3D 素材和三首整歌不收，所以有 25 首带 3D 场景的歌只放影片或封面。
- **放不了的** 用 New Classics 新音符的谱面和没有音符的谱面不收。加密的 USM，HEVC、AV1 和 10 位的影片，还有一首超过 220 MB 的 3D 放不了，歌照收，背景退回影片或封面。DLL 插件不会运行，靠它做的效果会没有，歌照样能打。
- **空间** 只解用得到的文件。压缩包要的空间是这些文件的总大小加上其中最大的一个 MOD，文件夹只算总大小。
- **成绩身份** 由包配置中的 id（缺失时用名称和作者，再缺时用目录名）加原 PV 号组成，修改这些信息会产生新的成绩身份。导入过的歌曲优先沿用上次的运行号。停用或删除歌曲包，成绩都留着。
- **出错时** 没通过的原因写在“导入结果”里，上次应用好的内容保持不变。每次启动核对导入内容的清单和文件大小，有一处不对就先全部停用，原版照常能玩，点“应用更改”重新生成。

## 检查与测试

```sh
.venv/bin/python -B -m unittest tests.test_features
.venv/bin/python -B -m unittest discover -s tests
swift test --package-path native/modkit
.venv/bin/python -B tools/check_index.py
```

第一条是轻量回归，测宿主头文件和高刷改写，不读取任何私有数据。第二条是全部 Python 回归，要先编过 Swift 内核（`swift build --package-path native/modkit -c release`，编过应用的不用另编），都只用自制数据。第三条是 Swift 内核自己的用例，只用自制的包。第四条检查文档骨架、本地链接、代码归属和文档行数，修改文档或增删源码文件后运行。

## 目录结构

| 路径 | 内容 |
| --- | --- |
| [native/runtime](native/runtime) | 内置的 NXNative 运行层：装载器与 Horizon 服务、NVN 到 Metal 的图形层、iOS 工程模板、着色器工具和第三方库。来源提交、原始摘要和本地改动记录在 [ORIGIN.json](native/runtime/ORIGIN.json) |
| [native](native) 其余目录 | `apple` 是两端的入口和界面：iPad 的“游戏内容”和“MOD 管理”两页、能留在后台的导入，Mac 的启动、菜单和 SwiftUI 管理器。`eden` 是接上成绩与歌词的固定会话。`modkit` 是 Swift 内核：PJDModKit 读游戏包、写镜像，检查、转制和合并导入的 MOD，PJDManage 是两端共用的管理逻辑，`pjdmod` 是 Mac 上用的命令行工具 |
| [features](features) | 内置功能插件：扩展成绩、四位源曲号、衣装映射、原生高刷、动作步长、长歌词、难度开放、达成率显示、简中、触控、键盘、扩展精灵表、曲号范围、3D PV 帧率、导入衣装的名称、缺 DLC 时的补丁查找和移植动作的定格 |
| [pjdios](pjdios) | 主机端 Python 工具：输入校验、ARM64 改写、着色器转制、iOS 工程生成与回读、Mac 应用的打包和无窗口测试。[common.py](pjdios/common.py) 统一解析路径与版本 |
| [tools](tools) | 构建入口 [build_app.py](tools/build_app.py) 和 [build_mac.py](tools/build_mac.py)、明文导入 [import_inputs.py](tools/import_inputs.py)、文档检查 [check_index.py](tools/check_index.py)、生成内核常量表的 [dump_tables.py](tools/dump_tables.py) 和 Python 依赖清单 |
| [profiles/0100F3100DA46000](profiles/0100F3100DA46000) | 两版共用的功能清单、键位表、认 Eden 歌和另唱的表，以及已复核的逐曲表。游戏配置、镜像登记表、改写点地址和输入摘要每版一份，在旁边的 `v589824/`、`v524288/` |
| [tests](tests) | Python 回归和 C 夹具，公开测试只用自制数据 |
| [docs/cards](docs/cards) | 十张领域入口卡 |
| `MODS/`、`PROJECT/`、`local/`、`private/` | 本机的测试用歌曲包、专题、计划和验收报告、私有输入、证据和产物，不入库 |

## 文档

- [Harness.md](Harness.md)：工程入口，包括上手命令、日常检查和按任务选择领域的路由表。
- [AGENTS.md](AGENTS.md)：协作规则与编码规范。
- 领域入口卡：[host](docs/cards/host.md) · [graphics](docs/cards/graphics.md) · [catalog](docs/cards/catalog.md) · [charts](docs/cards/charts.md) · [media](docs/cards/media.md) · [audio](docs/cards/audio.md) · [lyrics](docs/cards/lyrics.md) · [modules](docs/cards/modules.md) · [scores](docs/cards/scores.md) · [workspace](docs/cards/workspace.md)。每张卡写明该领域的现状、已定结论、未决项和代码归属。

入口卡里指向 `PROJECT/` 和 `private/` 的链接，以及写成“本机 `local/memory/…`”的出处，只在本机可用，在公开仓库中打不开。

## 致谢与许可

本仓库自己的代码采用 [MIT 许可](LICENSE)，第三方代码各按原许可。编进应用的各项许可全文，在应用里“游戏内容”页最后一行“第三方许可”可以看。

| 来源 | 用途 | 许可 |
| --- | --- | --- |
| [NXNative](https://github.com/seedds/nxnative)（提交 `703b16ba`） | 运行层，位于 `native/runtime`，含本地改动 | MIT，见 [LICENSE](native/runtime/LICENSE) |
| dav1d、libvpx、Opus、stb_vorbis、Ryujinx 着色器库、Vulkan-Headers、SPIRV-Cross，以及 deko3d、MacNativeGames 等改编片段 | 随运行层提供的第三方代码 | 各自原许可，见 [third_party/README.md](native/runtime/dm/third_party/README.md) |
| TOMLDecoder、libarchive、liblzma、stb_vorbis | 编进 Swift 内核的第三方代码 | 各自原许可，见 [THIRD-PARTY.md](native/modkit/THIRD-PARTY.md) |
| [Open-PD-Script-Editor](https://github.com/nastys/Open-PD-Script-Editor) | DSC 指令参数个数表，用于 Swift 内核 | MIT，见 [LICENSE-DSC.txt](native/modkit/LICENSE-DSC.txt) |
| [MikuMikuLibrary](https://github.com/blueskythlikesclouds/MikuMikuLibrary) | 只参考加密归档的格式和常量，未包含其代码 | MIT，见 [NOTICES.txt](native/apple/NOTICES.txt) |
| [DivaModLoader](https://github.com/blueskythlikesclouds/DivaModLoader) v0.0.16 | 只参考歌曲包、衣装包和资源包的格式约定，未包含其代码 | MIT |
| [ExPatch](https://github.com/nastys/ExPatch) v2.2 | 只参考难度开放的行为定义，未包含其代码或 DLL | MIT |
| Eden Project 及各歌曲 MOD | 由用户自己准备和导入。仓库只保存包 ID、曲号、文件路径和摘要 | 归原作者 |
