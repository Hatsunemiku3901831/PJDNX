# PJDIOS

把 Nintendo Switch 日版《初音ミク Project DIVA MEGA39's》（`0100F3100DA46000`，v1.0.8 / 524288）和 20 份 DLC 移植到 iOS 的离线自用工程。运行层基于仓内的 [NXNative](https://github.com/seedds/nxnative)：在 Mac 上离线改写游戏的 ARM64 代码，由宿主实现 Horizon 系统服务，并把 NVN 图形转到 Metal。歌曲和功能性 MOD 在 Mac 上合并，编进一个开发签名的 IPA，选曲、判定和结算都由原游戏完成。

> PJDIOS is a personal, offline iOS port of the Japanese Nintendo Switch release of *Hatsune Miku: Project DIVA MEGA39's* (v1.0.8 with 20 DLC), built on the NXNative runtime. This repository holds build tools, host adapters and configuration only. No game data, keys or songs are included, and you must supply your own. Documentation is in Chinese.

## 使用前须知

- 仓库不包含游戏程序、游戏资源、DLC、密钥和歌曲包，也不包含由它们生成的镜像、目标文件、着色器库或安装包。仓库不提供获取或解密游戏内容的方法。所有输入都需要使用者从自己合法持有的副本准备，只在本机处理。
- 生成的 IPA 内含游戏内容和歌曲 MOD，只供本人设备离线使用，请勿上传或分发。签名使用自己的 Apple 开发团队。
- 歌曲 MOD 的著作权归各自作者。本项目与 SEGA、Crypton Future Media、Nintendo、Apple 以及 NXNative、Eden Project 的作者均无关联，相关名称和商标归各自权利人所有。

## 功能

- **原版玩法** 由原游戏选曲、判定、演奏和结算。保留本体、DLC、原选曲顺序和 Mix Mode，使用标准判定，不加自动演奏、练习判定或 DIVA Fine Window。
- **自选歌曲** 把普通 DivaModLoader（DML）歌曲包放进 `MODS/`，在 Mac 上转制、分配运行号，再合并 PV 库、选曲表和精灵图集。曲号容量不足会在转制前停止，重复身份或资源冲突会中止整批处理。
- **更多歌曲与扩展成绩** 原生 300 个成绩槽保持原样。新增歌曲的成绩写入独立的 SQLite 扩展库，按稳定的歌曲身份、谱面修订、规则指纹和模式分开记录。
- **四位曲号与扩展衣装** [功能适配器](features)随两种整合预设启用。支持最高 9999 的源曲号，分配 JP 可用运行号。自选歌曲引用 GUMI、IA、Mikudayo 时需要额外的本机已核验衣装包，新用户流程不生成该素材。
- **高刷新率** 108.5 使用原生画面，最高 120 FPS，关闭插帧。动画按实际耗时推进，固定任务累计 60 Hz 逻辑步。
- **长歌词** C 适配器接管超过原生 75 字节缓冲的歌词行，不截断文本。
- **难度开放** 参照 ExPatch 2.2 的非永久配置，开放已有的 Extreme 与 Extra Extreme 谱面。不写通关记录，不伪造成绩。
- **简体中文** 游戏语言、系统语言参数、NXNative 游戏内菜单和宿主提示均为简体中文，并按本次曲目补全图集和字形。
- **触控与外设** 可编辑的 PS 式对称触控布局与双摇杆，可调整位置、大小和透明度。外接手柄经 GameController 接入。iPad 外接键盘即插即用，键位在构建时从 [keyboard.tsv](profiles/0100F3100DA46000/keyboard.tsv) 编入宿主。
- **静态背景** 新增歌曲使用本曲封面生成的无声静态影片，音乐走独立音轨。原版 USM 影片尚不支持。
- **可选 Eden 144 预设** `--preset eden144` 从本地准备的标准素材重建 144 首的固定组合，含三套衣装和 Core 另唱，再追加自选歌曲。

四项功能无需安装 Windows DLL。用到扩展衣装的自选曲需另备 `private/MOD/ready/assets/module-trio-physics/`。108.4 的无限帧配置已停用。

内容在 Mac 上一次确定。设备只读取签名包内的 `MOD/`，不扫描或热加载外部文件，换歌需要重新构建、签名和安装。文档中把这类整合版称为 EDAN。

## 项目状态

开发中，尚未完成 iPad 上的游戏内验收。各级验收分开记录，前一级通过不能代替后一级。

| 级别 | 现状 |
| --- | --- |
| Apple 构建 | 原版、双曲对照和整合版都完成过 iOS 编译、链接、开发签名和包内回读 |
| Mac 运行 | 三种组合都在 Mac 上从原菜单运行过，核对了新增歌曲、简中、另唱、衣装、长歌词，以及超过 300 条成绩的写入与复读 |
| iPad 真机 | 原版已安装到 iPad Pro 11 英寸（第四代）。离线启动、游戏内效果、输入延迟和单 IPA 的安装限制待核对 |
| 单仓库 | 仓内运行层和挂载锁支持从用户明文与三份自备件重建。两种自选规模的签名及真机验证仍待完成 |

