# 衣装（Module）（modules）

**范围** Eden Module 衣装在 JP 1.0.8 上的依赖、118 套清点与低号分配、对象与纹理表、三套衣装合并，以及皮肤与动作数据。

## 现状

- **自选组合** [ModuleIDPatch 1.0 适配](../../PROJECT/host/MAC_IOS.md#edan-1084)按角色和 COS 绑定下列三套资源，支持固定与推荐两类字段。JP 自选按需装入四张预览，Eden 预设复用已有资源。

- **离线改写** 三套衣装已并入 modules 与 ensemble 组合：GUMI 用于 PV1357、1365、1378，IA 及其发型用于 PV1319，ミクダヨー（Mikudayo）用于 PV1027。六首电影曲 PV1283、1221、1274、1225（LUK）和 PV1290、1306（NER）只把 `pv_costume` 换成低号。资产包 [module-trio-physics](../../private/MOD/ready/assets/module-trio-physics) 共 42 文件，见[合并证据](../../private/module-test/evidence.json)。Mac 上 modules 回读与旧报告一致。[MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md) · [MACOS](../../PROJECT/workspace/MACOS.md)
- **离线改写** 12 份对象档原样使用，新增对象组 3817–3828、67 条网格登记、184 个新纹理编号，另有 23 个共用 JP 纹理。原表 3,197 个对象组、41,202 条网格、48,121 条纹理记录保留。[MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md)
- **离线改写** 12 个 item UID 中 7 个有同名 skin 与 OPD，共 14 项。9,507 条参数所在的 7 份 TXT 保留原字节，7 个 OPD 只改归档封装，2,912 个成员与源件 SHA-256 相同。目录回读确认 `rom_switch/rom/osage_play_data` 是覆盖层新增目录。[GARMENT_PHYSICS](../../PROJECT/modules/history/GARMENT_PHYSICS.md)
- **真实输入检查** 最初三首的跨包依赖与 JP 原生衣装读法已静态核对。全 118 套 Eden 模块已清点，低号方案先在六张名称表上做过内存改写和回读。只接入三套，其余未移植。[MODULE](../../PROJECT/modules/history/MODULE.md) · [MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md)
- **Mac 运行** 实跑五首指定衣装及五首推荐曲，核对了三套模型和两种推荐标记。极限限定 PV875 仍为静态证据。应用已签名，尚无 iPad 画面。Steam 原件、缺依赖的三首及其他衣装另列。[实跑](../../PROJECT/modules/MAC_MODELS.md) · [Mac 工作区](../../PROJECT/workspace/MACOS.md)

- **设备端导入** “歌姬计划”能在设备上导入社区的衣装包和资源包，衣装和资源各成一层，衣装登记在 `end_` 开头的表里，这个前缀游戏会找，官方没用过，原版的表不动，标价一律写 0，导入以后直接能穿，DLC 不全也一样（仅 Mac）。两版的上限都是衣装 393 套、发型和配饰 690 件。底由内核从装着的镜像现做，里面没有 Eden，2026-12-27 在 iPad 上做过，28 份镜像用了 31.6 秒。三个样本包共 7 套衣装、7 个发型，加两个资源包，Mac 和 iPad 上都核对过（2026-12-23，“歌姬计划”，那时的前缀是 `dlc19_`）。2026-12-24 在 iPad 上核对“歌姬计划M”，已读取 `end_spr_db.bin`，七套衣装的名称、缩略图和解锁状态正常，Retry Now Miku 实演时衣装和头发正常。规格和任务卡见专题导读。2026-12-25 在 Mac 和 iPad 的 1.0.9 上核对了导入衣装与 3D PV 同挂。真机上《私の恋はヘルファイア》和《ワールズエンド・ダンスホール -DTEX Live-》里的人物穿着导入的衣装，《パズル -DTEX Live-》打到结算，吉他和话筒架显示正常。列清单和应用时，歌里指定的衣装先找已装好模型的官方衣装，再找本包，最后按包身份的字节序找其他已启用的包。找不到时先穿该角色的 1 号衣装，补装衣装包或 DLC 后自动换回。这两句仅 Mac。

## 已定结论与规则

**三套映射**（静态候选，已用于离线组合。角色、服装和定制分属不同编号空间）

| 衣装 | 原 ID → 目标 ID | 名称索引 | 歌曲 |
| --- | --- | --- | --- |
| GUMI | 模块 `2149 → 769`，LUKA 文本 COS `10451 → 451`，`lukitm` 内部 `10450 → 450` | `220 + 769 = 989` | PV1357、1365、1378；电影曲 1283、1221、1274、1225 |
| IA | 模块 `2004 → 770`，NERU 文本 COS `10461 → 461`，`neritm` 内部 `10460 → 460` | `220 + 770 = 990` | PV1319；电影曲 1290、1306 |
| IA 头发 | 定制 `1286 → 743`，`bind_module=2004 → 770`，继续引用 NERU `item.no=18500` | `881 + 743 = 1624` | 随 IA |
| ミクダヨー | MIK 模块 `342 → 771`，文本 COS `9886 → 471`，内部 `470` | `991` | PV1027 |

映射出处：[MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md) · [MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md)

- JP 菜单表追加 620、621、622 三行，定制表追加 583 一行。LUK、NER、MIK 角色表各新增 4、5、3 件物品和一套 COS，物品号为 GUMI `19000, 19001, 19301, 19500`，IA `18001, 18301, 18500, 18750, 18801`，MIK `13686, 9886, 13952`。[MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md) · [MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md)
- 必须改低号（静态观察）：标准 PV 模块表路径只接受 module ID ≤1023，否则写 0；名称 getter 限制索引 `<0x822`，可用上界为模块 1861、定制 1200；普通预设文本 COS 为 1..499、内部 0..498，超过时取角色默认 COS。2149、2004 和定制 1286 都越界。[MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md) · [MODULE](../../PROJECT/modules/history/MODULE.md)
- 第三套改号时保留原 342 号对应的 PS4 日文名称槽（GHOST）及其所有引用，KAI、LEN 保持原演员值。[MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md)
- 衣装按（角色, COS）配对，`chritm_prop` 的 `.id` 是零基整数，比 PV 表与菜单表的文本写法差一。只改原文同角色字段：同数字的 SAKINE 不受映射影响，RIN 的 10451 不能当 LUK 的 GUMI。[MODULE](../../PROJECT/modules/history/MODULE.md) · [MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md) · [MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md)
- 名称表只改 989、990、991、1624 四个原为 `BLANK` 的槽，写新字符串和新指针，只动所选 4 字节 offset 项，绝不覆盖共享的 `BLANK`。661/662 会占用眼镜名称槽 881/882，已排除；751/752 的名称也为空，可作备用。[MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md) · [MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md)
- 预览按 769、770、771、743 更新 set、内外文件名和注册，三张 MD_IMG 与一张 ITM_IMG 的载荷保持原字节；IA 头发源预览的 set/sprite/texture ID 11003267、11003268、11003269 只作源编号，目标侧须独立避让 JP 的 sprite/texture ID。装入歌曲增量后要重排这四个 set 和八个 sprite/texture 序号，单独试验的序号只适用当时的父组合，整合时按新表重算。[MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md) · [MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md)
- 电影曲只替换指定演员的 `pv_costume`，不新增强制 `costume`，不含衣装的父组合里不改该值。JP 中未找到 `movie_pv_type`，没有证据表明高号角色会被安全跳过，不能假设电影 PV 绕开标准服装和演员初始化（静态观察）。[MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md) · [MODULE](../../PROJECT/modules/history/MODULE.md)
- 验收要观察实际选中的 GUMI / IA，并验证原标准或改选衣装。不能以默认角色替代验收，用原装角色替换 Eden 服装会改动源语义。[MODULE](../../PROJECT/modules/history/MODULE.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- PV1277、1598 的 RIN 10451 缺 UNA 的五个对象组与同角色菜单登记，PV1308 的 LUK 10454 无同号衣装。三首保留原声明，只验证封面曲播放输入，报告标注衣装未复原。[MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md)
- 新档在 `rom_switch/rom/objset`，只证明已登记、实物完整、可经 NXNative 显式路径读到。JP 人物物件分散在 `rom_ps4` 和 `rom_switch`，路径解析须单独验证，PS4 patch 表不当 Switch 基线。[MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md) · [MODULE_OBJECTS](../../PROJECT/modules/history/MODULE_OBJECTS.md)
- 复用物品要按角色核对，不向目录盲目补另一角色的同号资源，OИE（模块 2144）的问题不能借 IA 的模型处理。所见物品查找没有 9999 一类上界，暂保留 NER 的 18500（静态观察）。[MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md)
- 118 套清点（静态观察）：模块 ID 唯一，范围 173–2155，按（角色, COS）也唯一，与 JP 原模块 ID 和角色内 COS 无同槽碰撞。共 502 个角色内物品键、502 个对象组键、708 个被引用的对象/缩略图档（对象档 487、预览档 221），12 个物品、19 个对象组、15 个档被至少两条模块共享，25 条模块有需单独审查的证据项。[MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md)
- 物理档的 skin 保留原字节，OPD 只改归档封装，遇加密、未知标志、损坏或越界立即拒绝，不处理密钥。覆盖层新增目录不能只靠镜像目录的重名去重索引检查。[GARMENT_PHYSICS](../../PROJECT/modules/history/GARMENT_PHYSICS.md)
- 阶段数字不要混用：最初 GUMI、IA 两套是 9 个对象档、55 条网格、162 个新纹理、对象组 3817–3825、五对 skin/OPD；加入第三套后是 12 档、67 条、184 个、3817–3828、7 对。[MODULE_OBJECTS](../../PROJECT/modules/history/MODULE_OBJECTS.md) · [MODULE_PILOT](../../PROJECT/modules/history/MODULE_PILOT.md) · [GARMENT_PHYSICS](../../PROJECT/modules/history/GARMENT_PHYSICS.md)
- 不执行 PC DLL 或包内程序，PC `mod_*` 名称不能直接当 JP 输入路径，ModuleIDPatch 的适用范围不能用来判断 JP。地址以 main 基址 `0x7100000000` 为参照，`pseudocode.c` 行号来自未随迁的 Ghidra 导出。[MODULE](../../PROJECT/modules/history/MODULE.md)
- MikuMikuLibrary 固定提交（MIT）只参考表和档案结构，代码独立实现；MikuMikuSwitchPlugin（GPL-2.0）只对照历史范围，不套用其地址、补丁或构件。Mac 上 Steam 原包未随迁时不要用 `ready` 代替。[MODULE_SLOTS](../../PROJECT/modules/history/MODULE_SLOTS.md) · [MODULE](../../PROJECT/modules/history/MODULE.md) · [MACOS](../../PROJECT/workspace/MACOS.md)

- 设备端导入的衣装全部重新编号（运行验证，仅 Mac）：衣装号取 1–1023、配饰号取 0–1535、COS 取 1–499 里的空位，都记进账本，删掉再导入时，号码没被回收就能拿回原号。没有空号时才回收已删包的号码。物品号从 20000、模型组号从 4000、贴图号从 90000 起。名称由宿主按号提供，不占名称表的空位。
- 日版读外来资源的几条（运行验证，仅 Mac）：`auth_3d` 归档要写成不压缩的 `FArc`，压缩了读不出来，也不报错；替换的模型不登记贴图号也画得出来；缩略图带着整串小级时，在列表里连翻内存会一直涨，只留最大两级；覆盖层里的文件名区分大小写，要用日版的写法。

## 未决项

- [ ] 在 iPad 上看 `stage_param`、`pv_param`、`add_param` 替换以后的画面，手上没有样本。
- [ ] iPad 核对三套装束的实际渲染、物理、发型、复读、推荐跳转，PV875 等待极限难度可用。[Mac 证据](../../PROJECT/modules/MAC_MODELS.md)（M5）
- [ ] 498 门槛和 `+0x512700` 末参数低位标志在实际运行中的取值，其他经数字计算间接使用同槽的原生用法，物品查找的调用者与最终装备行为。（M5）
- [ ] JP 宿主对 PC 模型、贴图、骨骼和材质的兼容；重封装的 `FArC` 能否被读取，OPD 内部结构及其与骨骼、动作的兼容；未声明 `use_osage_play_data` 时是否加载物理记录。（M5）
- [ ] 菜单可见与解锁（商店日期和价格未改，不承诺自动解锁），以及同一衣装在其他曲目中的行为。（M5）
- [ ] PV1378 Extreme 偏移 `0xb2f4` 的 3556 ms 飞行时间超过原谱观测上界 3478 ms，判定和显示待运行核实，属谱面范围，见 [charts](charts.md)。（M5）
- [ ] PV1277、1598（RIN 10451，缺 UNA 对象组与菜单登记）和 PV1308（LUK 10454）的指定衣装未复原。（M6）
- [ ] Eden 的其余衣装未移植，25 条模块有需单独审查的证据项。已知问题有 MIKU/COS_9944（模块 2002）两条 `cos.id=9943`，SAKINE/COS_10461（模块 2144）请求两侧都没有的 `LIAITM3000`，模块 2097 要求两侧都没有的 MIKU `item.no=14707`，`MIKITM13698` 两行同名但对象组 ID 为 40093/40937、指同一实际档。（M6）
- [ ] PV1357、1365、1319 声明的 MP4 均缺失，同包有同号的 CRI USM。设备端已能换封装放 USM，Mac 打包仍用静态封面，见 [media](media.md)。（M6）
- [ ] Mac 上让 `PJD_MODS` 指向真实 Steam 原件后，重跑依赖原始 Module 的探针和 `test_real_inputs`。（M2）

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [module-id](../../features/module-id) · [device-names](../../features/device-names) |
| 代码 | [module_probe.py](../../pjdios/module_probe.py) · [module_objects.py](../../pjdios/module_objects.py) · [module_tables.py](../../pjdios/module_tables.py) · [module_ids.py](../../pjdios/module_ids.py) · [module_assets.py](../../pjdios/module_assets.py) · [garment_physics.py](../../pjdios/garment_physics.py) |
| 测试 | [test_module_probe.py](../../tests/test_module_probe.py) · [test_module_objects.py](../../tests/test_module_objects.py) · [test_garment_physics.py](../../tests/test_garment_physics.py) |
| 证据 | [private/module](../../private/module) · [private/module-objects](../../private/module-objects) · [private/module-slots](../../private/module-slots) · [private/module-test](../../private/module-test) · [private/garment-physics](../../private/garment-physics) · [private/eden-remaining](../../private/eden-remaining) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 在游戏内核对五首指定衣装和六首推荐重映射时 | [MAC_MODELS.md](../../PROJECT/modules/MAC_MODELS.md) |
| 处理 skin 与 OPD 物理数据、FARC 重封装或物理目录回读时 | [history/GARMENT_PHYSICS.md](../../PROJECT/modules/history/GARMENT_PHYSICS.md) |
| 要最初三首（PV1357、1365、1319）的跨包依赖、JP 原生衣装读法与 498 门槛、预览和动作资源时 | [history/MODULE.md](../../PROJECT/modules/history/MODULE.md) |
| 改对象与纹理表合并，或查对象档的目录层问题时；统计只含最初两套 | [history/MODULE_OBJECTS.md](../../PROJECT/modules/history/MODULE_OBJECTS.md) |
| 要三套合并约定、第三套与电影曲 `pv_costume` 处理、资产包和证据位置时 | [history/MODULE_PILOT.md](../../PROJECT/modules/history/MODULE_PILOT.md) |
| 分配新的模块、COS 或定制号，改名称表，或查 118 套清点与共享依赖时 | [history/MODULE_SLOTS.md](../../PROJECT/modules/history/MODULE_SLOTS.md) |
| 做“衣装和资源包”（设备端 MOD 第二期）的任何一张卡以前。次序和打钩在本机根目录的 PLAN.md | [devmods2/SPEC.md](../../PROJECT/modules/devmods2/SPEC.md) · [devmods2/RULES.md](../../PROJECT/modules/devmods2/RULES.md) · [devmods2/REVIEW.md](../../PROJECT/modules/devmods2/REVIEW.md) |
| 第二期的任务卡 | [K0](../../PROJECT/modules/devmods2/K0.md) · [K1](../../PROJECT/modules/devmods2/K1.md) · [K2](../../PROJECT/modules/devmods2/K2.md) · [K4](../../PROJECT/modules/devmods2/K4.md) · [K5](../../PROJECT/modules/devmods2/K5.md) · [K6](../../PROJECT/modules/devmods2/K6.md) · [K7](../../PROJECT/modules/devmods2/K7.md) · [K8](../../PROJECT/modules/devmods2/K8.md) · [K9](../../PROJECT/modules/devmods2/K9.md) · [K10](../../PROJECT/modules/devmods2/K10.md) · [K11](../../PROJECT/modules/devmods2/K11.md) · [K12](../../PROJECT/modules/devmods2/K12.md) · [K13](../../PROJECT/modules/devmods2/K13.md) · [K14](../../PROJECT/modules/devmods2/K14.md) · [K15](../../PROJECT/modules/devmods2/K15.md) · [T1](../../PROJECT/modules/devmods2/T1.md) · [KA](../../PROJECT/modules/devmods2/KA.md) |
