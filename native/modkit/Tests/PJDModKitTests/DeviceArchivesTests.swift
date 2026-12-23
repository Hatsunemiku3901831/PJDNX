import Foundation
import Testing
@testable import PJDModKit

func farcData(_ kind: String, _ members: [(String, Data)], gzip: Bool, flags: Int = 0) throws -> Data {
    let compressed = kind == "FArC" || (kind == "FARC" && gzip)
    let start = kind == "FARC" ? 32 : 12
    let width = kind == "FArc" ? 9 : kind == "FArC" ? 13 : 17
    let offset = members.reduce(start) { $0 + $1.0.utf8.count + width }
    var header = Data(kind.utf8), body = Data()
    func append(_ number: Int) {
        withUnsafeBytes(of: UInt32(number).bigEndian) { header.append(contentsOf: $0) }
    }
    append(offset - 8)
    append(kind == "FARC" ? flags : 1)
    header.append(Data(count: start - 12))
    for (name, data) in members {
        let packed = compressed ? try farcGzip(data) : data
        header.append(contentsOf: name.utf8)
        header.append(0)
        append(offset + body.count)
        append(packed.count)
        if kind != "FArc" { append(data.count) }
        if kind == "FARC" { append(compressed ? 2 : 0) }
        body.append(packed)
    }
    return header + body
}

struct DeviceArchivesTests {
    private let members = [("b.bin", Data("bb".utf8)), ("a.bin", Data("aaaaa".utf8))]
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test func readsThreeKinds() throws {
        let cases = [("FArc", false, 0), ("FArC", true, 0), ("FARC", false, 0), ("FARC", true, 2)]
        for (kind, gzip, flags) in cases {
            let archive = try DeviceArchive(farcData(kind, members, gzip: gzip, flags: flags))
            #expect(archive.kind == kind)
            #expect(archive.names == ["b.bin", "a.bin"])
            #expect(try archive.data(0) == Data("bb".utf8))
            #expect(try archive.data(1) == Data("aaaaa".utf8))
            #expect(try archive.member("A.BIN") == Data("aaaaa".utf8))
            let error = #expect(throws: ModKitError.self) { try archive.member("c.bin") }
            #expect(error?.message == "归档里没有 c.bin")
        }
    }

    @Test func rejectsOtherFiles() throws {
        let other = #expect(throws: ModKitError.self) { try DeviceArchive(Data("PK\u{3}\u{4} x".utf8)) }
        #expect(other?.message == "不是 farc 归档")
        let blob = try farcData("FARC", members, gzip: false, flags: 5)
        let encrypted = #expect(throws: ModKitError.self) { try DeviceArchive(blob) }
        #expect(encrypted?.message == "归档是加密的")
    }

    @Test func rejectsBrokenArchives() throws {
        let blob = try farcData("FArC", members, gzip: true)
        let short = #expect(throws: ModKitError.self) { try DeviceArchive(blob.dropLast()) }
        #expect(short?.message == "归档不完整")
        var corrupt = blob
        corrupt.replaceSubrange(48..<49, with: [0])
        let archive = try DeviceArchive(corrupt)
        let stream = #expect(throws: ModKitError.self) { try archive.data(0) }
        #expect(stream?.message == "归档不完整")
        var oversized = blob
        oversized.replaceSubrange(26..<30, with: [0x10, 0, 0, 1])
        let size = #expect(throws: ModKitError.self) { try DeviceArchive(oversized) }
        #expect(size?.message == "归档成员 b.bin 有 256 MB，超过 256 MB")
    }

    @Test func writesPlain() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("plain.farc")
        try writeArchive([("b.bin", [Data("b".utf8), Data("b".utf8)]),
                          ("a.bin", [Data("aa".utf8), Data("aaa".utf8)])], to: file, compressed: false)
        let bytes = try Data(contentsOf: file)
        var expected = Data("FArc".utf8)
        expected.append(contentsOf: [0, 0, 0, 0x20, 0, 0, 0, 1])
        expected.append(contentsOf: "b.bin\0".utf8)
        expected.append(contentsOf: [0, 0, 0, 0x28, 0, 0, 0, 2])
        expected.append(contentsOf: "a.bin\0".utf8)
        expected.append(contentsOf: [0, 0, 0, 0x2a, 0, 0, 0, 5])
        expected.append(contentsOf: "bbaaaaa".utf8)
        #expect(bytes.count == 47)
        #expect(bytes == expected)
    }

    @Test func writesCompressed() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("compressed.farc")
        var seed: UInt32 = 1
        let middle = Data((0..<(300 * 1024)).map { _ -> UInt8 in
            seed = seed &* 1664525 &+ 1013904223
            return UInt8(seed >> 24)
        })
        let parts = [Data("b".utf8), middle, Data("b".utf8)]
        try writeArchive([("b.bin", parts), ("a.bin", [Data("aaaaa".utf8)])], to: file, compressed: true)
        let bytes = try Data(contentsOf: file, options: .alwaysMapped)
        let archive = try DeviceArchive(bytes)
        #expect(archive.kind == "FArC")
        #expect(archive.names == ["b.bin", "a.bin"])
        #expect(try archive.data(0) == Data("b".utf8) + middle + Data("b".utf8))
        #expect(try archive.data(1) == Data("aaaaa".utf8))
        #expect(try bytes.part(8, 4) == Data([0, 0, 0, 1]))
        let last = try bytes.words(36, 2).map { Int(UInt32($0).byteSwapped) }
        #expect(last[0] + last[1] == bytes.count)
    }
}
