# PJDIOS · 工程入口

[协作规则](AGENTS.md) · [交接](HANDOFF.md)（仅本机，不入库）。入口卡中指向 PROJECT、private 和交接备份的链接只在本机工作区可用。

把《Project DIVA MEGA39's》日版 `0100F3100DA46000` 和它的 DLC 移植到 iOS 的离线自用工程，支持 1.0.9 加最多 27 份 DLC 和 1.0.8 加最多 20 份 DLC。安装包里没有游戏文件，游戏、DLC 和歌曲包都在设备上导入。DLC 可以不全，要装 MOD 的建议装齐，很多 MOD 依赖 DLC 里的素材，见 [media](docs/cards/media.md)。本页只放上手命令和索引，细节从领域入口卡进入。

选版本用环境变量 `PJD_PACKAGE`。不设就是 `v589824`（1.0.9），产物都在 `private/v589824/` 下。做 1.0.8 时每条命令前面写 `PJD_PACKAGE=v524288`，产物还在原来的位置。自己设 `PJD_BUNDLE_PREFIX` 的，两版要设得不同，不然后装的会盖掉先装的。入口卡和专题里没注明版本的数字、地址、产物路径和验收结果都是 1.0.8 的，功能和规则两版相同。

## 首次构建

只需检出本仓库，[运行层](native/runtime)和两份着色器译器已在仓内。在 Apple Silicon 的 macOS 上准备 Xcode（含 Swift）、iPhoneOS SDK、Metal Toolchain、XcodeGen 和 Python 3.12，从项目根建立虚拟环境。FFmpeg 只有内容对照工具用，构建和回归都不需要。

```sh
python3.12 -m venv .venv
.venv/bin/python -B -m pip install -r tools/requirements-macos.txt
```

按[输入准备说明](docs/cards/workspace.md)指定已合并更新的 RomFS、更新版 ExeFS、全部 DLC RomFS（1.0.9 是 27 个，1.0.8 是 20 个）、解码后的图集及更新包 control 区目录。后者含 control.nacp 和 icon_Japanese.dat。导入器只读明文，重建索引并保存三份自备件。以下示例中的路径需换成自己的目录。

```sh
.venv/bin/python -B tools/import_inputs.py \
  --romfs "/path/JP/RomFS" --exefs "/path/JP/ExeFS" \
  --dlc "/path/DLC"/*/RomFS \
  --atlas "/path/spr_sel_pvtmb.bin" --control "/path/control/RomFS"
```

设置自己的 `PJD_BUNDLE_PREFIX`，开发签名还需设置 `PJD_TEAM`。首次构建缺少代码段和着色器时，直接从第二条开始。本机没有合用的描述文件时，`sign` 后面加 `--provision`，让 Xcode 去更新。

```sh
.venv/bin/python -B tools/build_app.py check
.venv/bin/python -B tools/build_app.py compile --rebuild
.venv/bin/python -B tools/build_app.py sign
```

每版只构建设备端导入应用，歌曲包在设备上导入。三条命令依次检查输入与已有产物、重建代码段和着色器并编译未签名应用、开发签名并将应用放入对应工作区的 `devmods/app/signed/`。

两版共用[仓内插件](features)，包括扩展成绩、四位源曲号、衣装映射、原生高刷、动作步长、长歌词、EX、达成率显示、简中、触控和键盘。

## 日常检查

```sh
.venv/bin/python -B tools/check_index.py
.venv/bin/python -B -m unittest discover -s tests
.venv/bin/python -B -m unittest tests.test_features
```

第一条检查文档骨架，改文档或增删源码文件后运行。第二条是全部回归，要先编过内核（`swift build --package-path native/modkit -c release`，编过应用的不用另编）。第三条是轻量回归，测宿主头文件和高刷改写，不读私有数据。内核自己的用例用 `swift test --package-path native/modkit`。

## 去哪里看

按任务选一个领域，从它的入口卡进入。入口卡写明该领域的现状、已定结论、未决项和代码归属，并在“专题导读”里列出专题。

| 任务涉及 | 入口卡 |
| --- | --- |
| 运行层与差异、游戏配置、ARM64 改写、镜像与覆盖层、Mac 预检、Apple 分步构建与签名、真机启动 | [host](docs/cards/host.md) |
| 着色器、纹理类型、渲染问题 | [graphics](docs/cards/graphics.md) |
| 游戏包导入、选包、准入、编号、PV 库与选曲表合并、Eden 歌曲包、固定产物与回读、加入新包 | [catalog](docs/cards/catalog.md) |
| 谱面格式、DSC 参数、TARGET 几何、模式与时间 | [charts](docs/cards/charts.md) |
| 封面与图集、静态背景、导入歌曲的影片和 3D PV、Edit / X / F 2nd 场景 | [media](docs/cards/media.md) |
| 主音轨、另唱 | [audio](docs/cards/audio.md) |
| 歌词来源、缺键、长行、歌词适配器 | [lyrics](docs/cards/lyrics.md) |
| 衣装、Module 槽位、对象与纹理表 | [modules](docs/cards/modules.md) |
| 更多歌曲、成绩、扩展存档、固定会话 | [scores](docs/cards/scores.md) |
| 开发环境、环境变量、路径与版本、文档检查、深度复验、Windows 历史与交付 | [workspace](docs/cards/workspace.md) |

## 目录

| 目录 | 用途 |
| --- | --- |
| `PROJECT/` | 本机专题、history 与 A1，不入库 |
| [pjdios](pjdios) | 主机端 Python 工具。[common.py](pjdios/common.py) 统一解析路径与版本 |
| [native](native) | 编进宿主的 C 与 Objective-C 适配器。[runtime](native/runtime) 是仓内运行层，来源与本地修改见 [ORIGIN.json](native/runtime/ORIGIN.json) |
| [profiles](profiles/0100F3100DA46000) | 两版共用的功能清单、键位表、认 Eden 歌和另唱的表，以及已复核的逐曲表。配置、镜像登记表、改写点地址和输入摘要每版一份，在旁边的 `v589824/`、`v524288/` |
| [tests](tests) · [tools](tools) | 回归测试和开发工具 |
| [docs/cards](docs/cards) | 十张领域入口卡，另有仅本机的 [交接备份](docs/handoffbackup) |
| `MODS/` · `private/` | 测试用的歌曲包，以及本机私有的输入、证据和产物，都不入库。`private/` 下的 `inputs`、`v589824/inputs`、`transfer`、`unpacked` 只读 |
