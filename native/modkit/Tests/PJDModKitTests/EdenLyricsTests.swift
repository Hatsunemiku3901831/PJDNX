import Foundation
import Testing
@testable import PJDModKit

final class EdenLyricsTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).writeFile(folder.appendingPathComponent(name + ".toml"))
    }

    @Test func languagePreference() throws {
        for name in ["12_cn", "12_jp", "12", "12-1_cn", "13_jp", "14_en2"] {
            try write(name, #"lyrics = [{time = 00:00:01, text = "\#(name)"}]"#)
        }
        try write("13_cn", "lyrics = [")
        let (songs, unread) = try edenLyrics(folder)
        #expect(songs.keys.sorted() == [12, 13])
        #expect(songs[12]?.map(\.text) == ["12_cn"])
        #expect(songs[13]?.map(\.text) == ["13_jp"])
        #expect(unread == ["13_cn"])
    }

    @Test func offsetOrderAndText() throws {
        try write("12_cn", #"""
        offset = 00:00:01.5
        lyrics = [
            {time = 00:01:01.0000059, text = "夜色\r\n月光\r雨\n风  \t"},
            {time = 00:00:02, text = "旧"},
            {time = 00:00:02, text = "新"},
            {time = 00:00:03.124994, text = ""},
        ]
        """#)
        let rows = try #require(edenLyrics(folder).songs[12])
        #expect(rows.map(\.tick) == [350000, 462499, 6250001])
        #expect(rows.map(\.text) == ["新", "", "夜色 月光 雨 风"])
    }

    @Test func lineAndFileLimits() throws {
        let long = String(repeating: "字", count: 85)
        try write("2_cn", #"lyrics = [{time = 00:00:00, text = "\#(long)x"}]"#)
        try write("3_cn", #"lyrics = [{time = 00:00:00, text = "\#(long)"}]"#)
        let rows = (0..<150).map { String(format: "{time = 00:00:00.%03d, text = \"%d\"}", $0, $0) }
        try write("10_jp", "lyrics = [" + rows.joined(separator: ",") + "]")
        try write("11_jp", "lyrics = [" + rows.prefix(149).joined(separator: ",") + "]")
        let (songs, unread) = try edenLyrics(folder)
        #expect(unread == ["10_jp", "2_cn"])
        #expect(songs[3]?.first?.text.utf8.count == 255)
        #expect(songs[11]?.count == 149)
    }

    @Test func replaceChartLyrics() throws {
        let original = Data.words([0x14050921, 1, 10, 25, 24, 8, 0xffffffff, 1, 30, 32, 0])
        let result = try lyricChart(original, [(5, 1), (10, 2), (15, 0), (35, 3)])
        #expect(result == Data.words([
            0x14050921, 1, 5, 24, 1, 0xffffffff, 1, 10, 25, 1, 10, 24, 2, 0xffffffff,
            1, 15, 24, 0, 0xffffffff, 1, 30, 32, 0,
        ]))
    }
}
