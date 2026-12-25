import Foundation
import Testing
@testable import PJDModKit

struct EdenRulesTests {
    private let first = Data.words([302121504, 1, 1000, 25, 1, 2000, 58, 1500, 6, 0, 240000, 96000, 0, 300000, 500, 2,
                                    1, 5000, 26, 1, 1, 1, 9000, 32, 0])
    private let changed = Data.words([302121504, 1, 1000, 25, 1, 2001, 58, 1500, 6, 0, 240000, 96000, 0, 300000, 500, 2,
                                      1, 5000, 26, 1, 1, 1, 9000, 32, 0])

    @Test func fingerprintsJudgedCommandsAndTimes() throws {
        let second = Data.words([302121504, 1, 1000, 25, 1, 1500, 24, 1, 0xffffffff, 1, 2000, 67, 1, 58, 1500,
                                 6, 0, 240000, 96000, 0, 300000, 500, 2, 1, 3000, 1, 2500, 1, 5000, 26, 1, 1,
                                 1, 9000, 32, 0])
        #expect(try chartFingerprint(first) == "7d211cdde8942e42")
        #expect(try chartFingerprint(second) == "7d211cdde8942e42")
        #expect(try chartFingerprint(changed) == "e412689679911423")
    }

    @Test func matchesOriginalNumberAndAnyChart() throws {
        let table = [901: [EdenChart(id: "test-901", notes: "7d211cdde8942e42", revision: "-"),
                           EdenChart(id: "test-901", notes: "0123456789abcdef", revision: "-")]]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try first.writeFile(folder.appendingPathComponent("rom/script/pv_102_normal.dsc"))
        try changed.writeFile(folder.appendingPathComponent("rom/script/pv_901_easy.dsc"))
        let files = try DevicePackFiles(folder, config: [:], roots: [folder])
        func song(_ pv: Int, _ path: String) -> DMLSong {
            let fields = ["difficulty.easy.0.script_file_name": "rom/script/pv_901_easy.dsc",
                          "difficulty.hard.0.script_file_name": path]
            return DMLSong(pid: "pack-\(pv)", pv: pv, song: fields, config: [:], roots: [folder],
                           sourceHash: "", fragment: Data(), keys: Array(fields.keys))
        }
        let matching = "ROM/script/pv_102_Normal.dsc"
        #expect(edenID(song(901, matching), files, table: table) == "test-901")
        #expect(edenID(song(901, "script/pv_901_easy.dsc"), files, table: table) == nil)
        #expect(edenID(song(902, matching), files, table: table) == nil)
    }
}
