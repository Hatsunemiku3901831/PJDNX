# 工作区与历史流程（workspace）

**范围** macOS 开发环境、环境变量、公共路径与版本配置、签名与续期、发布安装包、工作区复验、文档检查脚本，以及 Windows 阶段的流程、交付包、旧计划和旧需求原稿。

## 输入准备

Apple Silicon 上使用 Xcode（含 Swift）、iPhoneOS SDK、Metal Toolchain（最低 32023.920）、XcodeGen 和 Python 3.12。本机验证组合为 macOS 26.7.4、Xcode 27.3 (27C47)、SDK 27.3、Metal 32023.928、XcodeGen 2.49.1 和 Python 3.12.0。[环境安装与入口](../../Harness.md)

使用自己已经解包的 JP 明文，整套 1.0.9（589824）或整套 1.0.8（524288）。不设 `PJD_PACKAGE` 按 1.0.9 导入，导入 1.0.8 时下面的命令前面写 `PJD_PACKAGE=v524288`。以下路径是示例，可分别位于不同目录。

| 参数 | 应指向的内容 |
| --- | --- |
| `--romfs` | 已合并更新的本体 RomFS 根，包含 `rom_switch/` 等，1.0.9 共 10,026 个文件，1.0.8 共 10,025 个 |
| `--exefs` | 更新后的 ExeFS，含 main、main.npdm、rtld、sdk、subsdk0、subsdk1、subsdk2 |
| `--dlc` | 独立的 DLC RomFS 根，逐个传入。1.0.9 正好 27 个，1.0.8 正好 20 个，多传少传都会停。目录名不限，勿合入本体。末尾 7017、7018 的内容相同，须提供两份，按传入顺序配对 |

```sh
.venv/bin/python -B tools/import_inputs.py \
  --romfs "/path/JP/RomFS" --exefs "/path/JP/ExeFS" \
  --dlc "/path/DLC"/*/RomFS
.venv/bin/python -B tools/build_app.py compile --rebuild
.venv/bin/python -B tools/build_app.py check
.venv/bin/python -B tools/build_app.py ipa
```

