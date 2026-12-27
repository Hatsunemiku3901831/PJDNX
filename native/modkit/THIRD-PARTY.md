# PJDModKit 第三方源码

[TOMLDecoder 0.4.5](https://github.com/dduan/TOMLDecoder/tree/a2bbd2796fe3064e107de18cb56031052c4fa899) 采用 [MIT 许可](Vendor/TOMLDecoder/LICENSE.md)。Vendor/TOMLDecoder 保留上游 Sources/TOMLDecoder 下的 Swift 文件和 Parsing 目录。为保留配置中的日期时间原文，Parsing/Parser.swift 的 unpackAnyValue 在日期时间验证成功后返回原始文本，避免格式化改变分隔符或小数位数。

DSC 指令参数个数来自 [Open-PD-Script-Editor 93c10c83 的 opcode_db/db.json](https://github.com/nastys/Open-PD-Script-Editor/blob/93c10c83f9e36e4f45b2cd0404eb99b9a6de1400/opcode_db/db.json) 中的 info_FT。沿用 [MIT 许可](LICENSE-DSC.txt)，从 [rules.json](../../profiles/0100F3100DA46000/rules.json) 的 common.dsc._ARGC 导出。

[stb_vorbis 1.22](https://github.com/nothings/stb/blob/1ee679c/stb_vorbis.c) 采用 [MIT 许可](Vendor/stb_vorbis/LICENSE)。从仓内 native/runtime/dm/third_party/stb_vorbis 复制，保留运行层对多声道 residue 的修正。Vorbis.c 仅启用内存读取的浮点解码，并为与宿主共用的六个符号加前缀。

BC1、BC3 插值和取整对照本机安装的 [texture2ddecoder 1.0.6](https://github.com/K0lb3/texture2ddecoder)（MIT）。Swift 实现独立编写，没有复制该库源码或链接该库。

[libarchive 3.8.11](https://github.com/libarchive/libarchive/releases/download/v3.8.11/libarchive-3.8.11.tar.xz) 的源码包 SHA-256 为 `a3dc0872b1b39da34dc18ef1b944f0f11ffd37425d70ae04be679279f1cf43d2`。Vendor/CArchive 保留 ZIP、7z、RAR4 和 RAR5 的读取代码、所需公共模块及[许可声明](Vendor/CArchive/COPYING)，其中没有提到的 NetBSD 基金会和加州大学两家的声明另列在 [NOTICES](Vendor/CArchive/NOTICES)。为避免依赖 iOS 缺少的区域数据，修改了 `archive_string.c` 的 `default_iconv_charset`，在苹果平台默认使用 UTF-8，并为按文件描述符读取加入 `archive_read_open_fd.c`、移除 `archive_read_open_memory.c`。各文件以原始声明为准，BLAKE2 采用 CC0。解包测试的 RAR4、RAR5、加密 7z 和分卷 RAR 取自该版本 libarchive/test 中的 test_read_format_rar_windows.rar.uu、test_read_format_rar5_compressed.rar.uu、test_read_format_7zip_encryption.7z.uu 和 test_rar_multivolume_single_file.part1.rar.uu，沿用同一许可。

[XZ Utils 5.8.5](https://github.com/tukaani-project/xz/releases/download/v5.8.5/xz-5.8.5.tar.gz) 的源码包 SHA-256 为 `7393bd41ebac79c9817547f27b599a55db5574978f5902453f5a9e6665fec789`。Vendor/CLzma 使用 liblzma 解码部分和共用头文件，保留[许可说明](Vendor/CLzma/COPYING)和 [0BSD 原文](Vendor/CLzma/COPYING.0BSD)。两个 C 目标由 SwiftPM 直接编译，使用各自的 config.h 和系统 zlib、bzip2、iconv。

加密 FARC 的格式和常量来自 [MikuMikuLibrary 82380f1e](https://github.com/blueskythlikesclouds/MikuMikuLibrary/blob/82380f1e/MikuMikuLibrary/Archives/FarcArchive.cs)，采用 MIT 许可。Swift 实现独立编写。

# MIT License

Copyright (c) 2023 Skyth

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

- The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
