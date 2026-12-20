import Foundation
import Testing
@testable import PJDModKit

struct PrimitiveTests {
    @Test func fingerprintValues() throws {
        let controls = String(String.UnicodeScalarView((0...31).map { Unicode.Scalar($0)! })) + "\u{7f}\u{2028}"
        let value: JSON = [
            "空": .array([[:], .array([])]),
            "かな": ["A": .bool(true), "a": .bool(false), "😀": .null],
            "引号": .string("\"\\/"), "控制": .string(controls),
            "数": .array([0, -1, 9007199254740993, Int.max, Int.min].map(JSON.int)),
        ]
        #expect(try fingerprint(value) == "aa129776db843f1ec62ee4782514a98b66f8c879a42df9d4ead2fa00393951c2")
    }

    @Test func floats() throws {
        let numbers = [1.0, 0.1, 1e-05, 0.0001, 1e15, 1e16, 1e21, 1e22, 123456789.123, 1.5e300,
                       5e-324, -0.0, 2.5, 0.30000000000000004]
        let expected = "[1.0,0.1,1e-05,0.0001,1000000000000000.0,1e+16,1e+21,1e+22,123456789.123,1.5e+300,5e-324,-0.0,2.5,0.30000000000000004]"
        #expect(try JSON.array(numbers.map(JSON.float)).canonical() == Data(expected.utf8))
    }

    @Test func strictJSON() throws {
        for (s, reason) in [(#"{"x":0,"x":1}"#, "input.json: duplicate JSON key x"),
                            ("NaN", "invalid JSON: NaN"), ("Infinity", "invalid JSON: Infinity")] {
            do {
                _ = try JSON.parse(Data(s.utf8), name: "input.json")
                Issue.record("accepted \(s)")
            } catch let error as ModKitError {
                #expect(error.message == reason)
            }
        }
    }

    @Test func relativePaths() throws {
        for path in ["a/b", "a\\b"] {
            #expect(try safeRelative(path) == "a/b")
            #expect(try checkedFile("root", path) == "root/a/b")
        }
        for (s, quoted) in [("../a", "'../a'"), ("a//b", "'a//b'"), ("a/./b", "'a/./b'"),
                            ("C:/a", "'C:/a'"), ("a/b:c", "'a/b:c'"), ("a\0b", "'a\\x00b'"), ("", "''")] {
            do {
                _ = try safeRelative(s)
                Issue.record("accepted \(s)")
            } catch let error as ModKitError {
                #expect(error.message == "unsafe relative path " + quoted)
            }
        }
    }

    @Test func links() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        try fm.createSymbolicLink(at: dir.appendingPathComponent("link"), withDestinationURL: dir)
        do {
            _ = try inventory(dir.path)
            Issue.record("accepted link")
        } catch let error as ModKitError {
            #expect(error.message == "symlink, junction or special file: \(dir.path)/link")
        }
    }

    @Test func archive() throws {
        let raw = Data("synthetic member".utf8)
        let encoded = try farcPack("sprite.bin", raw)
        #expect(encoded[35..<45] == Data([31, 139, 8, 0, 0, 0, 0, 0, 2, 10]))
        let (name, unpacked) = try farcUnpack(encoded)
        #expect(name == "sprite.bin")
        #expect(unpacked == raw)
        let bad = Data("FArC".utf8)
        #expect(repr(bad) == "b'FArC'")
        #expect(throws: ModKitError.self) { try farcUnpack(bad) }
    }

    @Test func config() throws {
        for (dll, expected) in [(#""demo.dll""#, #""demo.dll""#), (#"["demo.dll"]"#, #"["demo.dll"]"#)] {
            let input = "\u{feff}enabled=true\ndll=\(dll)\ninclude=[\".\"]\nname=\"中文\""
            let value = try toml(Data(input.utf8))
            let output = #"{"dll":\#(expected),"enabled":true,"include":["."],"name":"中文"}"#
            #expect(try value.canonical() == Data(output.utf8))
        }
    }
}
