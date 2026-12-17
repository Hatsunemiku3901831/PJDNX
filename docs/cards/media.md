# 封面、背景与场景（media）

**范围** 封面与图集合并、纹理格式变体、静态背景影片、原 USM 的阻塞，以及 Edit、X、F 2nd 三类场景的处理。音轨与另唱见 [audio](audio.md)。

## 现状

- **简中选曲** 双曲与 144 首均已核对简中共享图集和精灵库，Mac 双曲已读到简中覆盖与两份单曲大图。两版均已验证 PV900 歌名补字，144 首版已实跑 PV900 部分歌词、回读两种字重的新增字形。[MAC_CN](../../PROJECT/media/MAC_CN.md)

- **离线改写** 当前组合新增的 144 首全部使用测试用静态背景：每首用本曲封面的 SONG_JK 生成无声 H.264 MP4，音乐走独立原 OGG。每条视频都核过帧数、PTS、分辨率和完整解码并覆盖 PV_END；这是用户授权的测试方案，不是原 PV 转制。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- **真实输入检查** 成品反查：Steam 封面原件的 JK 逐像素对照 144 张预览 PNG，432 个 MP4 抽样帧（每段首、中、末帧）都唯一最接近本曲封面，按通道平均绝对误差最高 1.7433，与次近参考的间隔最小 5.0677（8 位色阶）。144 份封面内层内容与 Steam 原件相同，设备解码和显示未验证。[MEDIA](../../PROJECT/media/history/MEDIA.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- **真实输入检查** 正式 PV 仍阻塞：Eden 包 147 个 USM 严格首帧探测全部失败，原 USM 转换未实现，`pjdios.media.inspect_usm` 只作诊断。原因和尚不能断定的部分见下节。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- **追加封面** [MODS 构建](../../PROJECT/catalog/BUILD_EDAN.md) 按规模自动切换精灵组编码。Dingzhen 和 Doatz 共新增 111 首，已生成 4,185 组、7 页小图。[容量与依据](../../PROJECT/media/SPRITE_CAPACITY.md)
- **离线改写** 封面与小图：单曲 BG、JK、LOGO 保留原数据，新增小图直接移植压缩块到新纹理页；DXT1、DXT5 和 X 组合自带的 RGBA8 已接入固定曲库合并与静态画面。Windows 端对照不能证明纹理上传、图集命中或渲染。[COVER](../../PROJECT/media/history/COVER.md) · [ART_VARIANTS](../../PROJECT/media/history/ART_VARIANTS.md)
- **离线改写** 场景：Edit、F 2nd、X 四包 34 曲先做静态筛查再分专题处理，X 七首（测试号 843–849）和 Edit 两首 1216、1201（877–878）换成本曲封面画面、保留玩法指令，已进 144 首。F 2nd 三首和其余 22 首 Edit 未纳入，游戏内场景显示与计分未验证。[SCENE](../../PROJECT/media/history/SCENE.md) · [EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- **局部测试** Mac 回归用 PATH 上的 FFmpeg、FFprobe 跑本领域自制夹具，全项目 161 项中 160 通过、1 项跳过。完整 Steam 曲包未随迁。[MACOS](../../PROJECT/workspace/MACOS.md)

## 已定结论与规则

**测试背景与正式 PV**

- 〔规则〕静态背景只作测试：本曲 SONG_JK、无声 H.264 MP4 与独立 OGG，组合必须标注测试用途，原 PV 另行验收，不可视为游戏兼容。[A1](../../PROJECT/IOS_A1_INTEGRATION.md) · [MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔规则〕正式 PV 保留时间轴、音轨、场景与分支声音；USM 首帧失败、轨道不明或时序缺失时暂停正式准入。替换视觉场景不授权丢弃效果音。[A1](../../PROJECT/IOS_A1_INTEGRATION.md)
- 〔规则〕无解密、无密钥；USM 转换流程草稿不可用于正式输出。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔静态观察〕阻塞原因：147 个 USM 的严格首帧探测（FFmpeg `-xerror -frames:v 1`）均失败，未找到能直接解码的候选；PV1369、PV1272 源视频报 invalid frame marker / frame header，改用 libvpx-vp9 独立解码器首帧仍返回 Bitstream not supported。FFmpeg USM demux 读取帧时间字段后舍弃、按声明帧率设时基，尚无法证明时间轴一致。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔静态观察〕尚不能断定：不能仅凭错误断定是否加密，也未排除帧边界识别或共用 USM demux 的边界问题。chunk 原始时间/频率字段（PV1369 为 0/3000、99/3000，PV1272 为 0/2400、99/2400）的含义和实际时基未独立验证，FFprobe 推导的 PTS 不算原始时间证据。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔静态观察〕格式样本：PV1369 USM 声明 VP9 1280×720、30 fps、5557 帧，PV1272 为 VP9 1280×720、24 fps、4115 帧。本地 JP DLC `pv_734.mp4` 为 H.264 High、yuv420p、1920×1080、60000/1001、视频单流，此样本不构成完整格式规范。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔规则〕取图优先 SONG_JK，缺失或不唯一则拒绝，由人复核；144 首都要求从各自封面取到 JK。图集按 sprite 坐标垂直翻转、裁剪，等比例居中于黑色 1280×720，输出 H.264 High、yuv420p、30 fps、无音轨；生成画面本身不动 DSC 和音乐起点（场景替换见下节），原游戏音轨不重编码。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔规则〕帧数取 `ceil(max(OGG 精确采样时长, end_ticks/100000)*30)`，受 30 fps 量化，结束至多延后一帧，不声称精确匹配。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔静态观察〕双曲实测：1369 的 OGG 185.32678 秒、DSC end_ticks=18524999，输出 5560 帧 185.33333 秒；1272 的 OGG 171.458322 秒、end_ticks=17145832，输出 5144 帧 171.46667 秒。哈希在 `private/media/{1369,1272}/report.json`。[MEDIA](../../PROJECT/media/history/MEDIA.md)
- 〔规则〕FFmpeg 只复用 CLI 做处理和探测；Windows 用 BtbN 构建 N-123073-g743df5ded9（GPL shared），仅供本地研究、不发布，Mac 回归用 PATH 上的 FFmpeg。[MEDIA](../../PROJECT/media/history/MEDIA.md) · [MACOS](../../PROJECT/workspace/MACOS.md)

**封面与纹理**

- 〔规则〕只处理实测的单成员 gzip FArC 和 classic TXP。单曲 BG、JK、LOGO 保留原始数据，只更新外层成员名和数据库注册，直接移植压缩块、无重压缩，不整体引入 PC 图集中未选资源。[COVER](../../PROJECT/media/history/COVER.md)
- 〔规则〕JP `spr_db.bin` 原 3,926 个 set、31,939 条 sprite/texture 记录逐条回读，原共享 set 索引 3915 保留；`spr_sel_pvtmb.bin` 保留 4 张原纹理、258 个原小图及原始名称、模式和矩形。[COVER](../../PROJECT/media/history/COVER.md)
- 〔规则〕新增小图按 4×4 BC3 块截取 132×68 的带边距区域，显示内框 128×64；源 UV 的角点、尺寸、8 倍尺寸、8 倍角点四种表达，写回统一用原版角点。`private/cover` 只留早期双曲试验，现行生成走 `pjdios.fixed`。[COVER](../../PROJECT/media/history/COVER.md)
- 〔规则〕按实测格式处理，不按纹理名猜：格式 6（DXT1，alpha 强制不透明）、9（DXT5）和 X 组合的格式 2（RGBA8）可用，格式 7（DXT1a）和未知格式拒绝。X 组 `MERGE_BC5COMP_0` 实为格式 2 的 RGBA8 Logo，`MERGE_D5COMP_0` 为格式 6 的 DXT1 背景与 500 × 500 JK。[ART_VARIANTS](../../PROJECT/media/history/ART_VARIANTS.md) · [X_PACK](../../PROJECT/media/history/X_PACK.md)
- 〔规则〕sprite 按实际名称匹配，不固定后缀：1199 为 SONG_BG199 / SONG_JK199 / SONG_LOGO199，其余四首为 *001。保留原始 UV 和矩形，不统一改写；四首 LOGO 的 UV 高 300、像素矩形高 420（`uv_matches_rect=false`），`decode_sprite` 拒绝猜测，不代表图片损坏。[ART_VARIANTS](../../PROJECT/media/history/ART_VARIANTS.md)
- 〔静态观察〕首批五首 500×500 JK 由 texture2ddecoder 与 Pillow 各自解码，全部 RGBA 字节零差异。这只证明静态解码与无重编码保留，不证明目标运行端识别格式 6、LOGO 坐标语义或游戏内显示。[ART_VARIANTS](../../PROJECT/media/history/ART_VARIANTS.md)

**场景与背景替换**

- 〔静态观察〕筛查结果：34 曲 100 个活跃槽，12 个原谱流异常，88 个可完整分帧；72 份通过受保护字节、时间及 TARGET 连续性比对，其中 36 份进入电影子集实验范围。按整首依赖再筛，剩 1216、1228、1245、1556、1201、1204 六首共 20 份、19183 条 TARGET。[SCENE](../../PROJECT/media/history/SCENE.md)
- 〔规则〕换画面只用完整比对通过的转换：逐字保留 0 END、1 TIME、6 TARGET、24 LYRIC、25 MUSIC_PLAY、32 PV_END 和所有 TIME，逐条比对原字节、所属时间与相邻 TARGET，去掉画面后两组目标相邻也拒绝。只在首个 TIME 后加 14(1)、4(0,0)，原 MUSIC_PLAY 后加 67(1)、68(1)；原头 `0x14050921` 与声明 `0x15122517` 不改，单列复核。[SCENE](../../PROJECT/media/history/SCENE.md) · [SCENE_EXPORT](../../PROJECT/media/history/SCENE_EXPORT.md)
- 〔规则〕26 MODE_SELECT、28 BAR_TIME_SET、58 TARGET_FLYING_TIME、65 PV_BRANCH_MODE、73 SE_EFFECT、83 PV_END_FADEOUT 均受保护，非零分支、单独音效或超出视频子集的处理不准入。67/68 的原影片路径与 106 不自动适配，未知命令不得跳过。[SCENE](../../PROJECT/media/history/SCENE.md)
- 〔推测〕角色、相机、场景字段、Edit 效果、画面淡化、灯光、后处理等指令可省去，只是本次画面替换的假设；独立验证前不能证明全部上游资源和副作用都可省去。[SCENE](../../PROJECT/media/history/SCENE.md)
- 〔静态观察〕Edit 效果 43 与独立音效 73 走不同路径，但单凭分派名不能排除画面自身含音轨。1216 未执行 43，其 2D AET 与 1201 所用 Core `aet_gam_eff091.bin` 的音频记录数均为零；记录为零也不证明外部功能无副作用。[SCENE_EXPORT](../../PROJECT/media/history/SCENE_EXPORT.md)
- 〔规则〕1228、1245、1556、1204 的效果能找到登记但缺 AET 实物，原生场景控制器另有音频播放路径，因此不记为无声、不输出。[SCENE_EXPORT](../../PROJECT/media/history/SCENE_EXPORT.md)
- 〔规则〕Edit 两首只对 1216、1201 这两个完整身份切换到视频曲模板，不作其他文件的通用清理；来源按路径和摘要锁定，原库变动即需复核，禁止用其他同名曲目替换来源。`aet_gam_pv1216.bin`、`spr_gam_pv1216.farc` 是原画素材，不能当选曲封面。[SCENE_EXPORT](../../PROJECT/media/history/SCENE_EXPORT.md)
- 〔规则〕X 七首（PV803、805、816、818、819、820、827 → 843–849）的原始 DB、活动 DSC、OGG、大图和小图按相对路径与 SHA-256 绑定，每张谱面须匹配固定的转换前后摘要。保留 28、58、模式段与淡出，不为匹配数据库 BPM 改写 28 的原值；PV818 特殊幅度不裁剪轨迹，PV820 原 0 时刻的影片启动及显示方式 2 改为本曲封面前景方式 1。[X_PACK](../../PROJECT/media/history/X_PACK.md)
- 〔规则〕精灵背景五首（1231、1232、1236、1237、1247 → 881–885）原本无电影，由 `backdrop.py` 改用本曲封面。9 张谱面只在 MUSIC_PLAY 后加入 MOVIE_PLAY 和 MOVIE_DISP 共 16 字节，移除后与每份原件相同，1236、1247 保留原始目标几何（本领域原文未单列）。[EXPERIMENTS](../../PROJECT/catalog/history/EXPERIMENTS.md)
- 〔规则〕F 2nd 三首未纳入组合：`pv701.dll` 没有执行，也不把文件名当作只影响 701 的证据，日版已有四份 `pv_701_*.dsc`，新曲不能用同一身份。音频方面，9 张谱面的 12 次独立音效都在分支值 2 下、由运行时决定是否触发，PV719 另唱引用 Core 的 `pv_090_old.ogg`，细节见 [audio](audio.md)。[F2ND](../../PROJECT/media/history/F2ND.md)

## 未决项

- [ ] iOS 简中混排歌名与歌词实测、合集 6 个系统字形的实际歌词排版和 U+200B 零宽效果。[MAC_CN](../../PROJECT/media/MAC_CN.md)（M4/M5）

- [ ] 原 USM：先确认源帧数据可合法解码，查清错误是否源于加密、帧边界或 demux，独立核实 chunk 时间语义，之后才做逐帧、时长、音轨、整段解码和真机同步验收。目前缺可无密钥解码的 USM 正例及端到端成品测试。（M6）
- [ ] 完整 Steam 曲包未随迁：432 帧封面回查和 F 2nd 独立检查需要的 Steam 原件不在本机。（M2）
- [ ] 双曲对照 PV 900/901（源 1369、1272）：iOS 播放器对静态 MP4 的支持，静态 DSC tick/秒与实际游戏时序、判定同步，封面与小图显示。（M4）
- [ ] 144 首的纹理上传、图集命中与渲染，格式 6 在目标运行端的识别和 LOGO 坐标语义。（M5）
- [ ] X 七首：PV827 `pre_play_script=1` 的实际预播放；PV827 模式动作 1、3、8、9、8、9 未见顺序完全相同的 JP 原谱，所有模式动作不假设一定生效；真实场景、音量、命中时间与结算。（M5）
- [ ] Edit 两首：实际选曲、听感、角色筛选、显示时间、重试和结算。（M5）
- [ ] 其余 Edit：1228、1245、1556、1204 补齐效果 AET 后仍需独立检查内容与效果映射；PV1521 加载状态 22 按效果表逐槽预调用的路径；1250 同号 lyrics.txt，1257 首个 TIME 前出现 58 和目标；edit=2、演员、效果声音与图集待单独核实，其他阻塞见 `private/scenes/report.json` 逐谱报告。另唱缺口见 [audio](audio.md)。（M6）
- [ ] F 2nd 三首：701 多次切换画面与原号冲突，719 的两条 106 命令和特殊目标几何，721 依赖两条不同音效；跨包依赖、分支、另唱时序和 PC 行为分别验证。（M6）
- [ ] FFmpeg 相关的部署许可未验证。（M7）

## 归属

| 类别 | 路径 |
| --- | --- |
| 构建与扩展 | [wide-sprites](../../features/wide-sprites) · [zh-hans](../../features/zh-hans) |
| 原生字体 | [features/zh-hans/native](../../features/zh-hans/native) |
| 代码 | [cn_art.py](../../pjdios/cn_art.py) · [cn_font.py](../../pjdios/cn_font.py) · [media.py](../../pjdios/media.py) · [cover.py](../../pjdios/cover.py) · [art_variants.py](../../pjdios/art_variants.py) · [static_movie.py](../../pjdios/static_movie.py) · [jacket_check.py](../../pjdios/jacket_check.py) · [backdrop.py](../../pjdios/backdrop.py) · [scene_probe.py](../../pjdios/scene_probe.py) · [scene_export.py](../../pjdios/scene_export.py) · [xpack.py](../../pjdios/xpack.py) · [f2nd.py](../../pjdios/f2nd.py) |
| 测试 | [test_cn_art.py](../../tests/test_cn_art.py) · [test_cn_font.py](../../tests/test_cn_font.py) · [test_media.py](../../tests/test_media.py) · [test_cover.py](../../tests/test_cover.py) · [test_art_variants.py](../../tests/test_art_variants.py) · [test_static_movie.py](../../tests/test_static_movie.py) · [test_jackets.py](../../tests/test_jackets.py) · [test_scene_probe.py](../../tests/test_scene_probe.py) · [test_scene_export.py](../../tests/test_scene_export.py) · [test_xpack.py](../../tests/test_xpack.py) · [test_f2nd.py](../../tests/test_f2nd.py) |
| 配置 | [backdrop.tsv](../../profiles/0100F3100DA46000/backdrop.tsv) · [eden-x.tsv](../../profiles/0100F3100DA46000/eden-x.tsv) |
| 证据 | [private/media](../../private/media) · [private/cover](../../private/cover) · [private/art-variants](../../private/art-variants) · [private/scenes](../../private/scenes) · [private/edit-review](../../private/edit-review) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 简中选曲图集、歌名与歌词字形覆盖 | [MAC_CN.md](../../PROJECT/media/MAC_CN.md) |
| 改纹理格式支持（DXT1/DXT5、mip 链、UV 与矩形不一致）或调用 `art_variants` 接口时 | [history/ART_VARIANTS.md](../../PROJECT/media/history/ART_VARIANTS.md) |
| 改 `spr_db` 合并、共享小图图集或小图回读时 | [history/COVER.md](../../PROJECT/media/history/COVER.md) |
| 处理 F 2nd 三首的分支音效、`pv701.dll`、跨包另唱或原号冲突时 | [history/F2ND.md](../../PROJECT/media/history/F2ND.md) |
| 追加歌曲突破 22 首、核对组号和多格式小图页 | [SPRITE_CAPACITY.md](../../PROJECT/media/SPRITE_CAPACITY.md) |
| 查原 USM 阻塞证据、静态 MP4 的生成与时长规则、FFmpeg 来源或 432 帧回查方法时 | [history/MEDIA.md](../../PROJECT/media/history/MEDIA.md) |
| 改场景替换规则、查 1.0.8 跳表的命令分类或 34 曲筛查结果时 | [history/SCENE.md](../../PROJECT/media/history/SCENE.md) |
| 处理 Edit 两首的字段取舍、效果 43 与声音，或其余四首缺 AET 时 | [history/SCENE_EXPORT.md](../../PROJECT/media/history/SCENE_EXPORT.md) |
| 处理 X 七首的映射、逐谱指令保留、模式与淡出或 RGBA8/DXT1 双纹理时 | [history/X_PACK.md](../../PROJECT/media/history/X_PACK.md) |
