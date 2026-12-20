import Foundation
import Testing
@testable import PJDModKit

struct DevicePresetTests {
    @Test func widePresetSprites() throws {
        let groups = [SpriteGroup(5, "A", "a.bin", 0), SpriteGroup(7, "B", "b.bin", 1)]
        let rows = [SpriteRow(11, "B_IMAGE", (1 << 16) | 3), SpriteRow(12, "B_TEXTURE", textureFlag | (1 << 16) | 2)]
        let encoded = try SpriteDB(groups, rows).wideSerialized()
        let decoded = try SpriteDB(encoded, wide: true)
        #expect(decoded.groups == groups)
        #expect(decoded.rows == [SpriteRow(11, "B_IMAGE", (1 << 15) | 3),
                                 SpriteRow(12, "B_TEXTURE", textureFlag | (1 << 15) | 2)])
        #expect(try decoded.serialized() == encoded)
    }
}
