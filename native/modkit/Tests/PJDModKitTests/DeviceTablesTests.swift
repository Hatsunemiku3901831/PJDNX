import Foundation
import Testing
@testable import PJDModKit

struct DeviceTablesTests {
    private let objects = ObjectDB([
        ObjectSet(id: 4000, name: "PJDA", object: "pjda_obj.bin", texture: "pjda_tex.bin", archive: "pjda.farc"),
        ObjectSet(id: 4001, name: "PJDB", object: "pjdb_obj.bin", texture: "pjdb_tex.bin", archive: "pjda.farc"),
    ], [
        ObjectMesh(id: 1, set: 4000, name: "K1"),
        ObjectMesh(id: 2, set: 4000, name: "K2"),
        ObjectMesh(id: 1, set: 4001, name: "K1"),
    ])
    private let textures = [TextureRow(id: 90000, name: "PJD_90000"), TextureRow(id: 90001, name: "PJD_90001")]

    @Test func looseTable() throws {
        let input = "\u{feff}# c\r\n a = 1 = 2 \r\nno equals\r\na=3\r\n"
            + " name=\u{3000}甲\u{200b}乙\u{a0}\r\n=x\r\n\r\n"
        #expect(try looseProperties(Data(input.utf8)) == ["a": "3", "name": "甲\u{200b}乙", "": "x"])
    }

    @Test func numberedRecords() {
        let fields = ["cos.0.id": "1", "cos.10.item.0": "2", "cosx.1.id": "3", "cos.a.id": "4", "cos.length": "2"]
        #expect(propertyGroup(fields, "cos") == [0: ["id": "1"], 10: ["item.0": "2"]])
    }

    @Test func sortedTable() {
        let rows = (5...15).map { ["id": String($0)] }
        let table = propertyTable([("cos", "length", rows)])
        let lines = String(decoding: table, as: UTF8.self).split(separator: "\n")
        #expect(Array(lines.prefix(3)) == ["cos.0.id=5", "cos.1.id=6", "cos.10.id=15"])
        #expect(lines.last == "cos.length=11")
    }

    @Test func objectDatabase() throws {
        let bytes = objects.serialized()
        #expect(bytes.count == 224)
        #expect(try bytes.words(0, 5) == [2, 4001, 32, 3, 112])
        #expect(try bytes.words(32, 9) == [136, 4000, 141, 154, 167, 0, 0, 0, 0])
        #expect(try bytes.words(68, 9) == [177, 4001, 182, 195, 167, 0, 0, 0, 0])
        #expect(try bytes.word(116) == 208)
        #expect(try bytes.word(124) == 211)
        #expect(try bytes.word(132) == 208)
        #expect(try ObjectDB(bytes) == objects)
    }

    @Test func textureDatabase() throws {
        let bytes = textureDB(textures)
        #expect(bytes.count == 64)
        #expect(try bytes.words(0, 8) == [2, 16, 0, 0, 90000, 32, 90001, 42])
        #expect(try textureRows(bytes) == textures)
    }

    @Test func rejectsShortTables() {
        #expect(throws: ModKitError.self) { try ObjectDB(objects.serialized().prefix(40)) }
        #expect(throws: ModKitError.self) { try textureRows(textureDB(textures).prefix(40)) }
    }
}
