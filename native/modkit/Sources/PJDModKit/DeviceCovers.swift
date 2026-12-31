import CoreGraphics
import Foundation

/// The song's cover and tile, rewritten into the two archives the merge code accepts. pv is the original number.
func deviceArt(_ roots: [URL], pv: Int) throws -> (cover: Data, thumbs: Data, note: String) {
    let code = String(format: "%03d", pv)
    let file = try resolve(roots, "rom/2d/spr_sel_pv\(code).farc")
    guard let (cover, empty) = try? normalCover(file, code) else { throw ModKitError("封面图的格式不认识") }
    let packed = try? packedThumbnail(roots, code)
    if empty {
        guard let packed else { throw ModKitError("封面图的格式不认识") }
        let thumbs = try thumbnailArchive(packed, code)
        return (try enlargedCover(thumbs, code), thumbs, "封面是空的，用包里的小图放大补上了")
    }
    // Losing the tile is no reason to lose the song.
    let tile = try packed ?? paddedThumbnail(drawnThumbnail(Jacket(cover)))
    return (cover, try thumbnailArchive(tile, code), "")
}

private func spriteSet(_ file: URL) throws -> DeviceSprites {
    let archive = try DeviceArchive(Data(contentsOf: file, options: .alwaysMapped))
    try require(archive.names.count == 1, "\(file.lastPathComponent) 里应当只有一份图集")
    return try DeviceSprites(archive.data(0))
}

private let coverOrder = ["BG", "JK", "LOGO"]

