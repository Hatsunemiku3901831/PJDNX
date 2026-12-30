import Foundation

package struct Atlas {
    package let data: Data
    package let nt: Int, ns: Int, rect: Int, tn: Int, sn: Int, mode: Int, txp: Int
    package let blocks: [Data], textures: [String], sprites: [String]

    package init(_ bytes: Data) throws {
        try require(bytes.count >= 32, "short atlas")
        let h = try bytes.words(0, 8)
        data = bytes
        (txp, nt, ns, rect, tn, sn, mode) = (h[1], h[2], h[3], h[4], h[5], h[6], h[7])
        try require(h[0] == 0 && (1...255).contains(nt) && ns <= 65535 && rect + ns*40 <= bytes.count &&
                    tn + nt*4 <= bytes.count && sn + ns*4 <= bytes.count && mode + ns*8 <= bytes.count, "invalid atlas tables")
        try require(txp + 12 + nt*4 <= bytes.count && bytes.word(txp) == 0x03505854 &&
                    bytes.word(txp+4) == nt, "invalid atlas TXP")
        let offsets = try bytes.words(txp+12, nt)
        try require(offsets == Set(offsets).sorted() && offsets[0] >= 12+4*nt, "invalid atlas texture offsets")
        var blocks = [Data]()
        for (i, off) in offsets.enumerated() {
            let start = txp+off, end = i+1 < nt ? txp+offsets[i+1] : bytes.count
            try require(start+16 <= end && end <= bytes.count, "invalid texture block")
            try require([0x04505854,0x05505854].contains(bytes.word(start)), "unsupported texture")
            let levels = try bytes.word(start+4)
            try require((1...32).contains(levels) && start+12+levels*4 <= end, "invalid mip table")
            for position in try bytes.words(start+12, levels) {
                let pos = start+position
                try require(pos+24 <= end, "bad mip offset")
                let m = try bytes.words(pos, 6)
                try require(m[0] == 0x02505854 && [2,9].contains(m[3]) && m[1] > 0 && m[2] > 0 &&
                            pos+24+m[5] <= end, "unsupported mip")
            }
            blocks.append(bytes.subdata(in: start..<end))
        }
        self.blocks = blocks
        textures = try bytes.words(tn, nt).map { try bytes.ascii($0) }
        sprites = try bytes.words(sn, ns).map { try bytes.ascii($0) }
    }

    func tile(_ source: Int) throws -> (Tile, Data) {
        let key = String(format: "%03d", source)
        let matches = sprites.indices.filter { sprites[$0] == key }
        try require(matches.count == 1, "source thumbnail missing or ambiguous")
        let i = matches[0]
        let bounds = data.subdata(in: (rect+40*i)..<(rect+40*(i+1)))
        let tex = try bounds.word(0)
        try require(tex < nt, "thumbnail texture index invalid")
        return ((blocks[tex], bounds), data.subdata(in: (mode+8*i)..<(mode+8*(i+1))))
    }

    func adding(_ additions: [(Int, Int, Data)], sources: [Data: Data], shape: [Int]) throws -> Data {
        try require([nt,ns] == shape && textures == (0..<nt).map { "MERGE_D5COMP_\($0)" },
                    "spr_sel_pvtmb.bin 母版图集不符，应为 \(shape[0]) 页、\(shape[1]) 张小图")
        var tiles = [Tile](), names = [String](), modes = Data()
        var used = Set(sprites), cache = [Data: Atlas]()
        for (source, target, thumbnail) in additions {
            if cache[thumbnail] == nil { cache[thumbnail] = try Atlas(sources[thumbnail]!) }
            let atlas = cache[thumbnail]!
            let label = String(format: "%03d", target)
            let (tile, attributes) = try atlas.tile(source)
            try require(used.insert(label).inserted, "target thumbnail exists")
            tiles.append(try cropTile(tile.block, tile.rect))
            modes.append(attributes)
            names.append(label)
        }
        var formats = [Int](), groups = [Int: [Int]]()
        for (i, tile) in tiles.enumerated() {
            let format = try tile.block.word(28)
            if groups[format] == nil { formats.append(format) }
            groups[format, default: []].append(i)
        }
        var pages = blocks, rectangles = [Data](repeating: Data(), count: tiles.count)
        for fmt in formats {
            let indices = groups[fmt]!
            for start in stride(from: 0, to: indices.count, by: tilesPerPage) {
                let ids = indices[start...].prefix(tilesPerPage)
                let (page, rects) = try sheet(ids.map { tiles[$0] }, pages.count)
                pages.append(page)
                for (index, r) in zip(ids, rects) { rectangles[index] = r }
            }
        }
        return try rebuild(pages, rectangles, names, modes)
    }

    private func rebuild(_ pages: [Data], _ rects: [Data], _ names: [String], _ modes: Data) throws -> Data {
        var out = Data(data.prefix(txp))
        func add(_ b: Data) -> Int {
            out.align4()
            let pos = out.count
            out.append(b)
            return pos
        }
        let nameOffsets = names.map { add(Data(($0 + "\0").utf8)) }
        let textureOffsets = (nt..<pages.count).map { add(Data("MERGE_D5COMP_\($0)\0".utf8)) }
        let oldRect = data[rect..<(rect+40*ns)], oldMode = data[mode..<(mode+8*ns)]
        let newRect = add(oldRect + Data(rects.joined()))
        let newMode = add(oldMode + modes)
        let newNames = add(data[sn..<(sn+4*ns)] + Data.words(nameOffsets))
        let newTextures = add(data[tn..<(tn+4*nt)] + Data.words(textureOffsets))
        let base = add(Data.words([0x03505854, pages.count, 0x01010100 | pages.count]))
        let table = out.count
        out.append(Data(count: pages.count*4))
        for (i, block) in pages.enumerated() {
            let pos = add(block)
            out.put(table + 4*i, [pos-base])
        }
        out.put(0, [0,base,pages.count,ns+names.count,newRect,newTextures,newNames,newMode])
        let rebuilt = try Atlas(out)
        try require(rebuilt.blocks.prefix(nt).elementsEqual(blocks), "JP texture blocks changed")
        try require(out[newRect..<(newRect+40*ns)] == oldRect && out[newMode..<(newMode+8*ns)] == oldMode &&
                    rebuilt.sprites.prefix(ns).elementsEqual(sprites), "JP thumbnail attributes changed")
        try require(rebuilt.blocks.dropFirst(nt) == pages.dropFirst(nt) &&
                    rebuilt.sprites.dropFirst(ns).elementsEqual(names), "new thumbnail data differs")
        return out
    }
}

