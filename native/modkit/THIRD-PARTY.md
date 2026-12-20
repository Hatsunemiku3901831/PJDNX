# PJDModKit 第三方源码

[TOMLDecoder 0.4.5](https://github.com/dduan/TOMLDecoder/tree/a2bbd2796fe3064e107de18cb56031052c4fa899) 采用 [MIT 许可](Vendor/TOMLDecoder/LICENSE.md)。Vendor/TOMLDecoder 保留上游 Sources/TOMLDecoder 下的 Swift 文件和 Parsing 目录。为保留配置中的日期时间原文，Parsing/Parser.swift 的 unpackAnyValue 在日期时间验证成功后返回原始文本，避免格式化改变分隔符或小数位数。