private func normalCover(_ file: URL, _ code: String) throws -> (Data, Bool) {
    let set = try spriteSet(file)
    let extra = set.names.firstIndex(of: "IMAGE")
    let indices = set.names.indices.filter { $0 != extra }
    let kinds = indices.map { String(set.names[$0].dropFirst(5)).replacing(#/[0-9]+$/#, with: "") }
    try require(kinds.sorted() == coverOrder && set.images.items.count == 2, "cover layout")
    let picked = coverOrder.map { indices[kinds.firstIndex(of: $0)!] }
    var rows = picked.map { set.rows[$0] }
    let logo = try SpriteBounds(rows[2]), mip = set.images.items[logo.texture].mips[0]
    let zero = logo.width == 0 && logo.height == 0
    if zero || (logo.x == 2 && logo.y == 2 && logo.width == Double(mip.width) && logo.height == Double(mip.height)) {
        let rect = [0, 0, mip.width, mip.height].map { Int(Float($0).bitPattern) }
        rows[2] = Data.words([logo.texture, logo.unknown, 0, 0, 0, 0] + rect)
    }
    let cover = try coverArchive(code, set.images, rows, picked.map { set.modes[$0] })
    let art = try Artwork(cover)
    _ = try art.coverNames()
    if zero {
        let pixels = try art.decode("SONG_JK\(code)").2
        return (cover, stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 0 })
    }
    return (cover, false)
}

private func enlargedCover(_ thumbs: Data, _ code: String) throws -> Data {
    let pixels = try Artwork(thumbs).decode(code).2
    var page = Data()
    for y in (4..<60).reversed() {
        var row = Data()
        for x in 49..<105 {
            let start = (y * 128 + x) * 4
            for _ in 0..<9 { row.append(pixels[start..<(start + 4)]) }
        }
        for _ in 0..<9 { page.append(row) }
    }
    let jacket = DeviceMip(width: 504, height: 504, format: 2, pixels: page)
    let clear = DeviceMip(width: 4, height: 4, format: 2, pixels: Data(count: 64))
    let images = DeviceTextures(tail: 0x01010102, items: [jacket, clear].map {
        DeviceTexture(version: 4, levels: 1, faces: 1, flags: 0x0101, mips: [$0])
    })
    let blank = Data.words([1, 0, 0, 0, 0, 0] + [0, 0, 4, 4].map { Int(Float($0).bitPattern) })
    let center = Data.words([0, 0, 0, 0, 0, 0] + [1, 1, 502, 502].map { Int(Float($0).bitPattern) })
    return try coverArchive(code, images, [blank, center, blank], Array(repeating: .words([0, 14]), count: 3))
}

private func coverArchive(_ code: String, _ images: DeviceTextures, _ rows: [Data], _ modes: [Data]) throws -> Data {
    let art = try DeviceSprites(textures: ["MERGE_D5COMP_0", "MERGE_D5COMP_1"],
                                names: coverOrder.map { "SONG_\($0)\(code)" }, images: images,
                                rows: rows.map { try squared($0, images) }, modes: modes)
    return try farcPack("spr_sel_pv\(code).bin", Data(art.parts.joined()))
}

// Some packs store UVs a pixel or two off their rectangles, which Artwork.decode refuses.
private func squared(_ row: Data, _ images: DeviceTextures) throws -> Data {
    let bounds = try SpriteBounds(row), mip = images.items[bounds.texture].mips[0]
    var row = Data(row)
    row.put(8, bounds.normalized(bounds.x, bounds.y, mip.width, mip.height).map { Int(Float($0).bitPattern) })
    return row
}

private func packedThumbnail(_ roots: [URL], _ code: String) throws -> DeviceMip? {
    for root in roots {
        for name in try inventory(root.path) {
            let key = name.lowercased()
            guard key.hasPrefix("rom/2d/spr_sel_pvtmb"), key.hasSuffix(".farc") else { continue }
            let set = try spriteSet(root.appendingPathComponent(name))
            guard set.names.contains(code) else { continue }
            let one = try set.arranged([code])
            let row = try squared(one.rows[0], one.images), bounds = try SpriteBounds(row)
            guard bounds.width == 128 && bounds.height == 64 else { return nil }
            if one.images.items[0].mips[0].format == 9,
               let tile = try? cropTile(Data(one.images.parts.dropFirst().joined()), row),
               try tile.block.words(20, 2) == [132, 68] {
                return DeviceMip(width: 132, height: 68, format: 9, pixels: Data(tile.block.dropFirst(40)))
            }
            let fixed = DeviceSprites(textures: one.textures, names: one.names, images: one.images,
                                      rows: [row], modes: one.modes)
            let art = try Artwork(farcPack("tile.bin", Data(fixed.parts.joined())))
            return try paddedThumbnail(art.decode(code).2)
        }
    }
    return nil
}

// The game's own tiles are this slanted shape. Corners count from the top left.
private func drawnThumbnail(_ jacket: Jacket) throws -> Data {
    let rgb = CGColorSpaceCreateDeviceRGB()
    guard let provider = CGDataProvider(data: jacket.pixels as CFData),
          let image = CGImage(width: jacket.width, height: jacket.height, bitsPerComponent: 8, bitsPerPixel: 32,
                              bytesPerRow: 4 * jacket.width, space: rgb,
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
                              decode: nil, shouldInterpolate: true, intent: .defaultIntent),
          let canvas = CGContext(data: nil, width: 128, height: 64, bitsPerComponent: 8, bytesPerRow: 512, space: rgb,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw ModKitError("cannot draw thumbnail")
    }
    let corners = [(28.3, 1.3), (107.6, 1.3), (127.4, 61.3), (45.3, 61.3)]
    canvas.addLines(between: corners.map { CGPoint(x: $0.0, y: 64 - $0.1) })
    canvas.clip()
    canvas.interpolationQuality = .high
    let height = 100 * Double(jacket.height) / Double(jacket.width)
    canvas.draw(image, in: CGRect(x: 77.85 - 50, y: 64 - 31.3 - height / 2, width: 100, height: height))
    var pixels = Data(bytes: canvas.data!, count: 512 * 64)
    for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] != 0 {
        for c in i..<(i + 3) { pixels[c] = UInt8(min(255, Int(pixels[c]) * 255 / Int(pixels[i + 3]))) }
    }
    return pixels
}

// One sprite with two clear pixels around it, the shape cropTile and sheet expect. Texture rows run bottom up.
private func paddedThumbnail(_ tile: Data) throws -> DeviceMip {
    var page = Data(count: 132 * 68 * 4)
    for y in 0..<64 {
        let start = ((65 - y) * 132 + 2) * 4
        page.replaceSubrange(start..<(start + 512), with: try tile.part(512 * y, 512))
    }
    return DeviceMip(width: 132, height: 68, format: 2, pixels: page)
}

private func thumbnailArchive(_ mip: DeviceMip, _ code: String) throws -> Data {
    let texture = DeviceTexture(version: 4, levels: 1, faces: 1, flags: 0x0101, mips: [mip])
    let images = DeviceTextures(tail: 0x01010101, items: [texture])
    let bounds = [0, 0, 0, 0, 2, 2, 128, 64].map { Int(Float($0).bitPattern) }
    let set = try DeviceSprites(textures: ["MERGE_D5COMP_0"], names: [code], images: images,
                                rows: [squared(.words([0, 0] + bounds), images)], modes: [.words([0, 14])])
    return try farcPack("spr_sel_pvtmb.bin", Data(set.parts.joined()))
}
