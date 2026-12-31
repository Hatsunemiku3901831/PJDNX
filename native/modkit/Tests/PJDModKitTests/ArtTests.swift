import Foundation
import Testing
@testable import PJDModKit

private func pixels(_ sample: [UInt8], _ count: Int) -> Data {
    Data(Array(repeating: sample, count: count).joined())
}

func rectangle(_ tex: Int, _ x: Int, _ y: Int, _ w: Int, _ h: Int,
                       _ tw: Int, _ th: Int, bad: Bool = false) -> Data {
    let values = [Float(x)/Float(tw), Float(y)/Float(th), bad ? 0.5 : Float(x+w)/Float(tw),
                  Float(y+h)/Float(th), Float(x), Float(y), Float(w), Float(h)]
    return Data.words([tex, 0] + values.map { Int($0.bitPattern) })
}

func texture(_ w: Int, _ h: Int, _ fmt: Int, _ payload: Data) -> Data {
    Data.words([0x04505854,1,0x01010101,16,0x02505854,w,h,fmt,0,payload.count]) + payload
}

func spriteData(_ textures: [(String,Data)], _ sprites: [(String,Data)]) -> Data {
    let nt = textures.count, ns = sprites.count
    let tn = 32 + ns*40, sn = tn + nt*4, mode = sn + ns*4
    var b = Data(count: mode + ns*8)
    for (i, sprite) in sprites.enumerated() {
        b.replaceSubrange((32+40*i)..<(72+40*i), with: sprite.1)
    }
    for (offset, rows) in [(tn,textures),(sn,sprites)] {
        for (i,row) in rows.enumerated() {
            b.put(offset+4*i,[b.count])
            b.append(contentsOf: row.0.utf8)
            b.append(0)
        }
    }
    b.align4()
    let txp = b.count
    b.put(0,[0,txp,nt,ns,32,tn,sn,mode])
    b.append(Data.words([0x03505854,nt,0x01010100|nt]))
    b.append(Data(count: nt*4))
    for (i,entry) in textures.enumerated() {
        b.put(txp+12+4*i,[b.count-txp])
        b.append(entry.1)
    }
    return b
}

private func fixture(_ format: Int = 6, badUV: Bool = false) throws -> Data {
    var block = Data.words([0x001ff800, 0])
    if format == 9 { block = Data.words([65535, 0]) + block }
    if format == 2 { block = pixels([255,48,17,128],8) + pixels([13,97,252,212],8) }
    let payload = spriteData([("TEX",texture(4,4,format,block))],
                             [("SONG_JK001",rectangle(0,0,0,4,4,4,4,bad:badUV))])
    return try farcPack("fake.bin", payload)
}

struct ArtTests {
    @Test func rgba8PreservesAlphaAndFlipsRows() throws {
        let (w,h,p) = try Artwork(fixture(2)).decode("SONG_JK001")
        #expect(w == 4 && h == 4)
        #expect(p == pixels([13,97,252,212],8) + pixels([255,48,17,128],8))
    }

    @Test func dxt1AndDxt5() throws {
        for fmt in [6,9] {
            let a = try Artwork(fixture(fmt))
            #expect(a.textures[0].levels[0].format == fmt)
            let (w,h,p) = try a.decode("SONG_JK001")
            #expect(w == 4 && h == 4)
            #expect(p == pixels([255,0,0,255],16))
        }
    }

    @Test func opaqueDxt1Black() throws {
        var (name, raw) = try farcUnpack(fixture())
        raw.replaceSubrange((raw.count-8)..<raw.count, with: Data.words([0xffff0000,0xffffffff]))
        let (_,_,p) = try Artwork(farcPack(name, raw)).decode("SONG_JK001")
        #expect(p == pixels([0,0,0,255],16))
    }

    @Test func dxt1AlphaIsRejected() throws {
        #expect(throws: ModKitError.self) { try Artwork(fixture(7)) }
    }

    @Test func uvMismatchRefusesDecode() throws {
        let a = try Artwork(fixture(badUV:true))
        #expect(!a.sprites[0].matches)
        #expect(throws: ModKitError.self) { try a.decode("SONG_JK001") }
    }

    @Test func badData() throws {
        #expect(throws: ModKitError.self) { try Artwork(Data("invalid".utf8)) }
        #expect(throws: ModKitError.self) { try Artwork(fixture(8)) }
        var (name, raw) = try farcUnpack(fixture())
        raw.put(raw.count - 12, [15])
        #expect(throws: ModKitError.self) { try Artwork(farcPack(name, raw)) }
    }

