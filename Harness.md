# PJDIOS · 工程入口

[协作规则](AGENTS.md)。入口卡中指向 PROJECT、private 和交接备份的链接，以及写成“本机 `local/memory/…`”的出处，只在本机工作区可用。

把《Project DIVA MEGA39's》日版 `0100F3100DA46000` 和它的 DLC 移植到 iOS 和 Apple Silicon Mac 的离线自用工程，支持 1.0.9 加最多 27 份 DLC 和 1.0.8 加最多 20 份 DLC。安装包里没有游戏文件，游戏、DLC 和歌曲包都在设备上导入。DLC 可以不全，要装 MOD 的建议装齐，很多 MOD 依赖 DLC 里的素材，见 [media](docs/cards/media.md)。Mac 版只做 1.0.9。本页只放上手命令和索引，细节从领域入口卡进入。

选版本用环境变量 `PJD_PACKAGE`。不设就是 `v589824`（1.0.9），产物都在 `private/v589824/` 下。做 1.0.8 时每条命令前面写 `PJD_PACKAGE=v524288`，产物还在原来的位置。自己设 `PJD_BUNDLE_PREFIX` 的，两版要设得不同，不然后装的会盖掉先装的。入口卡和专题里没注明版本的地址、产物路径和历史记录是 1.0.8 的，2026-12-24 以后的实测没注明的是 1.0.9，那以后 1.0.8 只编译和核对镜像。功能和规则两版相同。

## 首次构建

只需检出本仓库，[运行层](native/runtime)和两份着色器译器已在仓内。在 Apple Silicon 的 macOS 上准备 Xcode（含 Swift）、iPhoneOS SDK、Metal Toolchain、XcodeGen 和 Python 3.12，从项目根建立虚拟环境。

```sh
python3.12 -m venv .venv
.venv/bin/python -B -m pip install -r tools/requirements-macos.txt
```

按[输入准备说明](docs/cards/workspace.md)指定已合并更新的 RomFS、更新版 ExeFS、全部 DLC RomFS（1.0.9 是 27 个，1.0.8 是 20 个）。这些明文仅用于构建时核对、离线改写和着色器编译。导入器只读源目录，重建定位文件和索引。以下示例中的路径需换成自己的目录。

```sh
.venv/bin/python -B tools/import_inputs.py \
  --romfs "/path/JP/RomFS" --exefs "/path/JP/ExeFS" \
  --dlc "/path/DLC"/*/RomFS
```

首次在工作区根目录用 `--rebuild` 生成两端共用的 ARM64 改写产物和各自的 Metal 库。构建 Mac 应用需要这些产物，可以跳过 `ipa` 一行。以后用 `tools/build_app.py check` 核对工具、明文位置和已有产物。

```sh
.venv/bin/python -B tools/build_app.py compile --rebuild
.venv/bin/python -B tools/build_app.py ipa
.venv/bin/python -B tools/build_mac.py compile
.venv/bin/python -B tools/build_mac.py check
.venv/bin/python -B tools/build_mac.py zip
```

iOS 每版各编一个应用。对应工作区的 `devmods/app/derived/Build/Products/Release-iphoneos/DmIOS.app` 为未签名应用，`devmods/app/public/PJDIOS-<版本>.ipa` 为未签名安装包。开发签名另见 [workspace](docs/cards/workspace.md)。

Mac 版要求 Apple Silicon 和 macOS 26.6 或更高版本。1.0.9 的游戏和内置管理器在 `private/v589824/devmods/macapp/app/`，临时签名压缩包在同级 `public/PJDIOS-Mac-1.0.9.zip`。首次打开从“游戏内容”导入。以后按住 Option 打开应用可直达管理器。1.0.8 只编译检查。

