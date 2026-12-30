import Foundation
import PJDManage
import Testing

@Test func editKeyMap() throws {
    let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: place) }
    let file = place.appendingPathComponent("settings.json")
    var preferences = Preferences(app: "测试")
    var map = KeyMap(nil, defaults: ["L2": ["KeyZ"], "Circle": ["Semicolon"]])
    func check(_ json: String) throws {
        preferences.keys = map.custom
        try preferences.save(to: place)
        #expect(try Data(contentsOf: file) == Data(json.utf8))
    }

    #expect(map.owner(of: "KeyZ") == "L2")
    map.assign("KeyZ", to: "Circle")
    try check(#"{"keys":{"Circle":["Semicolon","KeyZ"]}}"#)
    map.assign("Semicolon", to: nil)
    try check(#"{"keys":{"Circle":["KeyZ"]}}"#)
    map.assign("F12", to: "Circle")
    // Same bindings as pjd_configure_keys in tests/keyboard/mac.m.
    try check(#"{"keys":{"Circle":["KeyZ","F12"]}}"#)
    preferences = try Preferences(app: "测试", place: place)
    #expect(!preferences.metalfx)
    preferences.metalfx = true
    try check(#"{"keys":{"Circle":["KeyZ","F12"]},"metalfx":true}"#)
    #expect(try Preferences(app: "测试", place: place) == preferences)
    preferences.metalfx = false
    try check(#"{"keys":{"Circle":["KeyZ","F12"]}}"#)
    #expect(preferences.gameHz == 120)
    #expect(preferences.stageHz == 120)
    preferences.stageHz = 60
    try check(#"{"keys":{"Circle":["KeyZ","F12"]},"stageHz":60}"#)
    #expect(try Preferences(app: "测试", place: place) == preferences)
    preferences.stageHz = 120
    try check(#"{"keys":{"Circle":["KeyZ","F12"]}}"#)
    map.reset()
    #expect(map.bindings == ["L2": ["KeyZ"], "Circle": ["Semicolon"]])
    try check("{}")

    map = KeyMap(nil, defaults: ["Up": ["KeyW", "UpArrow"]])
    map.assign("KeyW", to: nil)
    map.assign("KeyW", to: "Up")
    try check("{}")
    map.assign("KeyW", to: nil)
    map.assign("UpArrow", to: nil)
    try check(#"{"keys":{}}"#)
}

@Test func saveOverlay() throws {
    let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: place) }
    let file = place.appendingPathComponent("settings.json")
    var preferences = Preferences(app: "测试")
    #expect(!preferences.overlay)
    #expect(preferences.overlayItems == [.fps])
    preferences.overlay = true
    try preferences.save(to: place)
    #expect(try Data(contentsOf: file) == Data(#"{"overlay":true}"#.utf8))
    preferences.overlayItems = [.gpu, .memory]
    try preferences.save(to: place)
    #expect(try Data(contentsOf: file) == Data(#"{"overlay":true,"overlayItems":["memory","gpu"]}"#.utf8))
    #expect(try Preferences(app: "测试", place: place) == preferences)
}
