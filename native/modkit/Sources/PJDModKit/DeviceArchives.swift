import CommonCrypto
import Foundation
import zlib

private let incompleteArchive = ModKitError("归档不完整")
private typealias ArchiveEntry = (name: String, offset: Int, packed: Int, size: Int)

struct DeviceArchive {
    let kind: String, names: [String]
    private let members: [(packed: Data, size: Int)]

    init(_ blob: Data) throws {
        guard let kind = ["FArC", "FArc", "FARC"].first(where: { blob.starts(with: $0.utf8) }) else {
            throw ModKitError("不是 farc 归档")
        }
        self.kind = kind
        if kind == "FARC" {
            guard let flags = try? blob.word(8) else { throw incompleteArchive }
            try require(UInt32(flags).byteSwapped & 4 == 0, "归档是加密的")
        }
        let entries: [ArchiveEntry]
        do { entries = try archiveDirectory(blob, kind) }
        catch { throw incompleteArchive }
        names = entries.map(\.name)
        members = try entries.map { entry in
            let limit = max(entry.size, entry.packed)
            try require(limit <= 256 << 20, "归档成员 \(entry.name) 有 \(limit >> 20) MB，超过 256 MB")
            guard let packed = try? blob.part(entry.offset, entry.packed) else { throw incompleteArchive }
            return (packed, entry.size)
        }
    }

    func data(_ index: Int) throws -> Data {
        let member = members[index]
        if member.size == 0 { return member.packed }
        do { return try farcInflate(member.packed, member.size) }
        catch { throw incompleteArchive }
    }

    func member(_ name: String) throws -> Data {
        let key = name.lowercased().utf8
        guard let index = names.lastIndex(where: { $0.lowercased().utf8.elementsEqual(key) }) else {
            throw ModKitError("归档里没有 \(name)")
        }
        return try data(index)
    }
}

// The thumbnail archive uses the fixed FARC constant documented in THIRD-PARTY.md.
let sealedKey: [UInt8] = [
    0x13, 0x72, 0xD5, 0x7B, 0x6E, 0x9E, 0x31, 0xEB,
    0xA2, 0x39, 0xB8, 0x3C, 0x15, 0x57, 0xC6, 0xBB,
]

func openSealed(_ archive: Data) throws -> Data {
    func open(_ offset: Int, _ length: Int) throws -> Data {
        let iv = try Array(archive.part(offset, 16)), sealed = try Array(archive.part(offset + 16, length - 16))
        var plain = [UInt8](repeating: 0, count: sealed.count), count = 0
        let status = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                             sealedKey, 16, iv, sealed, sealed.count, &plain, plain.count, &count)
        try require(status == kCCSuccess, "封面小图集解不开：\(status)")
        return Data(plain.prefix(count))
    }
    let head = try open(16, Int(UInt32(archive.word(4)).byteSwapped) - 8)
    let fields = try head.words(16 + head.text(16).utf8.count + 1, 3).map { Int(UInt32($0).byteSwapped) }
    return try farcInflate(open(fields[0], fields[1]), fields[2])
}

private func archiveDirectory(_ blob: Data, _ kind: String) throws -> [ArchiveEntry] {
    let start = kind == "FARC" ? 32 : 12
    let end = Int(UInt32(try blob.word(4)).byteSwapped) + 8
    let table = try blob.part(start, end - start)
    let columns = kind == "FArc" ? 2 : kind == "FArC" ? 3 : 4
    var entries = [ArchiveEntry](), offset = 0
    while offset < table.count {
        let name = try table.text(offset)
        offset += name.utf8.count + 1
        let fields = try table.words(offset, columns).map { Int(UInt32($0).byteSwapped) }
        let compressed = kind == "FArC" || (kind == "FARC" && fields[3] & 2 != 0)
        entries.append((name, fields[0], fields[1], compressed ? fields[2] : 0))
        offset += 4 * columns
    }
    return entries
}

func writeArchive(_ members: [(String, [Data])], to file: URL, compressed: Bool) throws {
    let length = members.reduce(12) { $0 + $1.0.utf8.count + (compressed ? 13 : 9) }
    try Data(count: length).writeFile(file)
    let out = try FileHandle(forWritingTo: file)
    try out.seek(toOffset: UInt64(length))
    var header = Data((compressed ? "FArC" : "FArc").utf8)
    func append(_ value: Int) {
        withUnsafeBytes(of: UInt32(value).bigEndian) { header.append(contentsOf: $0) }
    }
    append(length - 8)
    append(1)
    var offset = length
    for (name, parts) in members {
        let size = parts.reduce(0) { $0 + $1.count }
        let packed: Int
        if compressed {
            packed = try deflateParts(parts, to: out)
        } else {
            for part in parts {
                try autoreleasepool { try out.write(contentsOf: part) }
            }
            packed = size
        }
        header.append(contentsOf: name.utf8)
        header.append(0)
        append(offset)
        append(packed)
        if compressed { append(size) }
        offset += packed
    }
    try out.seek(toOffset: 0)
    try autoreleasepool { try out.write(contentsOf: header) }
    try out.close()
}

// Feed each part separately so a large atlas never needs a contiguous copy.
private func deflateParts(_ parts: [Data], to out: FileHandle) throws -> Int {
    var stream = z_stream(), buffer = [UInt8](repeating: 0, count: 1 << 18)
    guard deflateInit2_(&stream, 6, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                        Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
        throw ModKitError("gzip initialization failed")
    }
    defer { deflateEnd(&stream) }
    func run(_ flush: Int32) throws {
        repeat {
            let count = buffer.withUnsafeMutableBufferPointer { output in
                stream.next_out = output.baseAddress
                stream.avail_out = UInt32(output.count)
                deflate(&stream, flush)
                return output.count - Int(stream.avail_out)
            }
            try autoreleasepool { try out.write(contentsOf: buffer[..<count]) }
        } while stream.avail_out == 0
    }
    for part in parts {
        try part.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(input.count)
            try run(Z_NO_FLUSH)
        }
    }
    try run(Z_FINISH)
    return Int(stream.total_out)
}
