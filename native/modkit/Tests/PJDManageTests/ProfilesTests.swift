import Foundation
@testable import PJDManage
@testable import PJDModKit
import Testing

@Test func oldProfiles() throws {
    let fm = FileManager.default, place = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: place) }
    let session = try #require(try Session(place: place))
    let host = Host(session.data), mods = host.home.mods
    let file = mods.appendingPathComponent("mods.json")
    let before = Data(#"{ "disabled":["b"],"order":["a","b"],"format":"pjdios-device-mods/1" }"#.utf8)
    try before.writeFile(file)
    let current: JSON = ["layer": .string("1"), "manifest": .string("abc"), "selection": .string("def")]
    try current.save(mods.appendingPathComponent("current").path)
    _ = try session.start(host: host)
    let profiles = try Profiles(home: host.home)
    #expect(profiles.name == "默认")
    #expect(try profiles.histories.first?.matches(current) == true)
    #expect(try Data(contentsOf: file) == before)
    #expect(!fm.fileExists(atPath: mods.deletingLastPathComponent().appendingPathComponent("manager.json").path))
}