Mac 版先备好上面 `compile --rebuild` 生成的改写和着色器产物，再用 [build_mac.py](../../tools/build_mac.py)，完整命令见[首次构建](../../Harness.md#首次构建)。输出在对应工作区的 `devmods/macapp/`。1.0.9 打包，1.0.8 只做 `PJD_PACKAGE=v524288 .venv/bin/python -B tools/build_mac.py compile`。

| 子命令 | 用途 |
| --- | --- |
| `check` | 检查输入和已有应用的来源及内容 |
| `compile` | 编译宿主、内核和内置管理器，逐个临时签名并回读后放入 `app/` |
| `sign --identity <证书>` | 从 `app/` 重签一份放入 `signed/`，仅供本人安装 |
| `zip` | 只从临时签名的 `app/` 打包，解开复核名单和签名，输出 `public/PJDIOS-Mac-<版本>.zip` |

iOS 每版只构建设备端导入应用，歌曲包在设备上导入。`check` 检查输入与已有产物，`compile --rebuild` 重建代码段和着色器并编译未签名应用。`sign` 开发签名后将应用放入对应工作区的 `devmods/app/signed/`。`ipa` 独立重编并核验未签名应用，输出 `devmods/app/public/PJDIOS-<版本>.ipa`，无需先签名。

明文目录只读，拒绝符号链接和额外文件，包括 Finder 生成的隐藏文件。导入器按这一版的挂载锁（[1.0.9](../../profiles/v589824/0100F3100DA46000/content-lock.json)、[1.0.8](../../profiles/v524288/0100F3100DA46000/content-lock.json)）核对每个挂载的文件数、总大小及按相对路径小写排序的规范清单摘要，再核对各角色 build ID 和完整索引。未知挂载、缺件和冲突会停止导入。
导入产物 1.0.9 放 `private/v589824/jp109/`，1.0.8 放 `private/jp108/`，那里不放别的。导入成功会替换这一版的目录，写入记录绝对路径的 `inputs.json` 和重新生成的 `pjd-content.index.json`。明文移动后重新导入。歌曲包在设备上导入，规则见 [catalog](catalog.md)。

## 环境变量

| 变量 | 作用 |
| --- | --- |
| `PJD_PACKAGE` | 选游戏版本，`v589824`（1.0.9，默认）或 `v524288`（1.0.8），写在每条命令最前面 |
| `PJD_TEAM` | `build_app.py sign` 的开发团队，也可以用 `--team` |
| `PJD_BUNDLE_PREFIX` | 应用标识的前缀，iOS 后面自动加 `.diva`，Mac 后面加 `.mac`，iOS 也可以用 `--bundle-prefix` |
| `PJD_CLANG` | 离线改写用的编译器，不设就用 PATH 里的 clang |
| `PJD_HOME` | 只有 Mac 应用认。把它当固定目录，并转成无窗口、无声、不弹框的测试进程，`mac_run` 会自动设 |

宿主自己设的 `PJD_STAGE_HZ`、`PJD_OVERLAY`、`PJD_DEVICE_*` 不用手动给，见 [host](host.md)。

## 已定结论与规则

- iOS 签名用自己的开发团队，描述文件需包含目标设备。免费的个人团队也行，描述文件 7 天到期，一台设备最多同时装 3 个应用。现行构建不再请求 `increased-memory-limit`。设置 `PJD_TEAM` 及 `PJD_BUNDLE_PREFIX` 或用 `--team` 和 `--bundle-prefix`。默认前缀 1.0.9 是 `local.pjdios.jp109`，1.0.8 是 `local.pjdios.jp108`，后面自动加 `.diva`。本机没有合用的描述文件时，`sign` 后面加 `--provision`，让 Xcode 去更新。没到期时它沿用旧的那份，想提前续 7 天，先把 `~/Library/Developer/Xcode/UserData/Provisioning Profiles/` 里这个应用的旧描述文件挪走，再签再装，2026-12-29 和 12-30 都这样续成过。
- [common.py](../../pjdios/common.py) 解析本机挂载、版本目录和工具路径。
- 发布从 `Main` 的一个提交出，不在开发用的工作树里直接编，免得带上没发布的改动。0.3.6 的做法：`git archive` 导出源码到 `private/release/<版本>/src`，拷入核过的改写产物和着色器库，再编两个 IPA 和 Mac 应用。[build_mac.py](../../tools/build_mac.py) 只出 zip，DMG 另用 `hdiutil` 做。发之前要逐文件比对、验签、查名单和许可，再扫一遍有没有本机用户名、主机名、邮箱、团队号、路径，以及游戏文件和密钥。先建草稿，核过附件摘要再公开。脚本和日志在本机 `private/release/0.3.6/`。
- 附件名固定为 `PJDIOS-1.0.9.ipa`、`PJDIOS-1.0.8.ipa`、`PJDIOS-Mac-1.0.9.dmg`。README 的下载链接按附件名指向最新版，改名就断。
- Windows 验证和 Module 探针只保留历史专题。现行工具为明文导入、生成表、构建应用和文档检查，见下方归属及 [catalog](catalog.md)。
- [文档检查](../../tools/check_index.py) 在公开克隆中核对入口卡、仓内链接和代码归属。本机另核对 PLAN、交接、A1、全部专题与证据。本机根目录有 `local/` 时，它固定会报一行 `unexpected root entry local` 并以 1 退出，要看有没有别的行。迁移后的标准库复验、离线核对页和历史工作流见下方本机专题。A1 需求文档自 2026-12-20 起作废，入口卡里指向它的链接只作历史出处。

## 未决项

- [ ] Mac 联合回放已完成，历史逐观察段直通及改寄存器的单独 Unicorn 工具保留作对照。[联合](../../PROJECT/scores/MAC_BINDING.md)
- [ ] 原始 Steam 曲包、完整 Module 对象未随迁，无法重做全包探针和完整衣装制备。用到它们的 `test_real_inputs` 已随旧大包的构建流程删除。（M6）
- [ ] Ghidra 导出、原始 `verification.json` 和完整元数据目录未随迁。缺失的独立核验不计入验收。
- [ ] [Windows 核验记录](../../private/nx/verified.json) 保留 5 个历史 NCA 签名异常；本轮只核对现成明文与既有摘要，来源风险未关闭，归 [host](host.md)。（跨里程碑）
- [x] 开发签名、Mac 游戏隔离档测试、iPad 安装和实际启动都已验证，2026-12-29 覆盖安装“歌姬计划M”时复测了与 Mac 共用的内核。2026-12-30 加入组合键打断规则后再次原位盖装，键盘接入成功，两份存档和成绩库与装前一致。游戏内判定待核对，见[宿主卡](host.md)。[Apple](../../PROJECT/host/MAC_IOS.md)（M3）

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [inputs.py](../../pjdios/inputs.py) · [import_inputs.py](../../tools/import_inputs.py) · [content-lock.json](../../profiles/v524288/0100F3100DA46000/content-lock.json) · [content-lock.json（1.0.9）](../../profiles/v589824/0100F3100DA46000/content-lock.json) · [test_inputs.py](../../tests/test_inputs.py) |
| 代码 | [common.py](../../pjdios/common.py) |
| 工具 | [check_index.py](../../tools/check_index.py) · [requirements-macos.txt](../../tools/requirements-macos.txt) |
| 证据 | [private/inputs](../../private/inputs) · [private/unpacked](../../private/unpacked) · [private/transfer](../../private/transfer) · [private/migration](../../private/migration) · [private/history](../../private/history) · [private/lint](../../private/lint) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 核对本机环境、恢复范围和迁移证据，重建 `.venv`，或做深度复验 | [MACOS.md](../../PROJECT/workspace/MACOS.md) |
| 查 Windows 阶段需求原稿：当时的验收基线数字、清单 SHA-256、阻塞清单或平台暂停说明 | [history/IOS_A1_INTEGRATION-WINDOWS.md](../../PROJECT/workspace/history/IOS_A1_INTEGRATION-WINDOWS.md) |
| 查 P0–P12 各阶段的原始验收记录和当时的未关闭事项 | [history/PLAN-WINDOWS.md](../../PROJECT/workspace/history/PLAN-WINDOWS.md) |
| 查 macOS 与 iOS 阶段旧计划（里程碑 M1–M7）的验收记录和当时没关的事 | [history/PLAN-MAC-IOS.md](../../PROJECT/workspace/history/PLAN-MAC-IOS.md) |
| 复查五份 ZIP 的文件分工、`SHA256SUMS` 与 `verify.py` 的用法和交付边界 | [history/TRANSFER.md](../../PROJECT/workspace/history/TRANSFER.md) |
| 复查 Windows/WSL 分阶段命令、重建前后对照、复制前流程和当时的本机依赖 | [history/WINDOWS.md](../../PROJECT/workspace/history/WINDOWS.md) |
