import Foundation
import Testing
@testable import PJDModKit

func modelData(_ objects: [(name: String, id: Int, materials: [[Int]])], textures: [Int]) -> Data {
    let n = objects.count
    let names = 64 + 4 * n, ids = names + 4 * n, tex = ids + 4 * n
    var data = Data(count: tex)
    data.put(0, [0x05062500, n, 0, 64, 0, names, ids, tex, textures.count])
    data.append(.words(textures))
    for (i, object) in objects.enumerated() {
        data.put(64 + 4 * i, [data.count])
        data.put(ids + 4 * i, [object.id])
        data.append(Data(count: 0x20))
        data.append(.words([object.materials.count, 0x28]))
        for material in object.materials {
            let start = data.count
            data.append(Data(repeating: 0xff, count: 0x4b0))
            for (slot, id) in material.enumerated() {
                data.put(start + 24 + 0x78 * slot, [id])
            }
        }
    }
    for (i, object) in objects.enumerated() {
        data.put(names + 4 * i, [data.count])
        data.append(contentsOf: object.name.utf8)
        data.append(0)
    }
    return data
}

func textureSet(_ blocks: [Data]) -> Data {
    var data = Data.words([0x03505854, blocks.count, 0x01010100 | blocks.count])
    data.append(Data(count: 4 * blocks.count))
    for (i, block) in blocks.enumerated() {
        data.put(12 + 4 * i, [data.count])
        data.append(block)
    }
    return data
}

let threeLevelTexture = Data.words([0x04505854, 3, 0x01010103, 24, 112, 152])
    + Data.words([0x02505854, 8, 8, 9, 0, 64]) + Data(repeating: 8, count: 64)
    + Data.words([0x02505854, 4, 4, 9, 1, 16]) + Data(repeating: 4, count: 16)
    + Data.words([0x02505854, 2, 2, 9, 2, 16]) + Data(repeating: 2, count: 16)

struct DeviceModelsTests {
    let model = modelData([("PJD_A", 3, [[500, 600]]), ("PJD_B", 7, [[500], [700]])], textures: [500, 600, 500])
    let m = 1048576

    var container: Data {
        var cube = Data.words([0x05505854, 12, 0x01010602] + (0..<12).map { 60 + 32 * $0 })
        for i in 0..<12 {
            let side = i % 2 == 0 ? 4 : 2
            cube.append(.words([0x02505854, side, side, 6, i, 8]))
            cube.append(Data(repeating: UInt8(i), count: 8))
        }
        return textureSet([threeLevelTexture, cube])
    }

    @Test func readsModel() throws {
        let parsed = try DeviceModel(model)
        #expect(parsed.meshes.map(\.id) == [3, 7])
        #expect(parsed.meshes.map(\.name) == ["PJD_A", "PJD_B"])
        #expect(parsed.textures == [500, 600, 500])
        #expect(parsed.spots.count == 27)
        var bad = model
        bad.put(0, [0])
        #expect { try DeviceModel(bad) } throws: { ($0 as? ModKitError)?.message == "模型格式不认识" }
        #expect(throws: ModKitError.self) { try DeviceModel(model.prefix(100)) }
    }

    @Test func renumbersEverySlot() throws {
        var expected = model
        for offset in [88, 96, 164, 1404] { expected.put(offset, [90000]) }
        expected.put(2604, [90001])
        for data in [model, (Data(count: 3) + model).dropFirst(3)] {
            #expect(try DeviceModel(data).renumbered([500: 90000, 700: 90001]) == expected)
        }
    }

    @Test func texturesRoundTrip() throws {
        let data = container
        #expect(data.count == 656)
        #expect(try data.words(0, 5) == [0x03505854, 2, 0x01010102, 20, 212])
        #expect(try data.words(20, 6) == [0x04505854, 3, 0x01010103, 24, 112, 152])
        #expect(try Data(DeviceTextures(data).parts.joined()) == data)
    }

    @Test func dropsLevels() throws {
        let result = try DeviceTextures(container).dropping([1, 1])
        #expect(result.parts.reduce(0) { $0 + $1.count } == 348)
        let first = result.items[0].mips, cube = result.items[1].mips
        #expect(first.map { [$0.width, $0.height] } == [[4, 4], [2, 2]])
        #expect(first.map(\.pixels) == [Data(repeating: 4, count: 16), Data(repeating: 2, count: 16)])
        #expect(cube.count == 6)
        #expect(cube.allSatisfy { $0.width == 2 && $0.height == 2 })
        #expect(cube.map(\.pixels) == [1, 3, 5, 7, 9, 11].map { Data(repeating: $0, count: 8) })
    }

    @Test func rejectsTextures() throws {
        var data = container
        for format in [15, 127] {
            data.put(56, [format])
            _ = try DeviceTextures(data)
        }
        data.put(56, [12])
        #expect { try DeviceTextures(data) } throws: {
            ($0 as? ModKitError)?.message == "贴图格式 12 日版不支持"
        }
        data = container
        data.put(28, [0x01010100])
        #expect { try DeviceTextures(data) } throws: { ($0 as? ModKitError)?.message == "贴图容器不认识" }
        #expect(throws: ModKitError.self) { try DeviceTextures(container.dropLast()) }
    }

    @Test func shrinksLargestFirst() {
        let a = TextureOutline(levels: 2, sizes: [(4096, 4096, 16 * m), (2048, 2048, 4 * m)])
        let b = TextureOutline(levels: 2, sizes: [(2048, 2048, 4 * m), (1024, 1024, m)])
        let groups = [[a, a, a, a], [b]]
        let cuts = shrink(groups, [[0, 0, 0, 0], [0]])
        #expect(cuts == [[1, 1, 1, 1], [0]])
        #expect(shrinkNote(groups, cuts) == "贴图已缩小：85 → 21 MB")
    }

    @Test func shrinkStops() {
        let small = TextureOutline(levels: 2, sizes: [(1024, 1024, 2 * m), (512, 512, m / 2)])
        let single = TextureOutline(levels: 1, sizes: [(4096, 4096, 16 * m)])
        for (item, count) in [(small, 40), (single, 5)] {
            let groups = [Array(repeating: item, count: count)], initial = [Array(repeating: 0, count: count)]
            let cuts = shrink(groups, initial)
            #expect(cuts == initial)
            #expect(shrinkNote(groups, cuts) == nil)
        }
        let big = TextureOutline(levels: 3, sizes: [(8192, 8192, 64 * m), (4096, 4096, 16 * m), (2048, 2048, 4 * m)])
        let cuts = shrink([[big, big]], [[1, 0]])
        #expect(cuts == [[1, 1]])
        #expect(shrinkNote([[big, big]], cuts) == "贴图已缩小：168 → 40 MB")
    }
}
