import Foundation

struct DeviceSprites {
    let textures: [String], names: [String], images: DeviceTextures
    let rows: [Data], modes: [Data]

    var parts: [Data] {
        let nt = textures.count, ns = names.count
        let tn = 32 + 40 * ns, sn = tn + 4 * nt, sm = sn + 4 * ns
        var data = Data(count: 32)
        for row in rows { data.append(row) }
        var start = sm + 8 * ns
        for name in textures + names {
            data.append(.words([start]))
            start += name.utf8.count + 1
        }
        for mode in modes { data.append(mode) }
        for name in textures + names {
            data.append(contentsOf: name.utf8)
            data.append(0)
        }
        while data.count % 16 != 0 { data.append(0) }
        data.put(0, [0, data.count, nt, ns, 32, tn, sn, sm])
        return [data] + images.parts
    }

    func arranged(_ want: [String]) throws -> DeviceSprites {
        let first = Dictionary(zip(names.map { Data($0.utf8) }, names.indices), uniquingKeysWith: { a, _ in a })
        let selected = want.map { first[Data($0.utf8)]! }
        let used = try selected.map { try rows[$0].word(0) }
        let kept = Set(used).sorted()
        let indices = Dictionary(zip(kept, kept.indices), uniquingKeysWith: { a, _ in a })
        let updated = zip(selected, used).map { i, texture in
            var row = Data(rows[i])
            row.put(0, [indices[texture]!])
            return row
        }
        let tail = (images.tail - images.items.count + kept.count) & 0xffffffff
        let subset = DeviceTextures(tail: tail, items: kept.map { images.items[$0] })
        return DeviceSprites(textures: kept.map { textures[$0] }, names: want, images: subset,
                             rows: updated, modes: selected.map { modes[$0] })
    }

    func keepingTwoLevels() -> DeviceSprites {
        let items = images.items.map { item in
            let mips = item.mips.enumerated().compactMap { i, mip in i % item.levels < 2 ? mip : nil }
            return DeviceTexture(version: item.version, levels: min(2, item.levels), faces: item.faces,
                                 flags: item.flags, mips: mips)
        }
        let preview = DeviceTextures(tail: images.tail, items: items)
        return DeviceSprites(textures: textures, names: names, images: preview, rows: rows, modes: modes)
    }
}

extension DeviceSprites {
    init(_ data: Data) throws {
        let h = try data.words(0, 8)
        let nt = h[2], ns = h[3]
        let sprites = try data.part(h[4], 40 * ns)
        let tn = try data.part(h[5], 4 * nt)
        let sn = try data.part(h[6], 4 * ns)
        let sm = try data.part(h[7], 8 * ns)
        textures = try tn.words(0, nt).map { try data.text($0) }
        names = try sn.words(0, ns).map { try data.text($0) }
        try require((textures + names).allSatisfy { $0.utf8.allSatisfy { $0 < 128 } }, "图片的名字不是英文")
        images = try DeviceTextures(data.part(h[1], data.count - h[1]))
        rows = try (0..<ns).map { try sprites.part(40 * $0, 40) }
        modes = try (0..<ns).map { try sm.part(8 * $0, 8) }
        for row in rows {
            let index = try row.word(0)
            try require(index < nt && index < images.items.count, "out-of-bounds texture index")
        }
    }
}
