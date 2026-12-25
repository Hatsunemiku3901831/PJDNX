# PJDIOS · 工程入口

[协作规则](AGENTS.md) · [交接](HANDOFF.md)（仅本机，不入库）。入口卡中指向 PROJECT、private 和交接备份的链接只在本机工作区可用。

把《Project DIVA MEGA39's》日版 `0100F3100DA46000` 和它的 DLC 移植到 iOS 的离线自用工程，支持 1.0.9 加 27 份 DLC 和 1.0.8 加 20 份 DLC。默认从 JP 本体、DLC 和自选曲包构建，固定 Eden 144 组合是可选预设。本页只放上手命令和索引，细节从领域入口卡进入。

选版本用环境变量 `PJD_PACKAGE`。不设就是 `v589824`（1.0.9），产物都在 `private/v589824/` 下。做 1.0.8 时每条命令前面写 `PJD_PACKAGE=v524288`，产物还在原来的位置。自己设 `PJD_BUNDLE_PREFIX` 的，两版要设得不同，不然后装的会盖掉先装的。入口卡和专题里没注明版本的数字、地址、产物路径和验收结果都是 1.0.8 的，功能和规则两版相同。

## 首次构建

只需检出本仓库，[运行层](native/runtime)和两份着色器译器已在仓内。在 Apple Silicon 的 macOS 上准备 Xcode（含 Swift）、iPhoneOS SDK、Metal Toolchain、XcodeGen 和 Python 3.12，从项目根建立虚拟环境。FFmpeg 只在全部回归和内容对照工具里用，构建不需要。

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

普通 DML 目录、压缩包（ZIP、7z、RAR）或 a1-song-pack/1 放入 `MODS/`，留空即可使用原曲库与内置功能。先设置自己的 `PJD_BUNDLE_PREFIX` 和 `PJD_TEAM`，再执行下列命令。

```sh
.venv/bin/python -B tools/build_edan.py --check-inputs
.venv/bin/python -B tools/build_edan.py --rebuild --prepare-only
.venv/bin/python -B tools/build_edan.py
```

第一条检查仓内运行层、输入路径和工具，不编译。第二条从明文重建镜像、ARM64 对象和 Metal 库，再生成 Xcode 工程。第三条是[一键入口](tools/build_edan.py)，合并曲包、编译、开发签名，签好的应用放进各自工作区的 `release/DmIOS.app`，不安装到设备。签名使用自己的开发团队和描述文件，团队用 `--team` 或 `PJD_TEAM` 传入。只生成内容用 `--content-only`，固定 Eden 144 组合用 `--preset eden144`。其余参数、输入格式和产物位置从 [catalog](docs/cards/catalog.md) 进入。

默认 JP 和 Eden 预设都使用[仓内插件](features)，包括扩展成绩、四位源曲号、衣装映射、原生高刷、动作步长、长歌词、EX、达成率显示、简中、触控和键盘。扩展精灵表按曲库容量开启。JP 引用三套已适配衣装时另需本机 `private/MOD/ready/assets/module-trio-physics/`。

## 日常检查

```sh
.venv/bin/python -B tools/check_index.py
.venv/bin/python -B -m unittest discover -s tests
.venv/bin/python -B -m unittest tests.test_features
```

第一条检查文档骨架，改文档或增删源码文件后运行。第二条是全部回归，使用虚拟环境和 PATH 上的 FFmpeg。第三条是自选模式的轻量回归，不读私有的 JP 或 Eden 数据。

## 去哪里看

按任务选一个领域，从它的入口卡进入。入口卡写明该领域的现状、已定结论、未决项和代码归属，并在“专题导读”里列出专题。

| 任务涉及 | 入口卡 |
| --- | --- |
| 运行层与差异、游戏配置、ARM64 改写、镜像与覆盖层、Mac 预检、Apple 分步构建与签名、真机启动 | [host](docs/cards/host.md) |
| 着色器、纹理类型、渲染问题 | [graphics](docs/cards/graphics.md) |
| 选包、准入、编号、PV 库与选曲表合并、Eden 预设、构建参数与固定产物、回读、加入新包 | [catalog](docs/cards/catalog.md) |
| 谱面格式、DSC 参数、TARGET 几何、模式与时间 | [charts](docs/cards/charts.md) |
| 封面与图集、静态背景、导入歌曲的影片和 3D PV、Edit / X / F 2nd 场景 | [media](docs/cards/media.md) |
| 主音轨、另唱、试听页 | [audio](docs/cards/audio.md) |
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
| [profiles](profiles/0100F3100DA46000) | 两版共用的功能清单、键位表和已复核的逐曲表。配置、改写点地址和输入摘要每版一份，在旁边的 `v589824/`、`v524288/` |
| [tests](tests) · [tools](tools) | 回归测试和开发工具 |
| [docs/cards](docs/cards) | 十张领域入口卡，另有仅本机的 [交接备份](docs/handoffbackup) |
| `MODS/` · `private/` | 自选曲包，以及本机私有的输入、证据和产物，都不入库。`private/` 下的 `inputs`、`v589824/inputs`、`transfer`、`unpacked` 只读 |
