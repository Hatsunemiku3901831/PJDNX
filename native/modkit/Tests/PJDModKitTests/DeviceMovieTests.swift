import Foundation
import Testing
@testable import PJDModKit

struct DeviceMovieTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let sps = Data([0x67, 0x4d, 0x00, 0x1e, 0xf4, 0x21, 0x32])
    private var source: URL { root.appendingPathComponent("source") }
    private var ftyp: Data { box("ftyp", Data("isom".utf8) + big(0)) }

    @Test func vp9ClusterAfterThirtySeconds() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = try convert(vp9(), ["codec": .string("vp9"), "width": .int(320), "height": .int(180),
                                       "frames": .int(4), "milliseconds": .int(40001)])
        #expect(bytes.count == 586)
        #expect(sha256(bytes) == "5d705683eefc032a9b8ffc77f5e24469075e8ca122e02c63aeabf1989f69e929")
    }

    @Test func h264At25FramesPerSecond() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = try convert(h264(), ["codec": .string("h264"), "width": .int(64), "height": .int(64),
                                        "frames": .int(3), "milliseconds": .int(120)])
        #expect(bytes.count == 775)
        #expect(sha256(bytes) == "bb25d3ba6a51444c92f131694e4e8a6fae8e996061cd632e820b86c3e78135fb")
    }

    @Test func copiesMP4WithAudio() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let original = mp4(offsets: 0)
        let bytes = try convert(original, ["codec": .string("h264"), "width": .int(64), "height": .int(64),
                                           "frames": .int(3), "milliseconds": .int(119)])
        #expect(bytes == original)
    }

    @Test func refusedMoviesLeaveNoFile() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let extended = ftyp + big(1) + Data("moov".utf8)
        let cases: [(Data, String)] = [
            (vp9(codec: "VP80"), "画面编码是 VP80，只能放 VP9 和 H.264"),
            (vp9(first: 0x92), "VP9 只能放 profile 0"),
            (vp9(width: 160), "画面是 160×180，大小放不了"),
            (vp9(first: 0x86), "画面的写法不认识"),
            (h264(first: 0x41), "画面的写法不认识"),
            (vp9(denominator: 0), "画面的写法不认识"),
            (vp9(second: 0x8000_0000_0000_0000), "画面的写法不认识"),
            (vp9().dropLast(), "文件不完整"),
            (mp4(subtitles: true), "带着字幕或别的轨"),
            (mp4(object: 0x6b), "音轨只能有一条 AAC"),
            (mp4(version: 1), "音轨的写法不认识"),
            (mp4(offsets: 0x0100_0000), "画面的写法不认识"),
            (extended + big(0x8000_0000, 0), "文件不完整"),
            (extended + big(0x8000_0000, 8), "文件不完整"),
        ]
        for (index, (bytes, message)) in cases.enumerated() {
            let out = root.appendingPathComponent(String(index))
            try bytes.writeFile(source)
            let error = #expect(throws: ModKitError.self) { try deviceMovie(source, to: out) }
            #expect(error?.message == message)
            #expect(!FileManager.default.fileExists(atPath: out.path))
        }
    }

    @Test func refusesMovieOverLimit() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try mp4().writeFile(source)
        let file = try FileHandle(forWritingTo: source)
        try file.truncate(atOffset: 512 << 20 + 1)
        try file.close()
        let out = root.appendingPathComponent("out")
        let error = #expect(throws: ModKitError.self) { try deviceMovie(source, to: out) }
        #expect(error?.message == "文件超过 512 MB")
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }

    private func convert(_ bytes: Data, _ expected: JSON) throws -> Data {
        let out = root.appendingPathComponent("out")
        try bytes.writeFile(source)
        let result = try deviceMovie(source, to: out)
        #expect(try result.canonical() == expected.canonical())
        return try Data(contentsOf: out)
    }

    private func big(_ numbers: Int...) -> Data {
        Data.words(numbers.map { Int(UInt32($0).byteSwapped) })
    }

    private func chunk(_ tag: String, _ body: Data) -> Data {
        let head = Data(tag.utf8) + big(24 + body.count) + Data([0, 24]) + Data(count: 10)
        return head + big(2500, 0, 0) + body
    }

    private func vp9(codec: String = "VP90", first: UInt8 = 0x82, width: Int = 320,
                     denominator: Int = 1000, second: UInt64 = 20000) -> Data {
        let header = Data("DKIF".utf8) + Data([0, 0, 32, 0]) + Data(codec.utf8)
            + Data.words([width | 180 << 16, denominator, 1, 4, 0])
        func frame(_ at: UInt64, _ bytes: [UInt8]) -> Data {
            Data.words([bytes.count]) + withUnsafeBytes(of: at.littleEndian) { Data($0) } + Data(bytes)
        }
        var movie = chunk("CRID", Data()) + chunk("@SFV", header + frame(0, [first, 0x49, 0x83, 0x42]))
        movie += chunk("@SFV", frame(second, [0x86, 1]))
        movie += chunk("@SFV", frame(30000, [0x86, 2]))
        movie += chunk("@SFV", frame(30001, [0x86, 3]))
        return movie
    }

    private func h264(first: UInt8 = 0x65) -> Data {
        let start = Data([0, 0, 0, 1])
        let parameters = start + sps + start + Data([0x68, 0xce, 0x38, 0x80])
        var movie = chunk("CRID", Data()) + chunk("@SFV", parameters + start + Data([first, 0x88, 0x84, 0x20]))
        movie += chunk("@SFV", start + Data([0x41, 0x9a, 0x29]))
        movie += chunk("@SFV", start + Data([0x01, 0x9e, 0x45]))
        return movie
    }

    private func box(_ name: String, _ body: Data) -> Data {
        big(body.count + 8) + Data(name.utf8) + body
    }

    private func mp4(subtitles: Bool = false, object: UInt8 = 0x40, version: UInt8 = 0, offsets: Int? = nil) -> Data {
        func track(_ kind: String, _ entry: Data, _ times: Data = Data()) -> Data {
            let hdlr = box("hdlr", big(0, 0) + Data(kind.utf8))
            let mdhd = box("mdhd", big(0x0100_0000, 0, 0, 0, 0, 12800))
            let stbl = box("stbl", box("stsd", big(0, 1) + entry) + times)
            return box("trak", box("mdia", mdhd + hdlr + box("minf", stbl)))
        }
        let avcC = box("avcC", Data([1, 0x4d, 0, 0x1e, 255, 225, 0, 7]) + sps)
        var times = box("stts", big(0, 2, 2, 512, 1, 500))
        if let offsets { times += box("ctts", big(offsets, 0)) }
        var tracks = track("vide", box("avc1", Data(count: 78) + avcC), times)
        let esds = box("esds", Data([0, 0, 0, 0, 3, 0x80, 0x80, 7, 0, 1, 0, 4, 0x80, 1, object]))
        tracks += track("soun", box("mp4a", Data(count: 9) + Data([version]) + Data(count: 18) + esds))
        if subtitles { tracks += track("text", box("text", Data())) }
        return ftyp + box("moov", tracks)
    }
}