    @Test func groupWidthBoundary() throws {
        let rows = [SpriteRow(1,"last",textureFlag | (4095 << 16) | 8)]
        #expect(try wideRows(rows)[0].info == (textureFlag | (4095 << 15) | 8))
        let groups = (0..<4097).map { SpriteGroup($0+1,"SPR_TEST_\($0)","s\($0).bin",$0) }
        let wide = [SpriteRow(1,"next",textureFlag | (4096 << 15) | 9)]
        let db = SpriteDB(groups,wide)
        #expect(try SpriteDB(db.serialized(), wide:true) == db)
    }

    @Test func dbRoundtrip() throws {
        let db = SpriteDB([SpriteGroup(1,"SPR_A","spr_a.bin",0)],
                          [SpriteRow(10,"SPR_A_B",0), SpriteRow(11,"SPRTEX_A_T",0x10000000)])
        #expect(try SpriteDB(db.serialized()) == db)
    }

    @Test func dxtCropBlockCopy() throws {
        let payload = Data(0...255)
        let (cropped, rect) = try cropTile(texture(16,16,9,payload), rectangle(0,2,2,8,8,16,16))
        #expect(try cropped.words(20,2) == [12,12])
        #expect(cropped.dropFirst(40) == payload[64..<112] + payload[128..<176] + payload[192..<240])
        let b = try SpriteBounds(rect)
        #expect([b.x,b.y,b.width,b.height] == [2,2,8,8])
    }

    @Test func thumbnailHashes() throws {
        let hashes = [
            "37beaabf761bac065e589ac7c71a00fc933fa605120d7580743bc7e87a0c7d89",
            "2b7546ead414f28410d604383faa9f76f9dbcb962de4644b2faf10ac1675958b",
        ]
        let rect = rectangle(0, 2, 2, 128, 64, 132, 68)
        for (i, hash) in hashes.enumerated() {
            var rgba = [UInt8]()
            for y in 0..<68 {
                for x in 0..<132 {
                    let edge = x < 2 || x >= 130 || y < 2 || y >= 66
                    let blue = i == 0 ? (x+y)*255/198 : 128
                    let alpha = i == 0 ? 255 : (edge ? 0 : x*8%256)
                    rgba += [UInt8(x*255/131), UInt8(y*255/67), UInt8(blue), UInt8(alpha)]
                }
            }
            let (page, rects) = try sheet([(texture(132, 68, 2, Data(rgba)), rect)], 0)
            let blocks = try cropTile(page, rects[0]).block.dropFirst(40)
            #expect(blocks.count == 8976)
            #expect(sha256(blocks) == hash)
        }
    }

    @Test func mixedThumbnails() throws {
        let old = texture(4, 4, 9, Data(count: 16))
        let base = try Atlas(spriteData([("MERGE_D5COMP_0", old)], [("001", rectangle(0, 0, 0, 4, 4, 4, 4))]))
        let rect = rectangle(0, 2, 2, 128, 64, 132, 68)
        let colors: [[UInt8]] = [[255, 0, 0, 255], [0, 255, 0, 255]]
        let rgba = colors.map { texture(132, 68, 2, pixels($0, 132*68)) }
        let visible = colors.map { pixels($0, 128*64) }
        var sources = [Data: Data](), additions = [(Int, Int, Data)]()
        for i in 0..<230 {
            let key = Data([UInt8(i)])
            let tex = i % 2 == 0 ? rgba[i/2 % 2] : texture(132, 68, 9, Data(repeating: UInt8(i), count: 8976))
            sources[key] = spriteData([("TEX", tex)], [("123", rect)])
            additions.append((123, 900+i, key))
        }
        let raw = try base.adding(additions, sources: sources, shape: [1, 1])
        #expect(try base.adding(additions, sources: sources, shape: [1, 1]) == raw)
        let atlas = try Atlas(raw)
        #expect(try atlas.blocks.dropFirst().map { try $0.words(20, 3) } == [[2048, 1024, 9], [512, 256, 9]])
        #expect(atlas.sprites == ["001"] + (900..<1130).map { String($0) })
        let art = try Artwork(farcPack("spr_sel_pvtmb.bin", raw))
        for i in 0..<230 {
            let (tile, _) = try atlas.tile(900+i)
            #expect(try tile.rect.word(0) == (i < 225 ? 1 : 2))
            if i % 2 == 0 {
                #expect(try art.decode(String(900+i)).2 == visible[i/2 % 2])
            } else {
                let copied = try cropTile(tile.block, tile.rect)
                #expect(copied.block.dropFirst(40) == Data(repeating: UInt8(i), count: 8976))
            }
        }
    }

