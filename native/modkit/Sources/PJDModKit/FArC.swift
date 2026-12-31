import Foundation
import zlib

let farcMemberLimit = 128 * 1024 * 1024

package func farcGzip(_ raw: Data) throws -> Data {
    var stream = z_stream()
    guard deflateInit2_(&stream, 9, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                        Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
        throw ModKitError("gzip initialization failed")
    }
    defer { deflateEnd(&stream) }
    var packed = Data(count: Int(deflateBound(&stream, UInt(raw.count))))
    let result = raw.withUnsafeBytes { input in
        packed.withUnsafeMutableBytes { output in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(input.count)
            stream.next_out = output.bindMemory(to: UInt8.self).baseAddress
            stream.avail_out = UInt32(output.count)
            return deflate(&stream, Z_FINISH)
        }
    }
    guard result == Z_STREAM_END else { throw ModKitError("gzip compression failed") }
    packed.count = Int(stream.total_out)
    packed[9] = 10
    return packed
}

package func farcPack(_ name: String, _ raw: Data) throws -> Data {
    try farcArchive(name, packed: farcGzip(raw), plain: raw.count)
}

func farcRename(_ archive: Data, to name: String) throws -> Data {
    let member = try farcMember(archive)
    return try farcArchive(name, packed: member.packed, plain: member.plain)
}

private func farcArchive(_ name: String, packed: Data, plain: Int) throws -> Data {
    guard let member = name.data(using: .ascii) else { throw ModKitError("non-ASCII FArC name") }
    let offset = member.count + 25
    var archive = Data("FArC".utf8)
    func append(_ n: Int) {
        withUnsafeBytes(of: UInt32(n).bigEndian) { archive.append(contentsOf: $0) }
    }
    append(offset - 8)
    append(1)
    archive.append(member)
    archive.append(0)
    append(offset)
    append(packed.count)
    append(plain)
    archive.append(packed)
    return archive
}

package func farcUnpack(_ bytes: Data) throws -> (String, Data) {
    let member = try farcMember(bytes)
    return (member.name, try farcInflate(member.packed, member.plain))
}

private func farcMember(_ bytes: Data) throws -> (name: String, packed: Data, plain: Int) {
    guard bytes.count >= 24, bytes.starts(with: "FArC".utf8) else { throw ModKitError("expected plain FArC") }
    func word(_ i: Int) -> Int {
        bytes.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: i, as: UInt32.self).bigEndian) }
    }
    guard let end = bytes[12...].firstIndex(of: 0), end + 13 == word(4) + 8, end + 13 <= bytes.count else {
        throw ModKitError("unsupported FArC directory")
    }
    let offset = word(end + 1), packed = word(end + 5), plain = word(end + 9)
    guard offset >= end + 13, offset + packed <= bytes.count else { throw ModKitError("bad FArC member bounds") }
    guard plain > 0, plain <= farcMemberLimit else { throw ModKitError("unsupported FArC member") }
    guard let name = String(data: bytes[12..<end], encoding: .ascii) else { throw ModKitError("non-ASCII FArC name") }
    return (name, bytes[offset..<(offset + packed)], plain)
}

func farcInflate(_ packed: Data, _ plain: Int) throws -> Data {
    var stream = z_stream()
    guard inflateInit2_(&stream, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
        throw ModKitError("invalid FArC gzip stream")
    }
    defer { inflateEnd(&stream) }
    // Mapped, not allocated: a freed heap block of this size keeps counting against the process.
    let size = plain + 1, pages = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)!
    var raw = Data(bytesNoCopy: pages, count: size, deallocator: .custom { base, _ in munmap(base, size) })
    let status = packed.withUnsafeBytes { input in
        raw.withUnsafeMutableBytes { output in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(input.count)
            stream.next_out = output.bindMemory(to: UInt8.self).baseAddress
            stream.avail_out = UInt32(output.count)
            return inflate(&stream, Z_FINISH)
        }
    }
    if status == Z_DATA_ERROR || status == Z_NEED_DICT { throw ModKitError("invalid FArC gzip stream") }
    guard status == Z_STREAM_END, stream.avail_in == 0 else { throw ModKitError("incomplete or extra FArC member") }
    guard stream.total_out == plain else { throw ModKitError("FArC size mismatch") }
    raw.count = plain
    return raw
}
