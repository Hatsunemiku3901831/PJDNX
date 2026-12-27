import Foundation
import Testing
@testable import PJDModKit

private let original = Data(("# keep\r\npv_010.bpm=120\r\npv_010.song_file_name=rom/sound/song/pv_010.ogg\r\n"
    + "pv_010.song_name=Ten\r\npv_010.song_name_en=Ten\r\npv_011.unknown=a=b\r\n").utf8)
private let alt: Properties = [
    ("another_song.length", "2"), ("another_song.0.name", "Ten"), ("another_song.0.name_en", "Ten"),
    ("another_song.1.name", "Ten reprise"), ("another_song.1.song_file_name", "rom/sound/song/pv_010_alt.ogg"),
]

struct PresetTests {
    @Test func droppedExtraAndModifiedData() throws {
        let rows = alt.map { (Data(("pv_010." + $0.0).utf8), Data($0.1.utf8)) }
        let combined = try extendPV(original, rows.map { $0.0 + Data([61]) + $0.1 + Data([10]) })
        try checkVoiceRows(combined, before: original, added: rows)
        let text = String(decoding: combined, as: UTF8.self)
        for damaged in [text.replacingOccurrences(of: "bpm=120", with: "bpm=121"),
                        text.replacingOccurrences(of: "length=2", with: "length=3"), text + "pv_010.another_song.length=2\n"] {
            #expect(throws: ModKitError.self) { try checkVoiceRows(Data(damaged.utf8), before: original, added: rows) }
        }
    }
}
