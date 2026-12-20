import Foundation
import PJDModKit

private extension JSON {
    var spriteRows: [SpriteRow] {
        get throws {
            try self["rows"].items.map { row in
                let r = try row.items
                return try SpriteRow(r[0].integer, r[1].text, r[2].integer)
            }
        }
    }
    var entries: Properties {
        get throws {
            try self["entries"].items.map { item in
                let pair = try item.items
                return try (pair[0].text, pair[1].text)
            }
        }
    }
    var covers: [CoverInput] {
        get throws {
            try self["art"].items.map { item in
                guard case let .int(src) = try item["source"], case let .int(dst) = try item["target"]
                else { throw ModKitError("invalid or duplicate PV") }
                return try (src, dst, item.bytes("archive"), item.bytes("thumbnail"))
            }
        }
    }
}

private func rowList(_ rows: [SpriteRow]) -> JSON {
    .array(rows.map { .array([.int($0.id), .string($0.name), .int($0.info)]) })
}

private func entryList(_ fields: Properties) -> JSON {
    .array(fields.map { .array([.string($0.0), .string($0.1)]) })
}

private func storeArt(_ files: [(String, Data)], _ folder: URL) throws -> JSON {
    for (i, item) in files.enumerated() {
        try item.1.write(to: folder.appendingPathComponent(String(i)))
    }
    return ["files": .array(files.map { .string($0.0) })]
}

let artCommands: [String: Operation] = [
    "cover-wide-sprites": { try ["wide": .bool(wideSprites($0["additional"].integer, fromJP: $0["from_jp"].boolean))] },
    "cover-wide-rows": { try ["rows": rowList(wideRows($0.spriteRows))] },
    "cover-hash": { try ["sha256": .string(sha256($0.bytes("b")))] },
    "cover-str": { try ["value": .string($0.bytes("b").ascii($0["o"].integer))] },
    "cover-db": { request in
        let db = try SpriteDB(request.bytes("b"), wide: request["wide"].boolean)
        let sets: [JSON] = db.groups.map { .array([.int($0.id),.string($0.name),.string($0.file),.int($0.index)]) }
        return ["sets": .array(sets), "rows": rowList(db.rows)]
    },
    "cover-serialize": { request in
        let groups = try request["sets"].items.map { item in
            let g = try item.items
            return try SpriteGroup(g[0].integer, g[1].text, g[2].text, g[3].integer)
        }
        try SpriteDB(groups, request.spriteRows).serialized().write(to: request.output)
        return [:]
    },
    "cover-crop-dxt5": { request in
        let tile = try cropTile(request.bytes("block"), request.bytes("rect"))
        try tile.block.write(to: request.output)
        try tile.rect.write(to: request.url("newRectPath"))
        return [:]
    },
    "cover-sheet": { request in
        let tiles = try request["tiles"].items.map { try ($0.bytes("block"), $0.bytes("rect")) }
        let (page, rects) = try sheet(tiles, request["texture"].integer)
        try page.write(to: request.output)
        try Data(rects.joined()).write(to: request.url("rectsPath"))
        return [:]
    },
    "cover-atlas": { request in
        let a = try Atlas(request.bytes("b"))
        for (i, block) in a.blocks.enumerated() {
            try block.write(to: request.output.appendingPathComponent(String(i)))
        }
        return ["nt": .int(a.nt), "ns": .int(a.ns), "rect": .int(a.rect), "tn": .int(a.tn),
                "sn": .int(a.sn), "mode": .int(a.mode), "txp": .int(a.txp),
                "textures": .array(a.textures.map(JSON.string)), "sprites": .array(a.sprites.map(JSON.string))]
    },
    "cover-jp-atlas": { request in
        try jpAtlas(request.url("jp")).write(to: request.output)
        return [:]
    },
    "cover-merge-art": { request in
        let db: Data?
        if case .null = try request["sprite_dbPath"] { db = nil } else { db = try request.bytes("sprite_db") }
        return try storeArt(mergeArt(request.url("romfs"), request.covers, jp: request.url("jp"),
                                    wide: request["wide"].boolean, spriteDB: db), request.output)
    },
    "cover-extend-art": { try storeArt(extendArt($0.url("romfs"), $0.covers), $0.output) },
    "cover-art-limits": { request in
        let (reserved, room) = try artLimits(request.url("romfs"), fromJP: request["from_jp"].boolean)
        return ["reserved": .array(reserved.sorted().map(JSON.int)), "room": .int(room)]
    },
    "cover-check-extension": { request in
        try checkExtension(request.url("romfs"), slots: request["slots"].items.map { try $0.integer },
                           wide: request["wide"].boolean, fromJP: request["from_jp"].boolean,
                           previews: request["previews"].integer)
    },
    "art-variants-inspect-farc": { request in
        let data = try request.bytes("data")
        return try Artwork(data).info(data)
    },
    "art-variants-decode-sprite": { request in
        let (width, height, pixels) = try Artwork(request.bytes("data")).decode(request["name"].text)
        try pixels.write(to: request.output)
        return ["width": .int(width), "height": .int(height)]
    },
    "module-probe-farc": { request in
        let wanted: Set<String>?
        if case .null = try request["members"] { wanted = nil }
        else { wanted = Set(try request["members"].items.map { try $0.text }) }
        let members = try readFarc(request.bytes("blob"), members: wanted)
        var result = [JSON]()
        for (i, member) in members.enumerated() {
            if let data = member.1 { try data.write(to: request.output.appendingPathComponent(String(i))) }
            result.append(.array([.string(member.0), member.1 == nil ? .null : .int(i)]))
        }
        return ["members": .array(result)]
    },
    "module-probe-properties": { try ["entries": entryList(properties($0.bytes("blob")))] },
    "module-probe-rows": { request in
        let rows = try propertyRows(request.entries, request["group"].text, request["field"].text)
        return ["rows": .array(rows.map { .array([.int($0.0), .string($0.1)]) })]
    },
    "module-probe-record": { request in
        try ["record": entryList(propertyRecord(request.entries, request["group"].text, request["index"].integer))]
    },
    "module-probe-costume-data": { try ["sets": .array(costumeData($0.entries, $0["int_cos"].integer))] },
]
