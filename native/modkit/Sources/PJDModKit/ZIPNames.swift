import CoreFoundation
import Foundation
import zlib

// libarchive exposes converted names, without the original ZIP flags or bytes.
// Its seekable reader visits the central directory entries in local-header order.
func zipNames(_ file: FileHandle) throws -> [String] {
    let size = Int(try file.seekToEnd())
    func read(_ start: Int, _ length: Int) throws -> ZIPRegion {
        try file.seek(toOffset: UInt64(start))
        let bytes = try file.read(upToCount: length) ?? Data()
        return ZIPRegion(bytes: bytes, start: start, fileSize: size)
    }

    let tail = max(0, size - 65557)
    let data = try read(tail, size - tail)
    guard let match = data.bytes.range(of: Data([80,75,5,6]), options: .backwards),
          tail + match.lowerBound + 22 <= size else { throw ModKitError("ZIP 中央目录不完整或为分卷包") }
    let end = tail + match.lowerBound
    try require(data.word(end + 4) == 0 && data.short(end + 8) == data.short(end + 10), "不支持 ZIP 分卷包")
    var count = try data.short(end + 10), pos = try data.word(end + 16)
    if end >= 20 {
        let locator = try read(end - 20, 20)
        if try locator.word(end - 20) == 0x07064b50 {
            let record = try locator.zipOffset(end - 12)
            let header = try read(record, 56)
            try require(locator.word(end - 4) == 1 && header.word(record + 16) == 0 && header.word(record + 20) == 0,
                        "不支持 ZIP64 分卷包")
            count = try header.zipOffset(record + 32)
            pos = try header.zipOffset(record + 48)
        }
    }
    var entries = [(Int, String)]()
    for _ in 0..<count {
        try require(pos + 4 <= size, "out-of-bounds integer")
        let header = try read(pos, 46)
        try require(header.word(pos) == 0x02014b50, "无效 ZIP 中央目录项 \(pos)")
        let flags = try header.short(pos + 8)
        let start = pos + 46, extra = try start + header.short(pos + 28)
        let next = try extra + header.short(pos + 30)
        try require(next <= end, "ZIP 文件名不完整 \(pos)")
        let data = try read(start, next - start)
        let raw = data.bytes.prefix(extra - start)
        var offset = try header.word(pos + 42), field = extra
        var unicode: String?
        while field + 4 <= next {
            let kind = try data.short(field), size = try data.short(field + 2)
            field += 4
            try require(field + size <= next, "ZIP 扩展字段不完整 \(field)")
            if kind == 0x7075 {
                let crc = raw.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32($0.count)) }
                guard size >= 5, data.bytes[field - start] == 1, try data.word(field + 1) == crc,
                      let name = String(data: data.bytes[(field+5-start)..<(field+size-start)], encoding: .utf8) else {
                    throw ModKitError("无效 ZIP Unicode 文件名 0x7075 \(field)")
                }
                unicode = name
            } else if kind == 1 && offset == 0xffffffff {
                // ZIP64 fields exist only for values that overflow their 32-bit slots.
                var address = field
                if try header.word(pos + 24) == 0xffffffff { address += 8 }
                if try header.word(pos + 20) == 0xffffffff { address += 8 }
                try require(address + 8 <= field + size, "ZIP64 文件偏移不完整 \(field)")
                offset = try data.zipOffset(address)
            }
            field += size
        }
        let name = try unicode ?? zipName(raw, flags: flags, start: start)
        entries.append((offset, name))
        pos = try next + header.short(pos + 32)
    }
    return entries.sorted { $0.0 < $1.0 }.map(\.1)
}

private func zipName(_ bytes: Data, flags: Int, start: Int) throws -> String {
    if let name = String(data: bytes, encoding: .utf8) { return name }
    try require(flags & 0x800 == 0, "无效 ZIP UTF-8 文件名 \(start)")
    for page: UInt32 in [932, 936] {
        let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringConvertWindowsCodepageToEncoding(page))
        if let name = String(data: bytes, encoding: .init(rawValue: encoding)) { return name }
    }
    throw ModKitError("无法解码 ZIP 文件名 \(start)")
}

private struct ZIPRegion {
    let bytes: Data
    let start: Int
    let fileSize: Int

    func word(_ pos: Int) throws -> Int {
        try bytes.word(pos - start)
    }

    func short(_ pos: Int) throws -> Int {
        guard pos + 2 <= start + bytes.count else { throw ModKitError("ZIP 字段不完整 \(pos)") }
        return bytes.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: pos - start, as: UInt16.self).littleEndian) }
    }

    func zipOffset(_ pos: Int) throws -> Int {
        guard pos + 8 <= start + bytes.count else { throw ModKitError("ZIP64 字段不完整 \(pos)") }
        let value = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: pos - start, as: UInt64.self).littleEndian }
        try require(value <= fileSize, "无效 ZIP64 字段 \(pos)")
        return Int(value)
    }
}
