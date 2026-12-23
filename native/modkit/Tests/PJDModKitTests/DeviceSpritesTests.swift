import Foundation
import Testing
@testable import PJDModKit

struct DeviceSpritesTests {
    let pixels = [1, 2, 3].map { Data(repeating: $0, count: 16) }
    let sprites = [
        ("A", rectangle(2, 0, 0, 2, 2, 4, 4)),
        ("B", rectangle(0, 2, 0, 2, 2, 4, 4)),
        ("C", rectangle(2, 0, 2, 2, 2, 4, 4)),
        ("D", rectangle(1, 2, 2, 2, 2, 4, 4)),
        ("C", rectangle(1, 0, 0, 4, 4, 4, 4))
    ]

    var atlas: Data {
        let textures = pixels.enumerated().map { ("T\($0.offset)", texture(4, 4, 9, $0.element)) }
        var data = spriteData(textures, sprites)
        for i in sprites.indices { data.put(264 + 8 * i, [i + 1, i + 101]) }
        return data
    }

    @Test func readsSpriteSet() throws {
        for data in [atlas, (Data(count: 7) + atlas).dropFirst(7)] {
            let result = try DeviceSprites(data)
            #expect(result.textures == ["T0", "T1", "T2"])
            #expect(result.names == ["A", "B", "C", "D", "C"])
            #expect(result.rows == sprites.map(\.1))
            #expect(result.modes == [[1, 101], [2, 102], [3, 103], [4, 104], [5, 105]].map(Data.words))
            #expect(result.images.items.map { $0.mips[0].pixels } == pixels)
        }
    }

    @Test func arrangesByName() throws {
        let original = try DeviceSprites(atlas)
        let result = try original.arranged(["C", "B"])
        #expect(result.textures == ["T0", "T2"])
        #expect(try result.rows.map { try $0.word(0) } == [1, 0])
        #expect(result.rows[0].dropFirst(4) == original.rows[2].dropFirst(4))
        #expect(result.rows[1].dropFirst(4) == original.rows[1].dropFirst(4))
        #expect(result.modes == [original.modes[2], original.modes[1]])
        #expect(result.images.tail == 0x01010102)
    }

    @Test func writesSpriteSet() throws {
        let arranged = try DeviceSprites(atlas).arranged(["C", "B"])
        let data = Data(arranged.parts.joined())
        #expect(data.count == 292)
        #expect(try data.words(0, 8) == [0, 160, 2, 2, 32, 112, 120, 128])
        #expect(try data.part(144, 10) == Data("T0\0T2\0C\0B\0".utf8))
        let again = try DeviceSprites(data)
        #expect(again.textures == arranged.textures && again.names == arranged.names)
        #expect(again.rows == arranged.rows && again.modes == arranged.modes)
        #expect(again.images.parts == arranged.images.parts)
    }

    @Test func keepsTwoLevels() throws {
        let textures = [("T0", threeLevelTexture), ("T1", texture(4, 4, 9, pixels[1]))]
        var data = spriteData(textures, [sprites[1], sprites[3]])
        data.put(128, [1, 101, 2, 102])
        let original = try DeviceSprites(data)
        let result = original.keepingTwoLevels()
        #expect(result.images.items.map(\.levels) == [2, 1])
        let kept = [Data(repeating: 8, count: 64), Data(repeating: 4, count: 16)]
        #expect(result.images.items[0].mips.map(\.pixels) == kept)
        #expect(result.images.items[1].mips.map(\.pixels) == [pixels[1]])
        #expect(result.textures == original.textures && result.names == original.names)
        #expect(result.rows == original.rows && result.modes == original.modes)
        #expect(result.images.tail == original.images.tail)
    }

    @Test func rejectsSpriteSets() throws {
        var bad = atlas
        bad.put(32, [3])
        #expect(throws: ModKitError.self) { try DeviceSprites(bad) }
        let chinese = spriteData([("T0", texture(4, 4, 9, pixels[0]))], [("甲", sprites[1].1)])
        #expect { try DeviceSprites(chinese) } throws: {
            ($0 as? ModKitError)?.message == "图片的名字不是英文"
        }
    }
}
