# PJDIOS

把 Nintendo Switch 日版《初音ミク Project DIVA MEGA39's》（`0100F3100DA46000`）和它的 DLC 移植到 iOS 的离线自用工程。同一套代码支持两个游戏版本：默认是 1.0.9 加 27 份 DLC，也能做 1.0.8 加 20 份 DLC。运行层基于仓内的 [NXNative](https://github.com/seedds/nxnative)：在 Mac 上离线改写游戏的 ARM64 代码，由宿主实现 Horizon 系统服务，并把 NVN 图形转到 Metal。歌曲和功能性 MOD 在 Mac 上合并，编进一个开发签名的应用，选曲、判定和结算都由原游戏完成。

> PJDIOS is a personal, offline iOS port of the Japanese Nintendo Switch release of *Hatsune Miku: Project DIVA MEGA39's* (v1.0.9 with 27 DLC by default, or v1.0.8 with 20 DLC), built on the NXNative runtime. This repository holds build tools, host adapters and configuration only. No game data, keys or songs are included, and you must supply your own. Documentation is in Chinese.


## 功能

- **原版玩法** 由原游戏选曲、判定、演奏和结算。保留本体、DLC、原选曲顺序和 Mix Mode，使用标准判定
- **自选歌曲** 把普通 DivaModLoader（DML）歌曲包放进 `MODS/`，在 Mac 上转制、分配运行号，再合并 PV 库、选曲表和精灵图集。曲号容量不足会在转制前停止，重复身份或资源冲突会中止整批处理。
- **更多歌曲与扩展成绩** 原生 300 个成绩槽保持原样。新增歌曲的成绩写入独立的 SQLite 扩展库，按稳定的歌曲身份、谱面修订、规则指纹和模式分开记录。
- **长歌词** C 适配器接管超过原生 75 字节缓冲的歌词行，不截断文本。
- **难度开放** 参照 ExPatch 2.2 的非永久配置，开放已有的 Extreme 与 Extra Extreme 谱面。不写通关记录，不伪造成绩。
- **简体中文** 游戏语言、系统语言参数、NXNative 游戏内菜单和宿主提示均为简体中文，并按本次曲目补全图集和字形。
- **触控与外设** 可编辑的 PS 式对称触控按键，可调整位置、大小和透明度。双摇杆不显示，在左半屏或右半屏按键以外的任意位置按下滑动，即以落点为中心驱动对应摇杆。外接手柄经 GameController 接入。iPad 外接键盘即插即用，键位在构建时从 [keyboard.tsv](profiles/0100F3100DA46000/keyboard.tsv) 编入宿主。
- **原生 120 帧** 原作以 60 帧运行，本工程在 120 Hz 屏幕上最高支持 120 帧。每一帧均由游戏原生渲染，不使用插帧。音符移动、判定和输入读取按 120 Hz 执行，歌曲速度和判定窗口与原作一致。人物动作保持每秒 60 次更新，播放速度与原作相同
- **可选 Eden 144 预设** `--preset eden144` 从本地准备的标准素材重建 144 首的固定组合，含三套衣装和 Core 另唱，再追加自选歌曲。

`jp` 和 `eden144` 预设的内容在 Mac 上一次确定。设备只读取签名包内的 `MOD/`，不扫描或热加载外部文件，换歌需要重新构建、签名和安装。文档中把这类整合版称为 EDAN。要在设备上换歌、加衣装或替换资源，用下面的“歌姬计划”。

## 更新内容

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

开发中，iPad 上的游戏内验收只完成了一部分。各级验收分开记录，前一级通过不能代替后一级。