功能性 MOD 与曲库分离后，单曲的内容生成已通过，完整的 Eden 144 重建和新一轮 Xcode 编译尚未重跑。正式 PV、Edit 与 F 2nd 场景、其余衣装和部分待处理歌曲仍未支持。逐项现状见各[领域入口卡](#文档)。

## 环境要求

- Apple Silicon Mac，安装 Xcode（含 iPhoneOS SDK 和 Metal Toolchain）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)、FFmpeg / FFprobe 和 Python 3.12。已验证的组合为 macOS 26.7.4、Xcode 27.3、iPhoneOS SDK 27.3、Metal 32023.928、XcodeGen 2.49.1 和 Python 3.12.0。
- 已验证的付费开发团队及包含目标设备和大内存授权的描述文件。Metal 最低 32023.920。
- 足够的磁盘空间。本体与 DLC 明文约 21 GB，IPA 与游戏内容同一量级，可超过 20 GB，构建时还要同时容纳新旧安装包和中间文件。
- 着色器译器 `dmsh_xlate` 和 `spirv-cross` 已作为 macOS 可执行文件随运行层提供，无需另装。

## 首次构建

完整步骤以 [Harness.md 的首次构建](Harness.md#首次构建) 为准，这里是概要。先在项目根建立虚拟环境：

```sh
python3.12 -m venv .venv
.venv/bin/python -B -m pip install -r tools/requirements-macos.txt
```

按[输入准备说明](docs/cards/workspace.md)指定已合并更新的 RomFS、更新版 ExeFS、20 个 DLC RomFS、解码后的图集及更新包 control 区目录。后者含 control.nacp 和 icon_Japanese.dat。导入器只读明文，重建索引并保存三份自备件。以下示例中的路径需换成自己的目录。

```sh
.venv/bin/python -B tools/import_inputs.py \
  --romfs "/path/JP/RomFS" --exefs "/path/JP/ExeFS" \
  --dlc "/path/DLC"/*/RomFS \
  --atlas "/path/spr_sel_pvtmb.bin" --control "/path/control/RomFS"
```

普通 DML 目录、ZIP 或 a1-song-pack/1 放入 `MODS/`，留空即可使用原曲库与内置功能。先设置自己的 `PJD_BUNDLE_PREFIX` 和 `PJD_TEAM`，再执行下列命令。

```sh
.venv/bin/python -B tools/build_edan.py --check-inputs
.venv/bin/python -B tools/build_edan.py --rebuild --prepare-only
.venv/bin/python -B tools/build_edan.py
```

第一条只检查，不编译。第二条重建镜像、ARM64 对象和双平台 Metal 库，并生成 Xcode 工程。第三条合并歌曲、编译、开发签名并打包，IPA 写到 `private/mac/ios/jp-mods/release/PJDIOS-EDAN-MODS.ipa`。只有签名、全包 CRC 和关键文件回读都通过，才会替换上一份 IPA。脚本不安装应用，也不删除旧构建或歌曲包。

## 构建选项

| 参数 | 作用 |
| --- | --- |
| `--preset jp` | 默认。空 MODS 保留原版曲库及内置功能，有包时整批校验，失败则保留上次成功产物 |
| `--preset eden144` | 先从 `private/MOD/ready/` 的标准素材重建 Eden 144 组合，再追加自选歌曲，`MODS/` 可以为空 |
| `--check-inputs` | 只检查运行层、输入路径和工具 |
| `--plan` | 只列出本次歌曲、运行号和剩余容量，不转制、不编译 |
| `--content-only` | 只生成并校验 MOD 内容，不需要 ARM64 对象、Metal 库或签名 |
| `--rebuild` | 从明文重建镜像、ARM64 对象和双平台 Metal 库 |
| `--prepare-only` | 生成合并产物和 Xcode 工程，停在编译签名之前 |
| `--mods <目录>` | 改用另一个歌曲包目录 |
| `--bundle-prefix` | 应用标识前缀，或设置 `PJD_BUNDLE_PREFIX`，默认 `local.pjdios.jp108` |
| `--team <ID>` | 指定开发团队，也可设置环境变量 `PJD_TEAM` |
| `--provision` | 允许 Xcode 更新开发描述文件，默认只用本机已有材料 |

两种预设使用不同的应用标识和工作区（`jp-mods`、`edan-mods`），数据容器和存档互不影响。参数以 `--help` 为准，输入格式、Eden 预设所需素材和产物位置从 [catalog](docs/cards/catalog.md) 入口卡进入。

## 歌曲包

`MODS/` 下每个子目录或 ZIP 是一个包，可以同时放多个，同一个包只放一份。典型的 DML 目录如下，歌号和文件名取自包自身的声明。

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
- DLL 插件、整套覆盖包、依赖新场景或新衣装的 MOD 不能当作普通歌曲包导入。7z、RAR 请先解压。
- 成绩身份由包配置中的 id（缺失时用名称和作者，再缺时用目录名）加原 PV 号组成，修改这些信息会产生新的成绩身份。已发布过的歌曲优先沿用上次的运行号。
- 导入失败时，日志会指出包名、PV、具体引用或冲突，上次成功的产物保持不变。

## 检查与测试

```sh
.venv/bin/python -B -m unittest tests.test_features
.venv/bin/python -B -m unittest discover -s tests
.venv/bin/python -B tools/check_index.py
```

第一条是自选模式的轻量回归，不读取任何私有数据。第二条是全部回归，需要 PATH 上的 FFmpeg，少数用例依赖本机的私有输入。第三条检查文档骨架、本地链接、代码归属和文档行数，修改文档或增删源码文件后运行。

## 目录结构

| 路径 | 内容 |
| --- | --- |
| [native/runtime](native/runtime) | 内置的 NXNative 运行层：装载器与 Horizon 服务、NVN 到 Metal 的图形层、iOS 工程模板、着色器工具和第三方库。来源提交、原始摘要和 16 处本地改动记录在 [ORIGIN.json](native/runtime/ORIGIN.json) |
| [native](native) 其余目录 | iOS 启动校验和固定会话核心 |
| [features](features) | 曲号、成绩、衣装映射、高刷、长歌词、EX、达成率、扩展精灵、简中、触控和键盘。见[插件开发](docs/cards/host.md#插件开发) |
| [pjdios](pjdios) | 主机端 Python 工具：输入校验、镜像与 ARM64 改写、歌曲导入与合并、媒体、成绩与歌词绑定、iOS 工程生成与回读。[common.py](pjdios/common.py) 统一解析路径与版本 |
| [tools](tools) | 一键构建 [build_edan.py](tools/build_edan.py)、文档检查、Python 依赖清单和离线核对页 |
| [profiles/0100F3100DA46000](profiles/0100F3100DA46000) | 日版游戏配置、功能清单、键位表、Eden 144 配方和已复核的逐曲表 |
| [tests](tests) | Python 回归和 C 夹具，公开测试只用自制数据 |
| [docs/cards](docs/cards) | 十个领域的入口卡。专题、A1 和交接备份仅本机保留 |
| `MODS/`、`private/` | 本机的歌曲包、私有输入、证据和产物，不入库 |

## 文档

- [Harness.md](Harness.md)：工程入口，包括上手命令、日常检查和按任务选择领域的路由表。
- [AGENTS.md](AGENTS.md)：协作规则与编码规范。
- 领域入口卡：[host](docs/cards/host.md) · [graphics](docs/cards/graphics.md) · [catalog](docs/cards/catalog.md) · [charts](docs/cards/charts.md) · [media](docs/cards/media.md) · [audio](docs/cards/audio.md) · [lyrics](docs/cards/lyrics.md) · [modules](docs/cards/modules.md) · [scores](docs/cards/scores.md) · [workspace](docs/cards/workspace.md)。每张卡写明该领域的现状、已定结论、未决项和代码归属。

入口卡里指向 `PROJECT/` 和 `private/` 的链接是本机证据，在公开仓库中打不开。

## 致谢与许可

| 来源 | 用途 | 许可 |
| --- | --- | --- |
| [NXNative](https://github.com/seedds/nxnative)（提交 `703b16ba`） | 运行层，位于 `native/runtime`，含 16 处本地改动 | MIT，见 [LICENSE](native/runtime/LICENSE) |
| dav1d、libvpx、Opus、stb_vorbis、Ryujinx 着色器库、Vulkan-Headers、SPIRV-Cross，以及 deko3d、MacNativeGames 等改编片段 | 随运行层提供的第三方代码 | 各自原许可，见 [third_party/README.md](native/runtime/dm/third_party/README.md) |
| [Open-PD-Script-Editor](https://github.com/nastys/Open-PD-Script-Editor) | DSC 指令参数个数表，用于 `pjdios/songs/dsc.py` | MIT，见 [LICENSE-DSC.txt](pjdios/songs/LICENSE-DSC.txt) |
| [DivaModLoader](https://github.com/blueskythlikesclouds/DivaModLoader) v0.0.16 | 只参考歌曲包格式约定，未包含其代码 | MIT |
| [ExPatch](https://github.com/nastys/ExPatch) v2.2 | 只参考难度开放的行为定义，未包含其代码或 DLL | MIT |
| Eden Project 及各歌曲 MOD | 可选预设和自选歌曲的素材，需自行准备。仓库只保存包 ID、运行号、文件路径和摘要 | 归原作者 |

PJDIOS 自有代码采用 [MIT 许可](LICENSE)。运行层和第三方组件保留各自许可。游戏数据、用户输入与歌曲包不在授权范围内。
