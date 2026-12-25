import Foundation
import Testing
@testable import PJDModKit

private func sceneHex(_ bytes: Data) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}

struct DeviceSceneTablesTests {
    @Test func stages() throws {
        var a = [Int32](repeating: 0, count: 28), b = a
        a[2] = 1
        a[3] = -1
        a[4] = .min
        b[2] = 2
        b[3] = 77
        var rows = [
            StageRow(name: "S1", auth: "C", collision: "c.bin", raw: a, effects: Data(repeating: 0x11, count: 96),
                     reflect: Data(0..<12), refract: Data(), uids: [7, 8]),
            StageRow(name: "S2", auth: "C", collision: nil, raw: b, effects: Data(repeating: 0x22, count: 96),
                     reflect: Data(), refract: Data(0..<8), uids: []),
        ]
        let bytes = stageTable(rows)
        // ref/tables.py: write_stages(rows).hex(), then read_stages for the five relocated fields.
        let expected = """
        020000002000000020010000e0010000f0010000000000000000000000000000100200001302000001000000ffffffff\
        000000800000000000000000000000000000000000000000000000000000000000000000000000000000000000000000\
        150200000000000000000000000100000000000000000000000000000000000000000000000000000000000000000000\
        1b02000013020000020000004d0000000000000000000000000000000000000000000000000000000000000000000000\
        00000000000000000000000000000000000000000000000000000000000000000c010000000000000000000000000000\
        00000000000000000000000000000000000102030405060708090a0b0001020304050607000000000000000000000000\
        111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111\
        111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111\
        222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222\
        222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222222\
        030000000100000000000000000000000000000000020000010000000c0200000700000008000000ffffffffffffffff\
        5331004300632e62696e005332000000
        """
        #expect(sceneHex(bytes) == expected)
        rows[0].raw[0] = 528
        rows[0].raw[1] = 531
        rows[0].raw[16] = 533
        rows[0].raw[19] = 256
        rows[1].raw[0] = 539
        rows[1].raw[1] = 531
        rows[1].raw[20] = 268
        #expect(try stageRows(bytes) == rows)
    }

    @Test func motions() throws {
        let db = MotionDB(groups: [
            MotionGroup(id: 7, name: "M", motions: [MotionRow(id: 10, name: "A"), MotionRow(id: 11, name: "B")]),
            MotionGroup(id: 8, name: "N", motions: [MotionRow(id: 20, name: "C")]),
        ], bones: ["B", "A"])
        let bytes = db.serialized()
        // ref/tables.py: write_motions(groups, ["B", "A"]).hex()
        let expected = """
        010000004000000080000000020000009000000002000000000000000000000000000000000000000000000000000000\
        00000000000000000000000000000000980000006000000002000000680000009e000000700000000100000074000000\
        9a0000009c0000000a0000000b000000a000000014000000000000000000000007000000080000000000000000000000\
        9c0000009a0000004d00410042004e0043000000000000000000000000000000
        """
        #expect(sceneHex(bytes) == expected)
        #expect(try MotionDB(bytes) == db)
    }

    @Test func auth() throws {
        let rows = [("X", 17, "C", 6), ("Y", 4, "D", 0)]
        let bytes = sceneUIDTable(categories: ["C", "D"], rows: rows)
        // ref/tables.py: write_auth(["C", "D"], rows).hex()
        let expected = """
        23413344415f5f5f5f5f5f5f5f5f5f0a2320646174652074696d652077617320656c696d696e617465642e0a63617465\
        676f72792e302e76616c75653d430a63617465676f72792e312e76616c75653d440a63617465676f72792e6c656e6774\
        683d320a7569642e302e63617465676f72793d430a7569642e302e6f72675f7569643d31370a7569642e302e73697a65\
        3d360a7569642e302e76616c75653d4120580a7569642e312e63617465676f72793d440a7569642e312e6f72675f7569\
        643d340a7569642e312e73697a653d300a7569642e312e76616c75653d4120590a7569642e6c656e6774683d320a7569\
        642e6d61783d31380a
        """
        #expect(sceneHex(bytes) == expected)
        let uids = try sceneUIDs(bytes)
        #expect(uids.count == 2)
        for (name, id, category, size) in rows {
            let uid = try #require(uids[name])
            #expect(uid.id == id)
            #expect(uid.category == category)
            #expect(uid.size == size)
        }
    }

