import Foundation

struct SpriteBounds {
    let texture: Int, unknown: Int
    let uv: [Double]
    let x: Double, y: Double, width: Double, height: Double

    init(_ data: Data, at offset: Int = 0) throws {
        texture = try data.word(offset)
        unknown = try data.word(offset + 4)
        let values = try data.words(offset+8, 8).map { Double(Float(bitPattern: UInt32($0))) }
        uv = Array(values.prefix(4))
        x = values[4]
        y = values[5]
        width = values[6]
        height = values[7]
    }

    var integral: Bool {
        [x, y, width, height].allSatisfy { $0.isFinite && $0.rounded() == $0 }
    }

    func normalized(_ x: Double, _ y: Double, _ tw: Int, _ th: Int) -> [Double] {
        [x / Double(tw), y / Double(th), (x + width) / Double(tw), (y + height) / Double(th)]
    }

    func moved(_ x: Int, _ y: Int, _ tw: Int, _ th: Int, texture: Int) -> Data {
        let values = normalized(Double(x), Double(y), tw, th) + [Double(x), Double(y), width, height]
        return Data.words([texture, unknown] + values.map { Int(Float($0).bitPattern) })
    }
}

struct Mip {
    let width: Int, height: Int, format: Int, field: Int, offset: Int, size: Int

    func info(_ data: Data) -> JSON {
        ["width": .int(width), "height": .int(height), "format": .int(format), "mip_field": .int(field),
         "bytes": .int(size), "sha256": .string(sha256(data[offset..<(offset+size)])), "data_offset": .int(offset)]
    }
}

struct Texture {
    let name: String, flags: Int, levels: [Mip]
}

struct Sprite {
    let name: String, bounds: SpriteBounds, matches: Bool, mode: String

    var info: JSON {
        ["name": .string(name), "texture": .int(bounds.texture),
         "rect": .array([bounds.x, bounds.y, bounds.width, bounds.height].map { .int(Int($0)) }),
         "uv": .array(bounds.uv.map(JSON.float)), "uv_matches_rect": .bool(matches), "mode_hex": .string(mode)]
    }
}