    @Test func archiveRoundtrip() throws {
        let data = pixels(Array("synthetic asset".utf8),100)
        let (name, member) = try farcUnpack(farcPack("spr_sel_pv123.bin",data))
        #expect(name == "spr_sel_pv123.bin" && member == data)
        #expect(throws: ModKitError.self) { try farcUnpack(Data("FArC".utf8)) }
    }

    @Test func renameArchiveMember() throws {
        let source = Data("test archive member".utf8)
        let direct = try farcPack("longer.bin", source)
        #expect(try farcRename(farcPack("a.bin", source), to: "longer.bin") == direct)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try writeArchive([("a.bin", [source])], to: file, compressed: true)
        let original = try Data(contentsOf: file)
        let renamed = try farcRename(original, to: "longer.bin")
        let (name, raw) = try farcUnpack(renamed)
        #expect(name == "longer.bin" && raw == source)
        #expect(renamed.dropFirst(35) == original.dropFirst(30))
    }

    @Test func mergePreservesAllAndRejectsDuplicate() throws {
        var groups = (0..<3916).map { SpriteGroup($0+1,"SPR_TEST_\($0)","s\($0).bin",$0) }
        groups[3915] = SpriteGroup(3916,"SPR_SEL_PVTMB","spr_sel_pvtmb.bin",3915)
        let rows = [SpriteRow(42,"SPR_TEST_1_A",1 << 16)]
        let db = try SpriteDB(SpriteDB(groups,rows).serialized())
        let tex = texture(4,4,9,Data(count:16))
        let rect = rectangle(0,0,0,4,4,4,4)
        let base = spriteData((0..<4).map { ("MERGE_D5COMP_\($0)",tex) }, (0..<258).map { ("old\($0)",rect) })
        let fake = spriteData([("MERGE_D5COMP_0",tex),("MERGE_D5COMP_1",tex)],
                              ["BG","JK","LOGO"].map { ("SONG_\($0)001",rect) })
        let source = spriteData([("TEX",texture(132,68,9,Data(count:132*68)))],
                                [("123",rectangle(0,2,2,128,64,132,68))])
        let item: CoverInput = (123,900,try farcPack("spr_sel_pv123.bin",fake),try farcPack("spr_sel_pvtmb.bin",source))
        var covers = [(String,Data)]()
        let tables = try appendArt(db, base, [item], write: { _, path, make in covers.append((path, try make())) })
        let out = Dictionary(uniqueKeysWithValues: tables + covers)
        let result = try SpriteDB(out["rom_switch/rom/2d/spr_db.bin"]!, wide: true)
        #expect(result.groups.starts(with: groups))
        #expect(try result.rows.starts(with: wideRows(rows)))
        #expect(result.rows[result.rows.count-3].name == "SPR_SEL_PV900_SONG_LOGO900")
        #expect(result.rows.last?.name == "SPR_SEL_PVTMB_900")
        #expect(try farcUnpack(out["rom_switch/rom/2d/spr_sel_pv900.farc"]!).1 == fake)
        #expect(throws: ModKitError.self) { try appendArt(db, base, [item,item], write: { _,_,_ in }) }
    }

    @Test func bc3SheetBlockPosition() throws {
        let rect = Data.words([1,0] + [Float(0),0,1,1,2,2,128,64].map { Int($0.bitPattern) })
        let tiles: [Tile] = (0..<83).map { (texture(132,68,9,Data(repeating:UInt8($0+1),count:132*68)),rect) }
        let (page, rects) = try sheet(tiles,4)
        #expect(try page.words(20,2) == [2048,1024])
        for (i,r) in rects.enumerated() {
            let b = try SpriteBounds(r)
            #expect(b.texture == 4)
            #expect([b.uv[0]*2048,b.uv[1]*1024,b.uv[2]*2048,b.uv[3]*1024] == [b.x,b.y,b.x+b.width,b.y+b.height])
            for j in 0..<17 {
                let off = 40 + (((1024 - (Int(b.y)-2) - 68)/4 + j)*2048 + Int(b.x)-2)*4
                #expect(page[off..<(off+528)] == Data(repeating:UInt8(i+1),count:528))
            }
        }
        #expect(throws: ModKitError.self) { try sheet(tiles + tiles + tiles,4) }
    }
}