| 级别 | 现状 |
| --- | --- |
| Apple 构建 | 原版、双曲对照、整合版和“歌姬计划”都完成过 iOS 编译、链接、开发签名和包内回读 |
| Mac 运行 | 三种组合都在 Mac 上从原菜单运行过，核对了新增歌曲、简中、另唱、衣装、长歌词，以及超过 300 条成绩的写入与复读。“歌姬计划”另外核对了导入的衣装、发型和替换的资源 |
| iPad 真机 | 在 iPad Pro 11 英寸（第四代）上，整合版的单个 IPA 可以原位升级并保留存档，触控演奏四首歌，画面约 120 FPS。“歌姬计划”的情况见[更新内容](#更新内容)。断网启动与重开、触控到判定的延迟、外接手柄和键盘，以及原版和双曲版待核对 |
| 单仓库 | Apple 构建主线直接使用仓内运行层，不需要外部 NXNative 检出。用全新克隆加私有输入从零构建全部组合尚未验收 |

上表是 1.0.8 的结果。2026-12-24，1.0.9 的“歌姬计划M”已签名并与旧版并排安装在 iPad 上。导入后重开，挂载了 255 首附加歌曲，衣装和资源均生效。六人曲《Catch the Wave》背景正常，《Leia》切回前台后能从暂停处播到结尾。1.0.9 的 EDAN 和 jp 已编译、回读，仅在 Mac 上运行过。

功能性 MOD 与曲库分离后，Eden 144 预设已从标准素材完整重建，清单与原锁一致，整合版也重新完成了编译、签名和打包。正式 PV、Edit 与 F 2nd 场景、Eden 的其余衣装和部分待处理歌曲仍未支持。逐项现状见各[领域入口卡](#文档)。

## 环境要求

- Apple Silicon Mac，安装 Xcode（含 iPhoneOS SDK、Metal Toolchain 和 Swift）、[XcodeGen](https://github.com/yonaskolb/XcodeGen) 和 Python 3.12。FFmpeg / FFprobe 只在全部回归和内容对照工具里用，构建不需要。已验证的组合为 macOS 26.7.4、Xcode 27.3、iPhoneOS SDK 27.3、Metal 32023.928、XcodeGen 2.49.1 和 Python 3.12.0。
- 自己的 Apple 开发团队，以及包含目标设备的开发描述文件。
- 足够的磁盘空间。1.0.9 的本体与 DLC 明文约 42 GB，打成的镜像和签好的应用也各有四十多 GB，还要留出中间文件的地方。1.0.8 的各项约是一半。
- 着色器译器 `dmsh_xlate` 和 `spirv-cross` 已作为 macOS 可执行文件随运行层提供，无需另装。

## 首次构建

完整步骤以 [Harness.md 的首次构建](Harness.md#首次构建) 为准，这里是概要。先在项目根建立虚拟环境：

```sh
python3.12 -m venv .venv
.venv/bin/python -B -m pip install -r tools/requirements-macos.txt
```

再准备下列输入，并用 [import_inputs.py](tools/import_inputs.py) 导入明文，命令见 Harness。`private/` 和 `MODS/` 都被 Git 忽略。

| 输入 | 内容 |
| --- | --- |
| JP 明文，整套 1.0.9 或整套 1.0.8 | 已合并更新的 RomFS、更新版 ExeFS、全部 DLC 的 RomFS（1.0.9 是 27 个，1.0.8 是 20 个）、解码后的图集和更新包 control 区，位置不限，导入时只读。各目录的要求见[输入准备](docs/cards/workspace.md#输入准备) |
| `private/v589824/jp109/`，1.0.8 是 `private/jp108/` | 导入生成的内容索引 `pjd-content.index.json`、定位文件和三份自备件，不用手动准备 |
| `MODS/` | 自己的歌曲包，目录或压缩包（ZIP、7z、RAR），可以留空 |

内容索引按这一版的 `content-lock.json`（在 `profiles/v589824/` 或 `profiles/v524288/` 下）里固定的 SHA-256 校验，标题、版本和 DLC 清单也逐项核对。然后预检、从明文重建并生成 Xcode 工程，最后编译和签名：

```sh
.venv/bin/python -B tools/build_edan.py --check-inputs
.venv/bin/python -B tools/build_edan.py --rebuild --prepare-only
.venv/bin/python -B tools/build_edan.py --team <开发团队 ID>
```

第一条只检查，不编译。第二条重建镜像、ARM64 对象和双平台 Metal 库，并生成 Xcode 工程。第三条合并歌曲、编译并开发签名，签好的应用是 `private/v589824/mac/ios/jp-mods/release/DmIOS.app`，1.0.8 的在 `private/mac/ios/jp-mods/release/`。只有签名和包内回读都通过，才会替换上一份。脚本不安装应用，也不删除旧构建或歌曲包。

## 构建选项

| 参数 | 作用 |
| --- | --- |
| `--preset jp` | 默认。只用本体、DLC 和自选歌曲，`MODS/` 为空时只构建原版加内置功能 |
| `--preset eden144` | 先从 `private/MOD/ready/` 的标准素材重建 Eden 144 组合，再追加自选歌曲，`MODS/` 可以为空 |
| `--preset diva` | 构建在设备上导入歌曲、衣装和资源包的“歌姬计划M”（选 1.0.8 时是“歌姬计划”），不读 `MODS/`，需要先生成 Eden 144 预设，步骤见[更新内容](#更新内容) |
| `--check-inputs` | 只检查运行层、输入路径和工具 |
| `--plan` | 只列出本次歌曲、运行号和剩余容量，不转制、不编译 |
| `--content-only` | 只生成并校验 MOD 内容，不需要 ARM64 对象、Metal 库或签名 |
| `--rebuild` | 从明文重建镜像、ARM64 对象和双平台 Metal 库 |
| `--prepare-only` | 生成合并产物和 Xcode 工程，停在编译签名之前 |
| `--mods <目录>` | 改用另一个歌曲包目录 |
| `--team <ID>` | 指定开发团队，也可设置环境变量 `PJD_TEAM` |
| `--provision` | 允许 Xcode 更新开发描述文件，默认只用本机已有材料 |

选游戏版本用环境变量 `PJD_PACKAGE`，写在每条命令最前面：`v589824` 是 1.0.9，不写就是它；`v524288` 是 1.0.8。要更新已经装好的 1.0.8 应用，就选 1.0.8。三种预设使用不同的应用标识和工作区（`jp-mods`、`edan-mods`、`diva`），两个版本之间也不同，数据容器和存档互不影响。参数以 `--help` 为准，输入格式、Eden 预设所需素材和产物位置从 [catalog](docs/cards/catalog.md) 入口卡进入。

## 歌曲包

`MODS/` 下每个子目录或压缩包（ZIP、7z、RAR）是一个包，可以同时放多个，同一个包只放一份。典型的 DML 目录如下，歌号和文件名取自包自身的声明。

```text
MODS/
  曲包甲/
    config.toml
    rom/
      mod_pv_db.txt
      script/pv_1234_extreme.dsc
      sound/song/pv_1234.ogg
      2d/spr_sel_pv1234.farc
      2d/spr_sel_pvtmb.farc
  曲包乙.zip
```

- 每首歌需要可解析的普通 DSC 谱面、本曲的选曲封面和缩略图、主唱与声明的另唱 OGG，以及所需歌词。也接受本项目的 `a1-song-pack/1` 单曲包。
- DLL 插件、整套覆盖包、依赖新场景的 MOD 不能当作普通歌曲包导入。依赖新衣装的只有“歌姬计划”能收，先导入那套衣装。加密或分卷的压缩包不收。
- 成绩身份由包配置中的 id（缺失时用名称和作者，再缺时用目录名）加原 PV 号组成，修改这些信息会产生新的成绩身份。已发布过的歌曲优先沿用上次的运行号。
- 导入失败时，日志会指出包名、PV、具体引用或冲突，上次成功的产物保持不变。

## 检查与测试

```sh
.venv/bin/python -B -m unittest tests.test_features
.venv/bin/python -B -m unittest discover -s tests
.venv/bin/python -B tools/check_index.py
```

第一条是自选模式的轻量回归，不读取任何私有数据。第二条是全部回归，需要 PATH 上的 FFmpeg 和已编译的 Swift 内核（运行一次构建入口就会编译），少数用例依赖本机的私有输入。第三条检查文档骨架、本地链接、代码归属和文档行数，修改文档或增删源码文件后运行。

## 目录结构

| 路径 | 内容 |
| --- | --- |
| [native/runtime](native/runtime) | 内置的 NXNative 运行层：装载器与 Horizon 服务、NVN 到 Metal 的图形层、iOS 工程模板、着色器工具和第三方库。来源提交、原始摘要和本地改动记录在 [ORIGIN.json](native/runtime/ORIGIN.json) |
| [native](native) 其余目录 | 编进宿主的适配器 `apple`（启动校验，以及设备端 MOD 的入口、管理界面和设备层）和 `eden`（固定会话）。`modkit` 是检查、转制和合并歌曲包、衣装包、资源包的 Swift 内核，Mac 与设备共用 |
| [features](features) | 内置功能插件：扩展成绩、四位源曲号、衣装映射、原生高刷、长歌词、难度开放、达成率显示、简中、触控、键盘、扩展精灵表和导入衣装的名称 |
| [pjdios](pjdios) | 主机端 Python 工具：输入校验、镜像与 ARM64 改写、经 Swift 内核导入与合并歌曲、媒体、成绩与歌词绑定、iOS 工程生成与回读。[common.py](pjdios/common.py) 统一解析路径与版本 |
| [tools](tools) | 一键构建 [build_edan.py](tools/build_edan.py)、文档检查、Python 依赖清单和离线核对页 |
| [profiles/0100F3100DA46000](profiles/0100F3100DA46000) | 两版共用的功能清单、键位表、Eden 144 配方和已复核的逐曲表。游戏配置、改写点地址和输入摘要每版一份，在旁边的 `v589824/`、`v524288/` |
| [tests](tests) | Python 回归和 C 夹具，公开测试只用自制数据 |
| [docs/cards](docs/cards) | 十张领域入口卡 |
| `MODS/`、`PROJECT/`、`private/` | 本机的歌曲包、专题、私有输入、证据和产物，不入库 |

## 文档

- [Harness.md](Harness.md)：工程入口，包括上手命令、日常检查和按任务选择领域的路由表。
- [AGENTS.md](AGENTS.md)：协作规则与编码规范。
- 领域入口卡：[host](docs/cards/host.md) · [graphics](docs/cards/graphics.md) · [catalog](docs/cards/catalog.md) · [charts](docs/cards/charts.md) · [media](docs/cards/media.md) · [audio](docs/cards/audio.md) · [lyrics](docs/cards/lyrics.md) · [modules](docs/cards/modules.md) · [scores](docs/cards/scores.md) · [workspace](docs/cards/workspace.md)。每张卡写明该领域的现状、已定结论、未决项和代码归属。

入口卡里指向 `PROJECT/` 和 `private/` 的链接只在本机可用，在公开仓库中打不开。

## 致谢与许可

| 来源 | 用途 | 许可 |
| --- | --- | --- |
| [NXNative](https://github.com/seedds/nxnative)（提交 `703b16ba`） | 运行层，位于 `native/runtime`，含本地改动 | MIT，见 [LICENSE](native/runtime/LICENSE) |
| dav1d、libvpx、Opus、stb_vorbis、Ryujinx 着色器库、Vulkan-Headers、SPIRV-Cross，以及 deko3d、MacNativeGames 等改编片段 | 随运行层提供的第三方代码 | 各自原许可，见 [third_party/README.md](native/runtime/dm/third_party/README.md) |
| TOMLDecoder、libarchive、liblzma、stb_vorbis | 编进 Swift 内核的第三方代码 | 各自原许可，见 [THIRD-PARTY.md](native/modkit/THIRD-PARTY.md) |
| [Open-PD-Script-Editor](https://github.com/nastys/Open-PD-Script-Editor) | DSC 指令参数个数表，用于 `pjdios/songs/dsc.py` 和 Swift 内核 | MIT，见 [LICENSE-DSC.txt](pjdios/songs/LICENSE-DSC.txt) |
| [DivaModLoader](https://github.com/blueskythlikesclouds/DivaModLoader) v0.0.16 | 只参考歌曲包、衣装包和资源包的格式约定，未包含其代码 | MIT |
| [ExPatch](https://github.com/nastys/ExPatch) v2.2 | 只参考难度开放的行为定义，未包含其代码或 DLL | MIT |
| Eden Project 及各歌曲 MOD | 可选预设和自选歌曲的素材，需自行准备。仓库只保存包 ID、运行号、文件路径和摘要 | 归原作者 |