package struct Artwork {
    let member: String, data: Data, textures: [Texture], sprites: [Sprite]

    package init(_ archive: Data) throws {
        let (member, b) = try farcUnpack(archive)
        try require(b.count >= 32, "short sprite set")
        let h = try b.words(0, 8)
        let txp = h[1], nt = h[2], ns = h[3], rect = h[4], tn = h[5], sn = h[6], modes = h[7]
        try require(h[0] == 0 && (1...255).contains(nt) && (1...65535).contains(ns), "unsupported sprite header")
        try require(txp + 12 + 4*nt <= b.count && b.word(txp) == 0x03505854 && b.word(txp+4) == nt, "bad TXP directory")
        try require(rect + 40*ns <= b.count && modes + 8*ns <= b.count &&
                    tn + 4*nt <= b.count && sn + 4*ns <= b.count, "sprite table out of bounds")
        let offsets = try b.words(txp+12, nt)
        try require(offsets == Set(offsets).sorted() && offsets[0] >= 12 + nt*4, "invalid texture offsets")
        var textures = [Texture]()
        for (i, offset) in offsets.enumerated() {
            let start = txp + offset, end = i+1 < nt ? txp + offsets[i+1] : b.count
            let (flags, levels) = try Self.parseTexture(b, start, end)
            let name = try b.ascii(b.word(tn+4*i), sprite: true)
            textures.append(Texture(name: name, flags: flags, levels: levels))
        }
        var sprites = [Sprite]()
        for i in 0..<ns {
            let name = try b.ascii(b.word(sn+4*i), sprite: true)
            let bounds = try SpriteBounds(b, at: rect + 40*i)
            try require(bounds.texture < nt && bounds.integral && bounds.uv.allSatisfy(\.isFinite), "invalid sprite")
            let level = textures[bounds.texture].levels[0]
            let x = bounds.x, y = bounds.y, w = bounds.width, height = bounds.height
            try require(x >= 0 && y >= 0 && w > 0 && height > 0 && x + w <= Double(level.width) &&
                        y + height <= Double(level.height), "sprite outside texture")
            let projected = bounds.normalized(x, y, level.width, level.height)
            let matches = zip(bounds.uv, projected).allSatisfy { abs($0 - $1) < 1e-5 }
            let mode = b[(modes+8*i)..<(modes+8*i+8)].map { String(format: "%02x", $0) }.joined()
            sprites.append(Sprite(name: name, bounds: bounds, matches: matches, mode: mode))
        }
        try require(Set(sprites.map(\.name)).count == ns, "duplicate sprite names")
        self.member = member
        self.data = b
        self.textures = textures
        self.sprites = sprites
    }

    private static func parseTexture(_ b: Data, _ start: Int, _ end: Int) throws -> (Int, [Mip]) {
        try require(start+12 <= end && end <= b.count, "texture out of bounds")
        let h = try b.words(start, 3), count = h[1]
        try require([0x04505854,0x05505854].contains(h[0]) && (1...32).contains(count) &&
                    start+12+4*count <= end, "unsupported texture header")
        let offsets = try b.words(start+12, count)
        try require(offsets == Set(offsets).sorted() && offsets[0] >= 12+4*count, "invalid mip offsets")
        var levels = [Mip]()
        for (i, offset) in offsets.enumerated() {
            let pos = start+offset, limit = i+1 < count ? start+offsets[i+1] : end
            try require(pos+24 <= limit, "truncated mip")
            let m = try b.words(pos, 6), w = m[1], height = m[2], fmt = m[3], size = m[5]
            try require(m[0] == 0x02505854 && [2,6,9].contains(fmt) &&
                        (1...16384).contains(w) && (1...16384).contains(height), "unsupported mip format")
            let expected = fmt == 2 ? w*height*4 : ((w+3)/4) * ((height+3)/4) * (fmt == 6 ? 8 : 16)
            try require(size == expected && pos+24+size <= limit, "invalid mip size")
            if let previous = levels.last {
                try require(w == max(1, previous.width/2) && height == max(1, previous.height/2) &&
                            fmt == previous.format, "inconsistent mip chain")
            }
            levels.append(Mip(width: w, height: height, format: fmt, field: m[4], offset: pos+24, size: size))
        }
        return (h[2], levels)
    }

    package func info(_ archive: Data) -> JSON {
        let textureInfo: [JSON] = textures.map { texture in
            ["name": .string(texture.name), "flags": .int(texture.flags),
             "levels": .array(texture.levels.map { $0.info(data) })]
        }
        return ["archive_sha256": .string(sha256(archive)), "member": .string(member),
                "member_sha256": .string(sha256(data)), "textures": .array(textureInfo),
                "sprites": .array(sprites.map(\.info)), "archive_unchanged": .bool(true)]
    }

    package func decode(_ name: String) throws -> (Int, Int, Data) {
        guard let sprite = sprites.first(where: { $0.name == name }) else {
            throw ModKitError("sprite not found or ambiguous")
        }
        try require(sprite.matches, "sprite UV disagrees with rectangle; manual review required")
        let bounds = sprite.bounds, level = textures[bounds.texture].levels[0]
        let x = Int(bounds.x), y = Int(bounds.y), w = Int(bounds.width), h = Int(bounds.height)
        var pixels = [UInt8](repeating: 0, count: w*h*4)
        if level.format == 2 {
            for j in 0..<h {
                let row = level.offset + ((level.height-1-y-j)*level.width + x)*4
                pixels.replaceSubrange(j*w*4..<(j+1)*w*4, with: data[row..<(row+w*4)])
            }
        } else {
            let bottom = level.height-y-h
            for by in bottom/4...(bottom+h-1)/4 {
                for bx in x/4...(x+w-1)/4 {
                    let block = by * ((level.width+3)/4) + bx
                    let offset = level.offset + block * (level.format == 6 ? 8 : 16)
                    let palette = BCBlock(data, offset, alpha: level.format == 9)
                    for row in 0..<4 {
                        let j = level.height-1-y-(by*4+row)
                        if !(0..<h).contains(j) { continue }
                        for col in 0..<4 {
                            let i = bx*4+col-x
                            if (0..<w).contains(i) {
                                palette.write(4*row+col, into: &pixels, at: (j*w+i)*4)
                            }
                        }
                    }
                }
            }
        }
        return (w, h, Data(pixels))
    }
}

private struct BCBlock {
    let colors: [SIMD3<Int>]
    let selectors: UInt32
    let alpha: [Int]
    let alphaIndices: UInt64

    init(_ data: Data, _ offset: Int, alpha hasAlpha: Bool) {
        let start = offset + (hasAlpha ? 8 : 0)
        let c0 = Int(data[start]) | Int(data[start+1]) << 8
        let c1 = Int(data[start+2]) | Int(data[start+3]) << 8
        func rgb(_ c: Int) -> SIMD3<Int> {
            let r = c >> 11, g = c >> 5 & 63, b = c & 31
            return SIMD3(r << 3 | r >> 2, g << 2 | g >> 4, b << 3 | b >> 2)
        }
        let a = rgb(c0), b = rgb(c1)
        if c0 > c1 {
            colors = [a, b, (a &+ a &+ b) / 3, (a &+ b &+ b) / 3]
        } else {
            colors = [a, b, (a &+ b) / 2, .zero]
        }
        selectors = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: start+4, as: UInt32.self).littleEndian }
        if hasAlpha {
            let u = Int(data[offset]), v = Int(data[offset+1]), divisor = u > v ? 7 : 5
            var values = [u, v]
            for i in 1..<divisor { values.append(((divisor-i)*u + i*v) / divisor) }
            if u <= v { values += [0,255] }
            alpha = values
            alphaIndices = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self).littleEndian } >> 16
        } else {
            alpha = [255]
            alphaIndices = 0
        }
    }

    func write(_ i: Int, into bytes: inout [UInt8], at offset: Int) {
        let c = colors[Int((selectors >> (2*i)) & 3)]
        bytes[offset] = UInt8(c.x)
        bytes[offset+1] = UInt8(c.y)
        bytes[offset+2] = UInt8(c.z)
        bytes[offset+3] = UInt8(alpha[Int((alphaIndices >> (3*i)) & 7)])
    }
}