两版共用[仓内插件](features)，包括扩展成绩、四位源曲号、运行号扩到 4095、衣装映射、原生高刷、动作步长、3D PV 帧率、长歌词、EX、达成率显示、简中、触控和键盘。启用哪些写在 [features.json](profiles/0100F3100DA46000/features.json)，写新插件看[宿主卡](docs/cards/host.md#插件开发)。

## 日常检查

```sh
.venv/bin/python -B tools/check_index.py
.venv/bin/python -B -m unittest discover -s tests
.venv/bin/python -B -m unittest tests.test_features
```

第一条检查文档骨架，改文档或增删源码文件后运行。第二条是全部回归，要先编过内核（`swift build --package-path native/modkit -c release`，编过应用的不用另编）。第三条是轻量回归，测宿主头文件和高刷改写，不读私有数据。内核自己的用例用 `swift test --package-path native/modkit`。

修改[默认键位表](profiles/0100F3100DA46000/keyboard.tsv)后，重新生成 iPad 和 Mac 共用的 [Keys.swift](native/modkit/Sources/PJDManage/Keys.swift)，再跑键盘回归。两端的改键入口和生效时间见[宿主卡](docs/cards/host.md)。

```sh
.venv/bin/python -B -m pjdios.ios_keys > native/modkit/Sources/PJDManage/Keys.swift
.venv/bin/python -B -m unittest tests.test_ios_keys
```

Mac 无窗口测试用 `.venv/bin/python -B -m pjdios.mac_run run --home <测试根目录> --seconds 120`。它运行刚编好的应用，默认从测试根目录下的 `Data/` 读数据。启动条件和日志见 [host](docs/cards/host.md#apple-构建与真机)。

## 去哪里看

按任务选一个领域，从它的入口卡进入。入口卡写明该领域的现状、已定结论、未决项和代码归属，并在“专题导读”里列出专题。

| 任务涉及 | 入口卡 |
| --- | --- |
| 运行层与差异、游戏配置、ARM64 改写、镜像与覆盖层、启动计划、数据目录、小 IPA 自查、Mac 应用与管理器、触控与键盘、帧率设置、插件开发、Apple 构建与签名、真机启动 | [host](docs/cards/host.md) |
| 着色器、纹理类型、渲染问题 | [graphics](docs/cards/graphics.md) |
| 游戏包导入、镜像、底、MOD 库、PC 的 mods 目录、Eden 规则表、曲号、千首以上的曲库、合并和坏行处理 | [catalog](docs/cards/catalog.md) |
| 谱面格式、DSC 参数、TARGET 几何、模式与时间 | [charts](docs/cards/charts.md) |
| 封面、小图与图集、导入歌曲的影片和 3D PV、公共素材包、3D PV 的动作速度和隔帧渲染、Edit / X / F 2nd 场景 | [media](docs/cards/media.md) |
| 主音轨、Eden 的另唱 | [audio](docs/cards/audio.md) |
| Eden 的歌词文件、缺键、长行、缺字补字、歌词适配器 | [lyrics](docs/cards/lyrics.md) |
| 衣装、配饰和资源包、Module 槽位、对象与纹理表 | [modules](docs/cards/modules.md) |
| 更多歌曲、成绩、扩展存档、固定会话 | [scores](docs/cards/scores.md) |
| 开发环境、环境变量、路径与版本、签名与续期、发布安装包、文档检查、深度复验、Windows 历史与交付 | [workspace](docs/cards/workspace.md) |

## 目录

| 目录 | 用途 |
| --- | --- |
| `PROJECT/` | 本机专题、history 与 A1，不入库 |
| [pjdios](pjdios) | 主机端 Python 工具。[common.py](pjdios/common.py) 统一解析路径与版本 |
| [native](native) | [runtime](native/runtime) 是仓内运行层，来源与本地修改见 [ORIGIN.json](native/runtime/ORIGIN.json)。[modkit](native/modkit) 是 Swift 内核，含两端共用的管理逻辑和命令行工具 `pjdmod`。[apple](native/apple) 是 iPad 和 Mac 的入口、界面与管理器，[eden](native/eden) 是成绩与歌词的固定会话 |
| [features](features) | 编进宿主的功能插件，每个一个目录 |
| [profiles](profiles/0100F3100DA46000) | 两版共用的功能清单、键位表、Eden 规则表、另唱登记表和内核常量。配置、镜像登记表、改写点地址和输入摘要每版一份，在旁边的 `v589824/`、`v524288/` |
| [tests](tests) · [tools](tools) | 回归测试和开发工具 |
| [docs/cards](docs/cards) | 十张领域入口卡，另有仅本机的 [交接备份](docs/handoffbackup) |
| `private/` | 本机私有的输入、证据和产物，都不入库。`private/` 下的 `inputs`、`v589824/inputs`、`transfer`、`unpacked` 只读 |
| `local/` · `MODS/` | 本机的计划、任务卡、验收报告和日志，以及测试用的歌曲包，都不入库 |
