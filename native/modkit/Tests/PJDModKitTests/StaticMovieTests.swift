import Foundation
import Testing
@testable import PJDModKit

struct StaticMovieTests {
    @Test func badArchive() throws {
        #expect(throws: ModKitError.self) { try Jacket(Data("bad".utf8)) }
    }

    @Test func failureDoesNotStage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cover = root.appendingPathComponent("bad"), out = root.appendingPathComponent("fixture")
        try Data("bad".utf8).writeFile(cover)
        #expect(throws: ModKitError.self) {
            try prepareMovie(cover, ogg: root.appendingPathComponent("x"), endTicks: 100, out: out, repeatStill: false)
        }
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }

    @Test func generatedFixture() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cover = root.appendingPathComponent("cover.farc"), ogg = root.appendingPathComponent("test.ogg")
        let out = root.appendingPathComponent("out"), movie = out.appendingPathComponent("movie.mp4")
        let red = Data.words(Array(repeating: 0xff0000ff, count: 64))
        let art = spriteData([("TEST",texture(8,8,2,red))], [("SONG_JK_TEST",rectangle(0,0,0,8,8,8,8))])
        try farcPack("test.bin", art).writeFile(cover)
        try sine.write(to: ogg)
        let result = try prepareMovie(cover, ogg: ogg, endTicks: 105000, out: out, repeatStill: false)
        #expect(try result["frames"].integer == 32)
        #expect(try verifyMedia(movie, ogg, 105000)["frames"].integer == 32)
        let original = try Data(contentsOf: movie)
        try Data("bad".utf8).write(to: cover)
        #expect(throws: ModKitError.self) {
            try prepareMovie(cover, ogg: ogg, endTicks: 105000, out: out, repeatStill: false)
        }
        #expect(try Data(contentsOf: movie) == original)
    }
}
