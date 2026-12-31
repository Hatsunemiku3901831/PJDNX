import CoreGraphics
import Foundation

/// The song's cover and tile, rewritten into the two archives the merge code accepts. pv is the original number.
func deviceArt(_ roots: [URL], pv: Int) throws -> (cover: Data, thumbs: Data) {
    let code = String(format: "%03d", pv)
    let file = try resolve(roots, "rom/2d/spr_sel_pv\(code).farc")
    guard let cover = try? normalCover(file, code) else { throw ModKitError("封面图的格式不认识") }
    // Losing the tile is no reason to lose the song.
    let tile = try (try? packedThumbnail(roots, code)) ?? paddedThumbnail(drawnThumbnail(Jacket(cover)))
    return (cover, try thumbnailArchive(tile, code))
}

private func spriteSet(_ file: URL) throws -> DeviceSprites {
    let archive = try DeviceArchive(Data(contentsOf: file, options: .alwaysMapped))
    try require(archive.names.count == 1, "\(file.lastPathComponent) 里应当只有一份图集")
    return try DeviceSprites(archive.data(0))
}

private func normalCover(_ file: URL, _ code: String) throws -> Data {
    let set = try spriteSet(file), order = ["BG", "JK", "LOGO"]
    let kinds = set.names.map { String($0.dropFirst(5)).replacing(#/[0-9]+$/#, with: "") }
    try require(kinds.sorted() == order && set.images.items.count == 2, "cover layout")
    let picked = order.map { kinds.firstIndex(of: $0)! }
    let art = try DeviceSprites(textures: ["MERGE_D5COMP_0", "MERGE_D5COMP_1"],
                                names: order.map { "SONG_\($0)\(code)" }, images: set.images,
                                rows: picked.map { try squared(set.rows[$0], set.images) },
                                modes: picked.map { set.modes[$0] })
    let cover = try farcPack("spr_sel_pv\(code).bin", Data(art.parts.joined()))
    _ = try Artwork(cover).coverNames()
    return cover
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
