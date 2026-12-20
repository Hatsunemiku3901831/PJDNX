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
}

private func rowList(_ rows: [SpriteRow]) -> JSON {
    .array(rows.map { .array([.int($0.id), .string($0.name), .int($0.info)]) })
}

private func entryList(_ fields: Properties) -> JSON {
    .array(fields.map { .array([.string($0.0), .string($0.1)]) })
}

let artCommands: [String: Operation] = [
    "cover-wide-sprites": { try ["wide": .bool(wideSprites($0["additional"].integer, fromJP: $0["from_jp"].boolean))] },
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
    "cover-art-limits": { request in
        let (reserved, room) = try artLimits(request.url("romfs"), fromJP: request["from_jp"].boolean)
        return ["reserved": .array(reserved.sorted().map(JSON.int)), "room": .int(room)]
    },
    "cover-check-extension": { request in
        try checkExtension(request.url("romfs"), slots: request["slots"].items.map { try $0.integer },
                           wide: request["wide"].boolean, fromJP: request["from_jp"].boolean,
                           previews: request["previews"].integer)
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
