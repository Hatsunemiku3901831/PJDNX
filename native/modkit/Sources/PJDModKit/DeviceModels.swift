import Foundation

struct DeviceModel {
    let meshes: [(id: Int, name: String)], textures: [Int]
    let spots: [Int]
    private let data: Data

    func renumbered(_ ids: [Int: Int]) throws -> Data {
        var result = Data(data)
        for spot in spots {
            if let id = ids[try result.word(spot)] { result.put(spot, [id]) }
        }
        return result
    }
}

extension DeviceModel {
    init(_ data: Data) throws {
        let h = try data.words(0, 9)
        try require(h[0] == 0x05062500, "模型格式不认识")
        let count = h[1], nt = h[8]
        let objects = try data.part(h[3], 4 * count)
        let names = try data.part(h[5], 4 * count)
        let ids = try data.part(h[6], 4 * count)
        let table = try data.part(h[7], 4 * nt)
        textures = try table.words(0, nt)
        var spots = (0..<nt).map { h[7] + 4 * $0 }
        var meshes = [(Int, String)]()
        for i in 0..<count {
            let object = try objects.word(4 * i)
            meshes.append(try (ids.word(4 * i), data.text(names.word(4 * i))))
            let materials = try data.word(object + 0x20), start = try data.word(object + 0x24)
            for m in 0..<materials {
                for slot in 0..<8 {
                    let offset = object + start + 0x4b0 * m + 16 + 0x78 * slot + 8
                    _ = try data.word(offset)
                    spots.append(offset)
                }
            }
        }
        self.data = data
        self.meshes = meshes
        self.spots = spots
    }
}

struct DeviceMip {
    let width: Int, height: Int, format: Int, pixels: Data
}

struct DeviceTexture {
    let version: Int, levels: Int, faces: Int, flags: Int, mips: [DeviceMip]
}

struct DeviceTextures {
    let tail: Int, items: [DeviceTexture]

    var parts: [Data] {
        var result = [Data.words([0x03505854, items.count, tail])]
        var offset = 12 + 4 * items.count
        for item in items {
            result[0].append(.words([offset]))
            let info = item.levels | item.faces << 8 | item.flags << 16
            var header = [0x505854 | item.version << 24, item.mips.count, info]
            var start = 12 + 4 * item.mips.count
            for mip in item.mips {
                header.append(start)
                start += 24 + mip.pixels.count
            }
            offset += start
            result.append(.words(header))
            for (i, mip) in item.mips.enumerated() {
                result.append(.words([0x02505854, mip.width, mip.height, mip.format, i, mip.pixels.count]))
                result.append(mip.pixels)
            }
        }
        return result
    }

    var outlines: [TextureOutline] {
        items.map { item in
            TextureOutline(levels: item.levels, sizes: item.mips.map { ($0.width, $0.height, $0.pixels.count) })
        }
    }

    func dropping(_ cuts: [Int]) -> DeviceTextures {
        let reduced = zip(items, cuts).map { item, cut in
            let mips = item.mips.enumerated().compactMap { i, mip in i % item.levels >= cut ? mip : nil }
            return DeviceTexture(version: item.version, levels: item.levels - cut, faces: item.faces,
                                 flags: item.flags, mips: mips)
        }
        return DeviceTextures(tail: tail, items: reduced)
    }
}

extension DeviceTextures {
    init(_ data: Data) throws {
        try require(data.word(0) == 0x03505854, "贴图容器不认识")
        let count = try data.word(4)
        tail = try data.word(8)
        let offsets = try data.part(12, 4 * count)
        items = try offsets.words(0, count).map { offset in
            let magic = try data.word(offset)
            try require(magic == 0x04505854 || magic == 0x05505854, "贴图容器不认识")
            let n = try data.word(offset + 4), info = try data.word(offset + 8)
            let levels = info & 255, faces = info >> 8 & 255
            try require(levels > 0 && levels * faces == n, "贴图容器不认识")
            let table = try data.part(offset + 12, 4 * n)
            let mips = try table.words(0, n).map { relative in
                let pos = offset + relative
                try require(data.word(pos) == 0x02505854, "贴图容器不认识")
                let format = try data.word(pos + 12)
                try require([0, 1, 2, 3, 6, 8, 9, 10, 11, 15, 127].contains(format),
                            "贴图格式 \(format) 日版不支持")
                return try DeviceMip(width: data.word(pos + 4), height: data.word(pos + 8), format: format,
                                     pixels: data.part(pos + 24, data.word(pos + 20)))
            }
            return DeviceTexture(version: magic >> 24, levels: levels, faces: faces, flags: info >> 16, mips: mips)
        }
    }
}

struct TextureOutline {
    let levels: Int, sizes: [(width: Int, height: Int, bytes: Int)]
}

func shrink(_ groups: [[TextureOutline]], _ cuts: [[Int]]) -> [[Int]] {
    var result = cuts
    while true {
        let (_, after, candidates) = textureSizes(groups, result)
        guard after > 64 << 20, let top = candidates.map(\.edge).max(), top > 1024 else { return result }
        for item in candidates where item.edge == top {
            result[item.group][item.index] += 1
        }
    }
}

func shrinkNote(_ groups: [[TextureOutline]], _ cuts: [[Int]]) -> String? {
    let (before, after, _) = textureSizes(groups, cuts)
    return after < before ? "贴图已缩小：\(before >> 20) → \(after >> 20) MB" : nil
}

private func textureSizes(_ groups: [[TextureOutline]], _ cuts: [[Int]])
    -> (Int, Int, [(edge: Int, group: Int, index: Int)]) {
    var before = 0, after = 0, candidates = [(Int, Int, Int)]()
    for (g, group) in groups.enumerated() {
        for (i, item) in group.enumerated() {
            let cut = cuts[g][i]
            for (j, size) in item.sizes.enumerated() {
                before += size.bytes
                if j % item.levels >= cut { after += size.bytes }
                if j == cut && item.levels - cut > 1 {
                    candidates.append((max(size.width, size.height), g, i))
                }
            }
        }
    }
    return (before, after, candidates)
}