package typealias Tile = (block: Data, rect: Data)

private func textureBlock(_ width: Int, _ height: Int, _ fmt: Int, _ res: Int, _ pixels: Data) -> Data {
    Data.words([0x04505854, 1, 0x01010101, 16, 0x02505854, width, height, fmt, res, pixels.count]) + pixels
}

package func cropTile(_ block: Data, _ rect: Data) throws -> Tile {
    let header = try block.words(0, 4)
    try require([0x04505854,0x05505854].contains(header[0]) && header[1] >= 1, "invalid source texture")
    let mip = try block.words(header[3], 6)
    let tw = mip[1], th = mip[2], fmt = mip[3], size = mip[5], step = fmt == 9 ? 4 : 1
    try require(mip[0] == 0x02505854 && [2,9].contains(fmt) && tw % 4 == 0 && th % 4 == 0 &&
                size == tw*th*4/step, "unsupported thumbnail source")
    let b = try SpriteBounds(rect)
    try require(b.integral, "noninteger thumbnail bounds")
    try require(b.x >= 2 && b.y >= 2 && b.width > 0 && b.height > 0 &&
                b.x+b.width+2 <= Double(tw) && b.y+b.height+2 <= Double(th), "missing thumbnail padding")
    let x = Int(b.x), y = Int(b.y)
    let left = (x-2)/4*4, right = (x+Int(b.width)+5)/4*4
    let top = (y-2)/4*4, bottom = (y+Int(b.height)+5)/4*4
    try require(right <= tw && bottom <= th && left % 4 == 0 && (th-bottom) % 4 == 0, "invalid block crop")
    let w = right-left, h = bottom-top, start = header[3] + 24
    try require(start+size <= block.count, "truncated thumbnail texture")
    var pixels = Data()
    for row in (th-bottom)/step..<(th-top)/step {
        let offset = start + (row*tw+left)*4
        pixels.append(block[offset..<(offset+w*4)])
    }
    try require(pixels.count == w*h*4/step, "invalid cropped thumbnail")
    return (textureBlock(w,h,fmt,mip[4],pixels), b.moved(x-left,y-top,w,h,texture:b.texture))
}

package func sheet(_ tiles: [Tile], _ texture: Int) throws -> (Data, [Data]) {
    try require((1...tilesPerPage).contains(tiles.count), "shared atlas capacity")
    let sizes = [(512,128), (512,256), (512,512), (2048,1024)]
    let (width,height) = sizes.first { ($0.0/132)*($0.1/68) >= tiles.count }!
    let format = try tiles[0].block.word(28), step = format == 9 ? 4 : 1
    var pixels = Data(count: width*height*4/step), rectangles = [Data]()
    for (i,tile) in tiles.enumerated() {
        let b = try SpriteBounds(tile.rect)
        let tw = try tile.block.word(20), th = try tile.block.word(24)
        try require(tw == 132 && th == 68 && b.x == 2 && b.y == 2 && b.width == 128 && b.height == 64 &&
                    tile.block.count == 40+tw*th*4/step, "unexpected thumbnail size or padding")
        let left = i % (width/tw)*tw, top = i / (width/tw)*th
        for j in 0..<(th/step) {
            let dest = ((height-top-th)/step+j)*width*4 + left*4
            let start = 40+j*tw*4
            pixels.replaceSubrange(dest..<(dest+tw*4), with: tile.block[start..<(start+tw*4)])
        }
        rectangles.append(b.moved(left+2,top+2,width,height,texture:texture))
    }
    return (textureBlock(width,height,format,0,pixels),rectangles)
}
