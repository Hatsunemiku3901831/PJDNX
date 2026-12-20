# PJDModKit 第三方源码

[TOMLDecoder 0.4.5](https://github.com/dduan/TOMLDecoder/tree/a2bbd2796fe3064e107de18cb56031052c4fa899) 采用 [MIT 许可](Vendor/TOMLDecoder/LICENSE.md)。Vendor/TOMLDecoder 保留上游 Sources/TOMLDecoder 下的 Swift 文件和 Parsing 目录。为保留配置中的日期时间原文，Parsing/Parser.swift 的 unpackAnyValue 在日期时间验证成功后返回原始文本，避免格式化改变分隔符或小数位数。

DSC 指令参数个数来自 [Open-PD-Script-Editor 93c10c83 的 opcode_db/db.json](https://github.com/nastys/Open-PD-Script-Editor/blob/93c10c83f9e36e4f45b2cd0404eb99b9a6de1400/opcode_db/db.json) 中的 info_FT。沿用 [MIT 许可](LICENSE-DSC.txt)，从 pjdios/songs/dsc.py 的 _ARGC 导出。

[stb_vorbis 1.22](https://github.com/nothings/stb/blob/1ee679c/stb_vorbis.c) 采用 [MIT 许可](Vendor/stb_vorbis/LICENSE)。从仓内 native/runtime/dm/third_party/stb_vorbis 复制，保留运行层对多声道 residue 的修正。Vorbis.c 仅启用内存读取的浮点解码，并为与宿主共用的六个符号加前缀。

BC1、BC3 插值和取整对照本机安装的 [texture2ddecoder 1.0.6](https://github.com/K0lb3/texture2ddecoder)（MIT）。Swift 实现独立编写，没有复制该库源码或链接该库。
