# 着色器与渲染（graphics）

**范围** BNSH 到 SPIR-V、MSL 的离线核对，纹理类型回退的复核，以及之后真机上的渲染问题。宿主构建与上游工具链见 [host](host.md)。

## 现状

- **高刷新率** [108.5](../../PROJECT/host/MAC_IOS.md#edan-1085) 通过 NVN 和 CAMetalDisplayLink 限制原生渲染最高 120 FPS，禁止插帧。固定任务和动画使用[JP 计时对象](../../PROJECT/host/MAC_ARM.md#1085-原生渲染与逻辑时钟)。3D PV 的人物动作曾因此慢一半，2026-12-25 由 [motion-step](../../features/motion-step) 修正，见 [media](media.md)。

- **输入** 上游 shader_split 从 13,081 个资源拆出 404 对 BNSH。探针只用这批已固定摘要、无变换反馈的图形阶段，即 404 个顶点和 404 个像素阶段。级别：真实输入检查。[SHADERS](../../PROJECT/graphics/history/SHADERS.md) · [BASELINE](../../PROJECT/host/history/BASELINE.md)
- **翻译探针** Windows 上 808 个阶段全部完成翻译、SPIR-V 校验、生成 MSL 和反射。40 个像素入口带提前深度测试属性，7607 个参数缓冲区成员全部识别，13 份无绑定，drv_unfillable 为 0。另有 6 个自制单测通过，属局部测试。级别：真实输入检查。[SHADERS](../../PROJECT/graphics/history/SHADERS.md) · [报告](../../private/shader-probe/result/report.json)
- **纹理回退** shader_facts.tsv 无查询答案，7 个着色器共 23 次纹理类型回退到 2D。离线复核从七个对应原始 BNSH 找到全部 23 处的 2D 候选证据，共复核 2,374 项纹理反射，运行时类型仍记为 unknown。4 项自制测试通过，属局部测试。级别：真实输入检查。[SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md) · [报告](../../private/shader-review/report.json)
- **迁移核对** 迁移后用本机源码核对了 808 个着色器产物，核对通过。.NET 着色器、Windows NDK 和 WSL 这些生成步骤没有在 Mac 重跑。级别：真实输入检查。 · [核对日志](../../private/migration/copied.log) · [MACOS](../../PROJECT/workspace/MACOS.md)
- **原生源码模式** 本机 703b16ba 链 52ce8b6964cb 生成 808 项 MSL 与反射、1,022 项变体。按宿主算法复算 808 个阶段键一致，SDK 8 静态推测 NVN 53.312。5 个自制单测通过。[MAC_METAL](../../PROJECT/graphics/MAC_METAL.md)
- **双平台编译** 仓内工具重拆、macOS 和 iOS 的 Metal 编译、反射和镜像回读均通过。每平台 1,830 个库。Xcode 27.3 的 Metal 32023.928 经上游个人构建入口接受，未命中严格锁 32023.922。级别：Apple 着色器编译，签名和真机另验。[MAC_METAL](../../PROJECT/graphics/MAC_METAL.md) · [报告](../../private/mac/graphics/result/report.json)

## 已定结论与规则

**探针与工具**

- 规则：探针是私有 Windows 实验，与 NXNative 的 Apple 工具锁分开。不调用或修改官方工具锁，不发布缓存映像，不在上游构建，只在 `private/shader-probe` 下建副本、缓存和结果。[SHADERS](../../PROJECT/graphics/history/SHADERS.md)
- 规则：输出经临时目录整体发布，失败时保留上一份 result。报告记录输入、工具和输出的 SHA-256，以及转换器提示和反射信息。[SHADERS](../../PROJECT/graphics/history/SHADERS.md)
- 规则：离线转译通过不能代替 Apple 编译签名或真实渲染的验收，各级分别验收。[A1](../../PROJECT/IOS_A1_INTEGRATION.md)
- 静态观察：按 NXNative 77c6b875 的 dmsh_build.py 单程序 Maxwell 布局核对包、索引、阶段、键、SPH、c1 和 early_fragment_tests。dmsh_xlate 与 Ryujinx 1.3.2 子集（MIT）在副本中以 PublishAot=false 编译，使用 debug、reduced 和默认查询。原始 MSL 交给同一上游的 dmsh_reflect 读取绑定与驱动段。[SHADERS](../../PROJECT/graphics/history/SHADERS.md)
- 静态观察：SPIRV-Tools v2022.4（`12f5c853`，Apache-2.0）的 spirv-val 逐文件使用默认通用环境，未指定 Vulkan 平台。SPIRV-Cross `41c2648c`（Apache-2.0，部分头 MIT）取 NXNative 内含的六份 C++ 源码编译，由自制入口 [cross.cpp](../../tools/shader_probe/cross.cpp) 以 MSL 3.2、argument buffers、native texture buffers 和 pad fragment output 调用。[SHADERS](../../PROJECT/graphics/history/SHADERS.md)
- 规则：上游源树许可保留，翻译工具不复制到整合包。[SHADERS](../../PROJECT/graphics/history/SHADERS.md)
- 静态观察：提前深度测试属性按控制位逐个匹配。首次复跑遇到带该属性的入口后改为此法，完整复跑成功。[SHADERS](../../PROJECT/graphics/history/SHADERS.md)

**纹理类型回退**

- 静态观察：复核先核对 808 项 report/jobs、SPIR-V、资源反射 JSON 和 MSL 的 SHA-256，以及固定 split 包、shader_map 和 JP 1.0.8 内容索引。七个原始 BNSH 另核索引中的完整文件哈希、像素阶段 control/code key 和对应 probe 输入代码。[SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)
- 静态观察：23 处回退为 handle 8、A、C、E、10，对应 slot 0–4。hlsl 下 simple、simplea、simpleas、simples 四个程序各占 slot 0–4。postprocess_dof 下 dof_f2_render_tile0、dof_gather_tile0、dof_render_tile0 三个景深程序各只有 handle 8 / slot 0。[SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)
- 静态观察：每个匹配的原 BNSH 像素控制段内都有 NVfp 文本，紧邻的 buf14 句柄读取与纹理查询/采样操作明确标记 2D。四个 hlsl 程序覆盖 buf14 字节偏移 0、8、16、24、32，三个景深程序覆盖偏移 0。私有报告给出各读取和操作的 BNSH 文件偏移。[SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)
- 推测：buf14 的 8 字节序数对应翻译器报告的逻辑 slot，这只是静态对应关系。它未独立证明实际运行时资源绑定，也未证明控制段文本与机器码的所有语义完全一致。[SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)
- 规则：23 处只算“原始阶段文本支持 2D 的候选证据”，运行时类型保持 unknown。不自动写入类型事实表，不把默认值当确定事实。生成的 SPIR-V `OpTypeImage` 与 MSL 声明虽与 2D 一致，但来自当时的 2D 默认翻译，不构成独立确认。[SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)
- 静态观察：808 模块资源表中 2351 项未回退纹理和 23 项回退纹理都能匹配 set/binding，维度、数组和多重采样字段与翻译反射一致。这只验证同一翻译链内部一致，2351 也不代表这些纹理都有独立原始类型证据。[SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)
- 规则：复核只读，未改动 shader_facts.tsv、原 BNSH、既有 808 结果、选包或产品，未重新翻译、编译着色器或调用 GPU。原始内容和派生报告只留本机。[SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)
- 静态观察：上游只参考 BNSH 阶段定位与绑定约定，未复制代码。NVIDIA NV_fragment_program 的历史文档不能单独证明本游戏 NVfp5 文本和运行绑定的完整语义。[SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)

## 未决项

- [ ] 真机加载 iOS metallib 和实际 3D 画面已验证。反射的运行时匹配没有单独记录 [MAC_METAL](../../PROJECT/graphics/MAC_METAL.md)（M3）
- [ ] 23 处 2D 回退的运行时实际资源类型仍为 unknown，需以真实资源和画面对照 [SHADERS](../../PROJECT/graphics/history/SHADERS.md) · [SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)（M3）
- [ ] buf14 序数到逻辑 slot 的运行时绑定，以及深度比较、实际纹理描述符、采样器和运行路径，均未独立验证 [SHADER_REVIEW](../../PROJECT/graphics/history/SHADER_REVIEW.md)（M3）
- [ ] 真机核对角色轮廓后处理，Metal 报两条分支上可能未初始化的警告 [MAC_METAL](../../PROJECT/graphics/MAC_METAL.md)（M3）
- [ ] SDK 8 的 NVN 对象大小、解码器和真机画面需分别测试 [BASELINE](../../PROJECT/host/history/BASELINE.md)（M3）

## 归属

| 类别 | 路径 |
| --- | --- |
| 代码 | [metal.py](../../pjdios/metal.py) · [shader_probe.py](../../pjdios/shader_probe.py) · [shader_review.py](../../pjdios/shader_review.py) |
| 测试 | [test_metal.py](../../tests/test_metal.py) · [test_shader_probe.py](../../tests/test_shader_probe.py) · [test_shader_review.py](../../tests/test_shader_review.py) |
| 工具 | [shader_probe/](../../tools/shader_probe) |
| 证据 | [private/mac/graphics](../../private/mac/graphics) · [private/shader-probe](../../private/shader-probe) · [private/shader-review](../../private/shader-review) |

## 专题导读

下列专题和私有证据仅在本机工作区可用。

日常任务只读本卡。下表的原文只在需要对应细节时再读。

| 需要什么 | 读哪篇 |
| --- | --- |
| 在 Apple Silicon 上重拆和编译双平台库、复核反射和 SDK 8 静态证据 | [MAC_METAL.md](../../PROJECT/graphics/MAC_METAL.md) |
| 要重跑或修改 BNSH→SPIR-V→MSL 探针，查工具版本、许可或 808 项翻译统计时 | [history/SHADERS.md](../../PROJECT/graphics/history/SHADERS.md) |
| 要处理 23 处纹理类型回退，查七个原始 BNSH 的 2D 证据位置，或判断哪些类型仍算未知时 | [history/SHADER_REVIEW.md](../../PROJECT/graphics/history/SHADER_REVIEW.md) |
