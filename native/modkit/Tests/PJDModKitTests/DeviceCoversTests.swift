import Foundation
import Testing
@testable import PJDModKit

private let red: [UInt8] = [255, 0, 0, 255], blue: [UInt8] = [0, 0, 255, 255]

/// Rows run bottom up in a texture, so the lower half of the picture comes first.
private func halves(_ w: Int, _ h: Int) -> Data {
    Data((0..<(w * h)).flatMap { $0 < w * h / 2 ? blue : red })
}

struct DeviceCoversTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func put(_ name: String, _ data: Data) throws {
        try farcPack((name as NSString).lastPathComponent.replacingOccurrences(of: ".farc", with: ".bin"), data)
            .writeFile(root.appendingPathComponent(name))
    }

    private func cover(_ textures: Int = 2, extra: String? = nil, logo: Data? = nil,
                       jacketRect: Data? = nil, clear: Bool = false) throws {
        let jacket = texture(8, 8, 2, clear ? Data(count: 256) : halves(8, 8))
        let other = texture(4, 4, 9, Data(count: 16))
        let images = [("PV007_SH TEXTURE #0", jacket), ("PV007_SH TEXTURE #1", other)]
        let side = textures * 4
        let background = rectangle(textures - 1, 0, 0, 4, 4, 4, 4)
        var sprites = [
            ("SONG_LOGO12", logo ?? background),
            ("SONG_BG007", background),
            ("SONG_JK007", jacketRect ?? rectangle(0, 0, 0, side, side, side, side, bad: true)),
        ]
        if let extra { sprites.insert((extra, background), at: 0) }
        try put("rom/2d/spr_sel_pv007.farc", spriteData(images.suffix(textures), sprites))
    }

    private func pixel(_ image: Data, _ x: Int, _ y: Int) throws -> [UInt8] {
        try Array(image.part(4 * (y * 128 + x), 4))
    }

    @Test func rewritesCover() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try cover()
        let art = try Artwork(deviceArt([root], pv: 7).cover), names = try art.coverNames()
        #expect(names.0 == ["MERGE_D5COMP_0", "MERGE_D5COMP_1"])
        #expect(names.1 == ["SONG_BG007", "SONG_JK007", "SONG_LOGO007"])
        let upper = Data(Array(repeating: red, count: 32).joined())
        let lower = Data(Array(repeating: blue, count: 32).joined())
        #expect(try art.decode("SONG_JK007").2 == upper + lower)
    }

    @Test func ignoresOnlyImage() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try cover()
        let original = try deviceArt([root], pv: 7).cover
        try cover(extra: "IMAGE")
        #expect(try deviceArt([root], pv: 7).cover == original)
        try cover(extra: "SONG_EXTRA007")
        #expect(throws: ModKitError.self) { try deviceArt([root], pv: 7) }
    }

    @Test func repairsOnlyWholeLogos() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try cover()
        let original = try deviceArt([root], pv: 7).cover
        for logo in [rectangle(1, 0, 0, 0, 0, 4, 4), rectangle(1, 2, 2, 4, 4, 1024, 512, bad: true)] {
            try cover(logo: logo)
            let art = try deviceArt([root], pv: 7)
            #expect(art.note.isEmpty)
            #expect(art.cover == original)
            let bounds = try Artwork(art.cover).sprites[2].bounds
            #expect([bounds.x, bounds.y, bounds.width, bounds.height] == [0, 0, 4, 4])
            #expect(bounds.uv == [0, 0, 1, 1])
        }
        try cover(logo: rectangle(1, 2, 2, 3, 4, 4, 4))
        #expect(throws: ModKitError.self) { try deviceArt([root], pv: 7) }
        try cover(jacketRect: rectangle(0, 2, 2, 8, 8, 8, 8))
        #expect(throws: ModKitError.self) { try deviceArt([root], pv: 7) }
    }

    @Test func replacesClearJacketOnlyWithEmptyLogoAndPackedTile() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try cover(logo: rectangle(1, 0, 0, 0, 0, 4, 4), clear: true)
        let error = #expect(throws: ModKitError.self) { try deviceArt([root], pv: 7) }
        #expect(error?.message == "封面图的格式不认识")

        var pixels = Data(count: 128 * 64 * 4)
        pixels.put((59 * 128 + 49) * 4, [0xff0000ff])
        pixels.put((4 * 128 + 104) * 4, [0xffff0000])
        let tiles = spriteData([("A", texture(128, 64, 2, pixels))], [("007", rectangle(0, 0, 0, 128, 64, 128, 64))])
        try put("rom/2d/spr_sel_pvtmb.farc", tiles)
        let art = try deviceArt([root], pv: 7)
        #expect(art.note == "封面是空的，用包里的小图放大补上了")
        let (w, h, image) = try Artwork(art.cover).decode("SONG_JK007")
        #expect(w == 502 && h == 502)
        #expect(Array(image.prefix(4)) == red)
        #expect(Array(image.suffix(4)) == blue)

        try cover(clear: true)
        let kept = try deviceArt([root], pv: 7)
        #expect(kept.note.isEmpty)
        #expect(kept.thumbs == art.thumbs)
        let (width, height, jacket) = try Artwork(kept.cover).decode("SONG_JK007")
        #expect(width == 8 && height == 8 && jacket == Data(count: 256))
    }

    @Test func takesPackedThumbnail() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try cover()
        let tex = texture(4, 4, 9, Data(count: 16)), rect = rectangle(0, 0, 0, 4, 4, 4, 4)
        let tiles = spriteData([("A", tex), ("B", texture(128, 64, 2, halves(128, 64)))],
                               [("001", rect), ("007", rectangle(1, 0, 0, 128, 64, 128, 64))])
        try put("rom/2D/spr_sel_pvtmb_live.farc", tiles)
        let made = try deviceArt([root], pv: 7)
        var groups = (0..<3916).map { SpriteGroup($0 + 1, "SPR_TEST_\($0)", "s\($0).bin", $0) }
        groups[3915] = SpriteGroup(3916, "SPR_SEL_PVTMB", "spr_sel_pvtmb.bin", 3915)
        let rows = [SpriteRow(42, "SPR_TEST_1_A", 1 << 16)]
        let db = try SpriteDB(SpriteDB(groups, rows).serialized())
        let base = spriteData((0..<4).map { ("MERGE_D5COMP_\($0)", tex) }, (0..<258).map { ("old\($0)", rect) })
        let out = try appendArt(db, base, [(7, 900, made.cover, made.thumbs)], write: { _,_,_ in })
        let atlas = try #require(out.first { $0.0.hasSuffix("spr_sel_pvtmb.farc") }).1
        let (w, h, image) = try Artwork(atlas).decode("900")
        #expect(w == 128 && h == 64)
        for x in [0, 127] {
            #expect(try pixel(image, x, 0) == red)
            #expect(try pixel(image, x, 63) == blue)
        }
    }

    @Test func importsBC3Thumbnails() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try cover()
        let blocks = (0..<(34 * 17)).map { Data.words([65535, 0, $0 + 1, 0]) }
        let tex = texture(136, 68, 9, Data(blocks.joined()))
        for (x, format) in [(6, 9), (4, 2)] {
            let source = spriteData([("A", tex)], [("007", rectangle(0, x, 2, 128, 64, 136, 68))])
            try put("rom/2d/spr_sel_pvtmb.farc", source)
            let art = try Artwork(deviceArt([root], pv: 7).thumbs)
            let mip = art.textures[0].levels[0]
            #expect(mip.width == 132 && mip.height == 68 && mip.format == format)
            if x == 6 {
                let kept = blocks.indices.filter { $0 % 34 != 0 }.map { blocks[$0] }
                #expect(try art.data.part(mip.offset, mip.size) == Data(kept.joined()))
            }
            let original = try Artwork(farcPack("tile.bin", source)).decode("007").2
            #expect(try art.decode("007").2 == original)
        }
    }

    @Test func drawsMissingThumbnail() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try cover()
        let (_, _, image) = try Artwork(deviceArt([root], pv: 7).thumbs).decode("007")
        for (x, y) in [(28, 10), (113, 10), (40, 52), (127, 52), (64, 0), (64, 62)] {
            #expect(try pixel(image, x, y)[3] == 0, "\(x),\(y)")
        }
        for (x, y) in [(34, 10), (108, 10), (64, 4)] {
            #expect(try pixel(image, x, y) == red, "\(x),\(y)")
        }
        for (x, y) in [(46, 52), (122, 52), (80, 58)] {
            #expect(try pixel(image, x, y) == blue, "\(x),\(y)")
        }
    }

    @Test func refusesOtherCovers() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try cover(1)
        let error = #expect(throws: ModKitError.self) { try deviceArt([root], pv: 7) }
        #expect(error?.message == "封面图的格式不认识")
    }

    @Test func drawsOverOddThumbnail() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try cover()
        let drawn = try deviceArt([root], pv: 7).thumbs
        let tile = spriteData([("A", texture(4, 4, 9, Data(count: 16)))], [("007", rectangle(0, 0, 0, 4, 4, 4, 4))])
        try put("rom/2d/spr_sel_pvtmb.farc", tile)
        #expect(try deviceArt([root], pv: 7).thumbs == drawn)
    }
}