    @Test func aets() throws {
        let db = AetDB(groups: [
            AetGroup(id: 3, name: "A", file: "a.bin", index: 0, sprites: 27),
            AetGroup(id: 4, name: "B", file: "b.bin", index: 1, sprites: 28),
        ], scenes: [AetScene(id: 10, name: "A", info: 1), AetScene(id: 11, name: "X", info: 0x10002)])
        let bytes = db.serialized()
        // ref/tables.py: write_aets(groups, scenes).hex()
        let expected = """
        020000002000000002000000500000000000000000000000000000000000000003000000680000006a00000000000000\
        1b000000040000007000000072000000010000001c00000000000000000000000a00000068000000010000000b000000\
        78000000020001004100612e62696e004200622e62696e005800000000000000
        """
        #expect(sceneHex(bytes) == expected)
        #expect(try AetDB(bytes) == db)
    }

    @Test func imageSpots() throws {
        var bytes = Data(count: 176)
        bytes.put(0, [16, 64, 0])
        bytes.put(56, [1, 112])
        bytes.put(104, [1, 132])
        bytes.put(124, [2, 152])
        bytes.put(144, [1, 168])
        bytes.put(152, [0, 11, 0, 12, 0, 13])
        // ref/tables.py: aet_spots(struct.pack("<44I", *words)) for these two scenes.
        let expected = """
        100000004000000000000000000000000000000000000000000000000000000000000000000000000000000000000000\
        000000000000000001000000700000000000000000000000000000000000000000000000000000000000000000000000\
        000000000000000001000000840000000000000000000000000000000200000098000000000000000000000000000000\
        01000000a8000000000000000b000000000000000c000000000000000d000000
        """
        #expect(sceneHex(bytes) == expected)
        let spots = try aetSpots(bytes)
        #expect(spots == [0x9c, 0xa4, 0xac])
        #expect(try spots.map { try bytes.word($0) } == [11, 12, 13])
    }

    @Test func sprites() throws {
        let groups = [SpriteGroup(9, "S", "s.bin", 0), SpriteGroup(10, "T", "t.bin", 1)]
        let db = SpriteDB(groups, [SpriteRow(13, "X", 0), SpriteRow(13, "X", 0x10001)])
        let bytes = try db.serialized()
        // ref/tables.py: write_sprdb(groups, rows).hex()
        let expected = """
        0200000010000000020000003000000009000000480000004a000000000000000a000000500000005200000001000000\
        0d00000058000000000000000d00000058000000010001005300732e62696e005400742e62696e005800
        """
        #expect(sceneHex(bytes) == expected)
        #expect(try spriteTable(bytes) == db)
    }

    @Test func singleMotion() throws {
        let bytes = Data.words([64, 68, 72, 76, 48, 52, 56, 60, 0, 0, 0, 0]) + Data(0..<32)
        // ref/tables.py: cut_motion(bytes, 1).hex()
        let expected = "2000000024000000280000002c00000000000000000000000000000000000000"
            + "000102030405060708090a0b0c0d0e0f"
        #expect(try sceneHex(cutMotion(bytes, index: 1)) == expected)
    }

    @Test func singleHead() throws {
        var bytes = Data(count: 196)
        bytes.put(0, [2, 32, 192])
        bytes.put(32, [3, 7, 8, 144])
        bytes.put(116, [96, 112])
        bytes.put(128, [0, 136, 0xffffffff, 0])
        bytes.put(144, [0x40, 0, 140, 0xffffffff, 0, 0])
        bytes.put(168, [0xface0123, 0x12345678, 32, 64])
        bytes.put(192, [0x12345678])
        // ref/tables.py: cut_head(bytes, 8, 2001, 8001).hex()
        let expected = """
        0200000020000000a00000000000000000000000000000000000000000000000d1070000411f0000411f000070000000\
        000000000000000000000000000000000000000000000000000000000000000000000000400000005000000000000000\
        0000000068000000ffffffff0000000040000000000000006c000000ffffffff00000000000000000000cefa78563412\
        2000000000000000000000000000000078563412
        """
        let result = try cutHead(bytes, motion: 8, group: 2001, number: 8001)
        #expect(sceneHex(result) == expected)
        #expect(try result.word(136) == 0xface0000)
    }

    @Test func headWithoutMotion() throws {
        var bytes = Data(count: 64)
        bytes.put(0, [1, 32])
        bytes.put(32, [3, 7, 8, 16, 16, 16])
        // ref/tables.py: cut_head(bytes, 9, 2001, 8001).hex()
        let expected = "0100000020000000000000000000000000000000000000000000000000000000"
            + "d1070000411f0000411f000020000000" + String(repeating: "0", count: 96)
        #expect(try sceneHex(cutHead(bytes, motion: 9, group: 2001, number: 8001)) == expected)
        #expect(try sceneHex(cutHead(bytes, motion: 6, group: 2001, number: 8001)) == expected)
    }
}
