# 封面、背景与场景（media）

**范围** 设备端封面与图集、纹理、背景影片、3D PV、Edit、X 和 F 2nd 场景。音轨与另唱见 [audio](audio.md)。

## 现状

标着“离线改写”和“真实输入检查”的几条，以及双曲、144 首的数字，都是旧的固定组合留下的。那些组合 2026-12-28 起不再构建，现行做法看“设备端”开头的几条。

- **简中选曲** 旧的双曲与 144 首组合均已核对简中共享图集和精灵库，Mac 双曲已读到简中覆盖与两份单曲大图。两版均已验证 PV900 歌名补字，144 首版已实跑 PV900 部分歌词、回读两种字重的新增字形。[MAC_CN](../../PROJECT/media/MAC_CN.md)

- **离线改写** 历史组合新增的 144 首全部使用测试用静态背景：每首用本曲封面的 SONG_JK 生成无声 H.264 MP4，音乐走独立原 OGG。每条视频都核过帧数、PTS、分辨率和完整解码并覆盖 PV_END；这是用户授权的测试方案，不是原 PV 转制。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- **真实输入检查** 成品反查：Steam 封面原件的 JK 逐像素对照 144 张预览 PNG，432 个 MP4 抽样帧（每段首、中、末帧）都唯一最接近本曲封面，按通道平均绝对误差最高 1.7433，与次近参考的间隔最小 5.0677（8 位色阶）。144 份封面内层内容与 Steam 原件相同，设备解码和显示未验证。[MEDIA](../../PROJECT/media/history/MEDIA.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- **设备端的影片和 3D PV** 在设备上导入的歌，背景放包里自己的影片或 3D PV，放不全的退回影片或封面，写明缺什么；缺素材的 Edit PV 可以用公共包补齐。2026-12-25 在 1.0.9 上实测。Mac 播完 VP9 和 H.264 影片。iPad 核对了四首导入影片、三个样本包的 3D 和四层同挂。停用 Restored Edit Motions 后 La Gata 退回封面并提示缺六个动作，Hellfire 仍为 3D。重新启用后 La Gata 恢复 3D。规则见下节，规格和报告在本机 `local/memory/pvmod/`。
- 【实，仅 Mac】设备导入时从本曲 SONG_JK 取封面。小图优先用包里自带的那一格，留足边距且对齐的 BC3 小图整块搬，没有可用小图才从封面缩一张。应用时把其余格式的小图压成 BC3。见本机 `local/memory/thumbs/SPEC.md`。【静】影片可用就换封装，否则生成封面影片。精灵组统一按 13 位写入。应用时封面大图只换归档内的成员名，保留原压缩数据【实，仅 Mac，本机 `local/memory/songcap/cards/S3.md`】。[容量与依据](../../PROJECT/media/SPRITE_CAPACITY.md)
- **离线改写** 封面与小图：单曲 BG、JK、LOGO 保留原数据，新增小图直接移植压缩块到新纹理页；DXT1、DXT5 和 X 组合自带的 RGBA8 已接入固定曲库合并与静态画面。Windows 端对照不能证明纹理上传、图集命中或渲染。[COVER](../../PROJECT/media/history/COVER.md) · [ART_VARIANTS](../../PROJECT/media/history/ART_VARIANTS.md)
- **离线改写** 场景：Edit、F 2nd、X 四包 34 曲先做静态筛查再分专题处理，X 七首（测试号 843–849）和 Edit 两首 1216、1201（877–878）换成本曲封面画面、保留玩法指令，已进 144 首。F 2nd 三首和其余 22 首 Edit 未纳入，游戏内场景显示与计分未验证。[SCENE](../../PROJECT/media/history/SCENE.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- **局部测试** 2026-12-31（`6b30736`）Python 回归 79 条、Swift 内核 371 条、管理逻辑 56 条都通过，不用 FFmpeg。完整 Steam 曲包未随迁。[MACOS](../../PROJECT/workspace/MACOS.md)

## 已定结论与规则

**测试背景与正式 PV**

- 〔规则〕静态背景只作测试：本曲 SONG_JK、无声 H.264 MP4 与独立 OGG，组合必须标注测试用途，原 PV 另行验收，不可视为游戏兼容。[A1](../../PROJECT/IOS_A1_INTEGRATION.md) · [MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔规则〕正式 PV 保留时间轴、音轨、场景与分支声音；USM 首帧失败、轨道不明或时序缺失时暂停正式准入。替换视觉场景不授权丢弃效果音。[A1](../../PROJECT/IOS_A1_INTEGRATION.md)
- 〔规则〕无解密、无密钥，加密的 USM 不收。早期的 USM 转换流程草稿不可用于正式输出；设备端由内核换封装。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔运行验证〕首帧失败的原因：147 个 Eden USM 交给 FFmpeg（`-xerror -frames:v 1`）全部报 invalid frame marker 一类的错，换 libvpx-vp9 也不行。这种 USM 里的 VP9 每一帧前面带着 IVF 帧头，FFmpeg 的 USM 解封装不剥掉它，不是加密。2026-12-24 拿 Dingzhen 的 7866 跑同一条命令，报错一样，剥掉帧头以后整部解得开；手头 111 部（Dingzhen、Doatz）剥掉以后，片头和片中抽查的位置都解得开。Eden 的原件不在本机，没有重测，按报错一样推断。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔运行验证〕时间轴：VP9 用 IVF 帧头里的时间戳，精度 1 毫秒，与 WebM 相同，原样搬。H.264 没有时间戳，按 chunk 头里的频率字段算，它是帧率的 100 倍（PV1369 是 3000，PV1272 是 2400）。手头 111 部都不是变帧率。FFprobe 推导的 PTS 不算原始时间证据。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔静态观察〕格式样本：PV1369 USM 声明 VP9 1280×720、30 fps、5557 帧，PV1272 为 VP9 1280×720、24 fps、4115 帧。本地 JP DLC `pv_734.mp4` 为 H.264 High、yuv420p、1920×1080、60000/1001、视频单流，此样本不构成完整格式规范。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔规则〕取图优先 SONG_JK，缺失或不唯一则拒绝，由人复核；144 首都要求从各自封面取到 JK。图集按 sprite 坐标垂直翻转、裁剪，等比例居中于黑色 1280×720，输出 H.264 High、yuv420p、30 fps、无音轨；生成画面本身不动 DSC 和音乐起点（场景替换见下节），原游戏音轨不重编码。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔规则〕帧数取 `ceil(max(OGG 精确采样时长, end_ticks/100000)*30)`，受 30 fps 量化，结束至多延后一帧，不声称精确匹配。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔静态观察〕双曲实测：1369 的 OGG 185.32678 秒、DSC end_ticks=18524999，输出 5560 帧 185.33333 秒；1272 的 OGG 171.458322 秒、end_ticks=17145832，输出 5144 帧 171.46667 秒。哈希在 `private/media/{1369,1272}/report.json`。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔规则〕FFmpeg 只复用 CLI 做处理和探测；Windows 用 BtbN 构建 N-123073-g743df5ded9（GPL shared），仅供本地研究、不发布。用它的内容对照工具已随旧流程删除，现在构建、回归和设备端导入都不用 FFmpeg。[MEDIA](../../PROJECT/media/history/MEDIA.md) · [MACOS](../../PROJECT/workspace/MACOS.md)

**封面与纹理**

- 〔规则〕只处理实测的单成员 gzip FArC 和 classic TXP。单曲 BG、JK、LOGO 保留原始数据，只更新外层成员名和数据库注册，直接移植压缩块、无重压缩，不整体引入 PC 图集中未选资源。[COVER](../../PROJECT/media/history/COVER.md)
- 〔规则〕JP `spr_db.bin` 原 3,926 个 set、31,939 条 sprite/texture 记录逐条回读，原共享 set 索引 3915 保留；1.0.9 的底表改用 DLC 47024 自带的那份（条数相同，游戏先找到它），合好的表多写一份到 `rom_switch_dlc/dlc_patch/rom/2d/`；`spr_sel_pvtmb.bin` 保留 4 张原纹理、258 个原小图及原始名称、模式和矩形。[COVER](../../PROJECT/media/history/COVER.md)
- 〔规则〕新增小图按 4×4 BC3 块截取 132×68 的带边距区域，显示内框 128×64；源 UV 的角点、尺寸、8 倍尺寸、8 倍角点四种表达，写回统一用原版角点。`private/cover` 只留早期双曲试验。现行合图在内核的 [Atlas.swift](../../native/modkit/Sources/PJDModKit/Atlas.swift)。[COVER](../../PROJECT/media/history/COVER.md)
- 〔规则〕按实测格式处理，不按纹理名猜：格式 6（DXT1，alpha 强制不透明）、9（DXT5）和 X 组合的格式 2（RGBA8）可用，格式 7（DXT1a）和未知格式拒绝。X 组 `MERGE_BC5COMP_0` 实为格式 2 的 RGBA8 Logo，`MERGE_D5COMP_0` 为格式 6 的 DXT1 背景与 500 × 500 JK。[ART_VARIANTS](../../PROJECT/media/history/ART_VARIANTS.md) · [X_PACK](../../PROJECT/media/history/X_PACK.md)
- 〔规则〕sprite 按实际名称匹配，不固定后缀：1199 为 SONG_BG199 / SONG_JK199 / SONG_LOGO199，其余四首为 *001。保留原始 UV 和矩形，不统一改写；四首 LOGO 的 UV 高 300、像素矩形高 420，旧的解码函数拒绝猜测，不代表图片损坏。设备端导入改成按像素矩形重算 UV，见 [DeviceCovers.swift](../../native/modkit/Sources/PJDModKit/DeviceCovers.swift)。[ART_VARIANTS](../../PROJECT/media/history/ART_VARIANTS.md)
- 〔静态观察〕首批五首 500×500 JK 由 texture2ddecoder 与 Pillow 各自解码，全部 RGBA 字节零差异。这只证明静态解码与无重编码保留，不证明目标运行端识别格式 6、LOGO 坐标语义或游戏内显示。[ART_VARIANTS](../../PROJECT/media/history/ART_VARIANTS.md)

**设备端的影片和 3D PV**

- 〔规则〕歌曲层里放影片版或封面版，场景层里另放 3D 版，挂上时整条盖住前一版。以前导入的歌没有这些信息，照封面显示，重新导入才有影片和 3D。
- 〔规则〕影片只换封装，不转码：USM 里的 VP9 装成 WebM，USM 里的 H.264 装成 MP4，包里现成的 H.264 MP4 原样用，文件名都叫 `pv_<运行号>.mp4`。SDK 遇到不认识的影片，整个游戏会闪退，所以导入时只收 VP9 profile 0 和 8 位 4:2:0 逐行的 H.264（Baseline、Main、High，不超过 5.1 级），尺寸范围见规格第 7 节，一部不超过 512 MiB。MP4 的声音要真是 AAC：里面装着 MP3 的、从 MOV 改名来的、`ctts` 是版本 1 的，SDK 都不认。不能用的先换同一首的另一份（USM 和 MP4 互换），再没有就用封面，写明原因。这种 MP4 想放，只留画面重新封装再导入（`ffmpeg -i 原片.mp4 -map 0:v -c copy 新片.mp4`），影片的声音游戏本来就不放。影片比歌短的，放完以后背景是黑的。
- 〔规则〕要装 MOD 的，建议把 DLC 装齐，1.0.9 是 27 份。PC 的 MOD 社区也强烈建议装全曲包，很多 MOD 依赖 DLC 里的动作、舞台、特效。DLC 不全，游戏照样能玩，歌也照样能导；只是缺了素材的 3D PV 退回影片或封面，缺官方特效的会闪退，见下一条。
- 〔规则〕缺舞台、动作、背景图的，退回影片或封面；只缺特效、手持道具、舞台机关的照放。缺官方特效的文件会闪退，属上游限制，不修（用户 2026-12-28 定）：官方特效登记在本体，文件只在 DLC 14、15、33–37 里，这七份一份都没装时，点了官方特效的 3D 歌一开场就闪退（Mac 上坐实）。游戏和 MOD 本来就这样，PC 上对应 Extra Song Pack，Eden 的两个 Edit 包也写明缺它会崩。手头只有《La Gata Bajo La Lluvia》会碰上，1.0.9 补上七份里任意一份，或者停用动作公共包，就没事；1.0.8 的 DLC 都不带特效文件，装齐也会放成 3D，照代码同样会闪退，没有实跑。官方的舞台机关同理，缺带它的那份 DLC 时照代码也会闪退，没有实跑，手头没有歌碰上。素材先在自己包里找，再找日版（`scenes.json`），再找公共包。导入时记下要从包外找的素材名，列清单和应用时按当前装着的 DLC 和启用的公共包查找。补齐素材就能放 3D，删掉 DLC 后缺了必需的素材就退回影片或封面。场景表叫 `mod_pv_field.txt` 或 `pv_field.txt` 都读，同一首两份都有时以 `pv_field.txt` 为准。
- 〔规则〕公共包是没有歌、只有动作、舞台、特效、手持道具、背景图的包，要带着自己的登记表（特效可以不带），各导入一次，给别的歌当素材库，停用或删掉以后歌退回去。带着歌曲表、但里面一行谱面都没有的也算（有的动作包带一行，改官方那首），表不用，写一句说明。许可多是 CC BY-NC-ND 4.0，只能由用户自己导入，不放进应用、仓库和测试数据。
- 〔规则〕放不了的：用 New Classics 新音符的谱面，没有音符的谱面；封面不是两张贴图，或用了 BC5、BC7；加密的 USM，HEVC、AV1、10 位的影片，带字幕轨或时间码轨的 MP4；粒子、表情文件、歌内音效、材质微调、整曲灯光；一首超过 220 MB 的 3D。封面多一张 `IMAGE`、曲名图矩形写成 0×0 或从 (2,2) 起写整幅的照收。曲名图为 0×0 且封面全透明时，用包里的小图放大补上并写一句说明，没有小图仍不收【实，仅 Mac，本机 `local/memory/thumbs/SPEC.md`】。1296 个场景短码用完后，新导入的歌照收，播放影片或封面【实，仅 Mac，本机 `local/memory/songcap/cards/S5.md`】。要恢复 3D，需删掉一些带 3D 的包，再导入原先缺短码的包【静】。PC 的 DLL 不运行，写一句说明，歌照收。1.0.8 的官方资料只有 30 个编辑舞台，编辑动作和特效一个都没有，多数 Edit PV 要先导入公共包。
- 〔静态观察〕F 2nd 搬来的编辑动作有些该停在末帧，引擎却一律设成循环。设备版改一条指令（[edit-motion-stop](../../features/edit-motion-stop)），导入时再清掉动作自己的循环字。手头只有《La Gata Bajo La Lluvia》的第二个角色用到一个，三处都定格在末帧、人藏着，看不出；放到末尾再停的没有看过。
- 〔运行验证〕Mac 的 1080p60 VP9 软解占用进程 CPU 56%，静态封面占 36%。四层同挂连放七首导入的 3D 再放官方 733，峰值 1915 MB。2026-12-25 iPad 实测《破坏少女》进程 CPU 平均 56%，81 次采样中 2 次低于 118 fps。除去开头预取的第一段，18 段中只有切后台一段延迟超过 0.2 秒。官方《千本桜》打开菜单时一段多用 3.74 秒，连续播放复测 13 段未再出现。3D 曲在 thermal 2 时会连着几十秒降速，导入的不比官方的差：《パズル -DTEX Live-》打歌 240 秒里有 47 秒低于 118 fps，最低 62；官方 733 的 104 秒里有 37 秒，最低 52；官方 220 的 102 秒里有 35 秒，最低 87。那时进程几乎只用小核。前一天的官方 017 也有过 21 秒。全场进程峰值 1967 MiB，thermal 最高 2。

**3D PV 的动作速度**

- 〔静态观察〕高刷插件让动作任务每秒跑 60 个整步，又把帧步长改成 0.5，动作推进还乘着它，120 Hz 下人物动作就慢了一半。官方曲和导入的歌、三种应用都这样。[motion-step](../../features/motion-step) 跟着高刷启用，把倒数、正放、倒放三处的帧步长换成 1，高刷设成 60 Hz 时它自己不改。[MAC_ARM](../../PROJECT/host/MAC_ARM.md)
- 〔运行验证〕2026-12-25，1.0.9、120 Hz，下面的数都是 Mac 上量的。《ACUTE》0 号角色在第 4–44 秒最多落后歌曲 1 帧，修以前是 222 帧；《ワールドイズマイン》放一分钟，三种应用都落后不到 2 帧，修以前舞才跳到半分钟的位置；导入的 Edit PV《La Gata Bajo La Lluvia》第 126 秒起的动作每轮 7.1 秒，修以前 14 秒。动作互相过渡、暂停、重开、60 Hz 显示和掉帧也核对过；单帧卡过 1/6 秒时超出的部分不补，这是游戏原有的上限。两版改写后的函数与原版 60 Hz 时逐位相同（各 6000 种随机状态，正放、倒放、倒数和各种循环都在内）。1.0.8 没有实跑；倒着放的动作官方歌没有用到，画面没看过。
- 【静】[stage-rate](../../features/stage-rate) 使用引擎自带的隔帧渲染。开关字第 11、12 位控制重档的掌机、主机模式，第 13、14 位控制轻档的掌机、主机模式。开机不改这四位。引擎设置场景时，120/60 置齐四位并保留官方前后帧混合，60/60 清掉四位。默认 120/120 仍由游戏按模式和负载选择，例如主机模式有 97 首歌在歌曲、衣装和饰品等总分超过 3 时会自动减半。[原理与观察点](../../PROJECT/host/MAC_ARM.md#3d-pv-隔帧渲染)
- 【实，仅 Mac、仅无窗口】1.0.9 去叠影测试版在 1280×720 下跑 733，同段 19 个两秒区间，120/120 改为 120/60 后 GPU 平均每帧从 4.23 降到 2.00 毫秒，省 53%，音游显示节拍仍为 120 Hz。【静】隔帧时 3D 比音符晚约 8–17 毫秒，静止镜头少一道抗锯齿，垫底影片也随 3D 降到每秒 60 张。
- 【实，iPad】2026-12-30，1.0.9，音游 120、3D PV 60。去叠影测试版按每 300 帧统计，712 打歌、733 和 220 鉴赏分别测 240、218、210 秒，低于 118 fps 的段合计 0、2.6、0 秒，最低段 119.5、114.9、118.8 fps。733 有一帧耗时 127.9 毫秒，其中编译占 124.7 毫秒。整局热状态 0，进程峰值约 1.69 GiB。未跑同日默认档，12 月 25 日的三首在热状态 2，不能直接算改善幅度。另在 733 比较了两种画面，用户选用官方混合。
- 【实，iPad】1.0.9 修复版保留官方混合，取消开机强制隔帧。音游 120、3D PV 60 下，首次进入主菜单时彩色背景已恢复。【实，仅 Mac、仅无窗口】从选曲返回主菜单后背景正常。048 和 733 各采样 361 帧，子帧均严格交替，默认档与改前一致。1.0.8 仅编译。

**场景与背景替换（整包打包，已删）**

- 〔静态观察〕筛查结果：34 曲 100 个活跃槽，12 个原谱流异常，88 个可完整分帧；72 份通过受保护字节、时间及 TARGET 连续性比对，其中 36 份进入电影子集实验范围。按整首依赖再筛，剩 1216、1228、1245、1556、1201、1204 六首共 20 份、19183 条 TARGET。[SCENE](../../PROJECT/media/history/SCENE.md)
- 〔规则〕换画面只用完整比对通过的转换：逐字保留 0 END、1 TIME、6 TARGET、24 LYRIC、25 MUSIC_PLAY、32 PV_END 和所有 TIME，逐条比对原字节、所属时间与相邻 TARGET，去掉画面后两组目标相邻也拒绝。只在首个 TIME 后加 14(1)、4(0,0)，原 MUSIC_PLAY 后加 67(1)、68(1)；原头 `0x14050921` 与声明 `0x15122517` 不改，单列复核。[SCENE](../../PROJECT/media/history/SCENE.md) · [SCENE_EXPORT](../../PROJECT/media/history/SCENE_EXPORT.md)
- 〔规则〕26 MODE_SELECT、28 BAR_TIME_SET、58 TARGET_FLYING_TIME、65 PV_BRANCH_MODE、73 SE_EFFECT、83 PV_END_FADEOUT 均受保护，非零分支、单独音效或超出视频子集的处理不准入。设备端放得宽一些，见 [charts](charts.md) 的“设备端导入”。67/68 的原影片路径与 106 不自动适配，未知命令不得跳过。[SCENE](../../PROJECT/media/history/SCENE.md)
- 〔推测〕角色、相机、场景字段、Edit 效果、画面淡化、灯光、后处理等指令可省去，只是本次画面替换的假设；独立验证前不能证明全部上游资源和副作用都可省去。[SCENE](../../PROJECT/media/history/SCENE.md)
- 〔静态观察〕Edit 效果 43 与独立音效 73 走不同路径，但单凭分派名不能排除画面自身含音轨。1216 未执行 43，其 2D AET 与 1201 所用 Core `aet_gam_eff091.bin` 的音频记录数均为零；记录为零也不证明外部功能无副作用。[SCENE_EXPORT](../../PROJECT/media/history/SCENE_EXPORT.md)
- 〔规则〕1228、1245、1556、1204 的效果能找到登记但缺 AET 实物，原生场景控制器另有音频播放路径，因此不记为无声、不输出。[SCENE_EXPORT](../../PROJECT/media/history/SCENE_EXPORT.md)
- 〔规则〕Edit 两首只对 1216、1201 这两个完整身份切换到视频曲模板，不作其他文件的通用清理；来源按路径和摘要锁定，原库变动即需复核，禁止用其他同名曲目替换来源。`aet_gam_pv1216.bin`、`spr_gam_pv1216.farc` 是原画素材，不能当选曲封面。[SCENE_EXPORT](../../PROJECT/media/history/SCENE_EXPORT.md)
- 〔规则〕X 七首（PV803、805、816、818、819、820、827 → 843–849）的原始 DB、活动 DSC、OGG、大图和小图按相对路径与 SHA-256 绑定，每张谱面须匹配固定的转换前后摘要。保留 28、58、模式段与淡出，不为匹配数据库 BPM 改写 28 的原值；PV818 特殊幅度不裁剪轨迹，PV820 原 0 时刻的影片启动及显示方式 2 改为本曲封面前景方式 1。[X_PACK](../../PROJECT/media/history/X_PACK.md)
- 〔规则〕精灵背景五首（1231、1232、1236、1237、1247 → 881–885）原本无电影，由 `backdrop.py` 改用本曲封面。9 张谱面只在 MUSIC_PLAY 后加入 MOVIE_PLAY 和 MOVIE_DISP 共 16 字节，移除后与每份原件相同，1236、1247 保留原始目标几何（本领域原文未单列）。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- 〔规则〕F 2nd 三首未纳入组合：`pv701.dll` 没有执行，也不把文件名当作只影响 701 的证据，日版已有四份 `pv_701_*.dsc`，新曲不能用同一身份。音频方面，9 张谱面的 12 次独立音效都在分支值 2 下、由运行时决定是否触发，PV719 另唱引用 Core 的 `pv_090_old.ogg`，细节见 [audio](audio.md)。[F2ND](../../PROJECT/media/history/F2ND.md)

## 未决项

- [ ] iPad 上简中混排歌名与歌词的实测，由系统画的 7 个字形的实际歌词排版，以及 U+200B 的零宽效果。[MAC_CN](../../PROJECT/media/MAC_CN.md)（M4/M5）

- [x] 2026-12-25 在 iPad 上记录影片和 3D 的帧率、内存与系统热状态。六包导入不到 11 分 15 秒。
- [x] 2026-12-25 在 iPad 上以 120 Hz 鉴赏《ワールドイズマイン》（默认衣装）和《ACUTE》各至少一分钟，现场未见舞步持续落后。逐帧数据来自 Mac。
- [ ] 120 Hz 下粒子特效也慢一半（Mac 上量到每帧步长 0.25，应为 0.5），带帧率控制的二维动画写法相同，没有量到。与人物动作不是同一处，每版要再改 6 条指令，做不做等用户定。
- [x] 2026-12-26 验收查出的几处导入毛病修好了，都是换成社区别的包才碰得到，仅 Mac：三种 SDK 不认的 MP4（进那首歌会闪退）和超过 512 MiB 的影片，改成换另一份影片或用封面；场景表叫 `pv_field.txt` 的，3D 不再缺舞台；场景表里有别的编码的字，不再整包不收；动作头比登记的动作少的，3D 照放；公共包只换了登记表的更新，认得出要应用；动作包带着一行官方曲的歌曲表，不再当成歌曲包拒收。以前导入的包照用，要重新导入才换成新的做法。
- [ ] 只带文件、不带登记表的舞台、背景图、手持道具包不收，社区的 PSP 编辑舞台底包是这样。点名这些舞台的 Edit PV 只有封面，“装上带它的 DLC，或者导入带它的公共包，就会变成 3D”对它们不成立。要先有真包才能补。
- [ ] 完整 Steam 曲包未随迁：432 帧封面回查和 F 2nd 独立检查需要的 Steam 原件不在本机。（M2）
- [ ] 音游 120、3D PV 60：还差 iPad 同一天用 120/120 和 120/60 各跑一遍 712、733、220 做对照，用 60/60 打完一首，以及在 Mac 真窗口里点一遍设置。见本机 `local/memory/pvfps/reports/B5.md`。
- 作废：双曲对照 PV 900/901（源 1369、1272）的静态 MP4、时序和封面显示。这个组合不再构建，没有验收记录。
- 下面到 F 2nd 为止说的是 Eden 的歌，处理办法照旧组合写。等用户的 Eden 原包在设备上导入以后，按导入结果重看。
- [ ] 144 首的封面、小图和 LOGO 在 iPad 上的显示，格式 6 在目标运行端的识别。（M5）
- [ ] X 七首：PV827 `pre_play_script=1` 的实际预播放；PV827 模式动作 1、3、8、9、8、9 未见顺序完全相同的 JP 原谱，所有模式动作不假设一定生效；真实场景、音量、命中时间与结算。（M5）
- [ ] Edit 两首：实际选曲、听感、角色筛选、显示时间、重试和结算。（M5）
- [ ] 其余 Edit：1228、1245、1556、1204 补齐效果 AET 后仍需独立检查内容与效果映射；PV1521 加载状态 22 按效果表逐槽预调用的路径；1250 同号 lyrics.txt，1257 首个 TIME 前出现 58 和目标；edit=2、演员、效果声音与图集待单独核实，其他阻塞见 `private/scenes/report.json` 逐谱报告。另唱缺口见 [audio](audio.md)。（M6）
- [ ] F 2nd 三首：701 多次切换画面与原号冲突，719 的两条 106 命令和特殊目标几何，721 依赖两条不同音效；跨包依赖、分支、另唱时序和 PC 行为分别验证。（M6）
- [x] FFmpeg 相关的部署许可：应用不带也不链接 FFmpeg，不用验。

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [wide-sprites](../../features/wide-sprites) · [zh-hans](../../features/zh-hans) · [edit-motion-stop](../../features/edit-motion-stop) · [motion-step](../../features/motion-step) · [dlc-patch](../../features/dlc-patch) |
| 原生字体 | [features/zh-hans/native](../../features/zh-hans/native) |
| 证据 | [private/media](../../private/media) · [private/cover](../../private/cover) · [private/art-variants](../../private/art-variants) · [private/scenes](../../private/scenes) · [private/edit-review](../../private/edit-review) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 简中选曲图集、歌名与歌词字形覆盖 | [MAC_CN.md](../../PROJECT/media/MAC_CN.md) |
| 改纹理格式支持（DXT1/DXT5、mip 链、UV 与矩形不一致）时。文中的 Python 接口已删 | [history/ART_VARIANTS.md](../../PROJECT/media/history/ART_VARIANTS.md) |
| 改 `spr_db` 合并、共享小图图集或小图回读时 | [history/COVER.md](../../PROJECT/media/history/COVER.md) |
| 处理 F 2nd 三首的分支音效、`pv701.dll`、跨包另唱或原号冲突时 | [history/F2ND.md](../../PROJECT/media/history/F2ND.md) |
| 追加歌曲突破 22 首、核对组号和多格式小图页 | [SPRITE_CAPACITY.md](../../PROJECT/media/SPRITE_CAPACITY.md) |
| 查早期 USM 首帧失败的记录（原因见上文）、静态 MP4 的生成与时长规则、FFmpeg 来源或 432 帧回查方法时 | [history/MEDIA.md](../../PROJECT/media/history/MEDIA.md) |
| 改场景替换规则、查 1.0.8 跳表的命令分类或 34 曲筛查结果时 | [history/SCENE.md](../../PROJECT/media/history/SCENE.md) |
| 处理 Edit 两首的字段取舍、效果 43 与声音，或其余四首缺 AET 时 | [history/SCENE_EXPORT.md](../../PROJECT/media/history/SCENE_EXPORT.md) |
| 处理 X 七首的映射、逐谱指令保留、模式与淡出或 RGBA8/DXT1 双纹理时 | [history/X_PACK.md](../../PROJECT/media/history/X_PACK.md) |
